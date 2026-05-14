class_name ServerGame extends Node

## Per-game authoritative state on the server. Holds GameRecord, the player
## list, the move log, and the turn timer. Owns the apply-move pipeline and
## the per-recipient broadcast loop.

signal finished

var game: GameRecord
var players: Array = [] # Array[GamePlayer]
var moves: Array = [] # Array[MoveAction|VoteAction] (full log, replay source)
var connected_peers: Array = [] # peer_ids that should receive broadcasts
var turn_deadline_unix_ms: int = 0
var _turn_timer: Timer
var _vote_timer: Timer
var _bot: BotController
var voice: VoiceRelay  # spec §18 — covers waiting room and gameplay

const MOLE_VOTE_SECONDS: float = 60.0


func _ready() -> void:
	_turn_timer = Timer.new()
	_turn_timer.one_shot = true
	add_child(_turn_timer)
	_turn_timer.timeout.connect(_on_turn_timeout)
	_vote_timer = Timer.new()
	_vote_timer.one_shot = true
	add_child(_vote_timer)
	_vote_timer.timeout.connect(_on_vote_timeout)
	_bot = BotController.new(self)
	add_child(_bot)
	voice = VoiceRelay.new()
	add_child(voice)


func setup(g: GameRecord, p_list: Array) -> void:
	game = g
	players = p_list
	voice.room_id = g.id
	for p in players:
		if not p.is_bot:
			voice.register_speaker(p.player_name)


# Call when a peer (joined to this game) connects/disconnects.
func register_peer(peer_id: int) -> void:
	if not connected_peers.has(peer_id):
		connected_peers.append(peer_id)
	voice.register_peer(peer_id)


func unregister_peer(peer_id: int) -> void:
	connected_peers.erase(peer_id)
	voice.unregister_peer(peer_id)


func get_player(name: String) -> GamePlayer:
	for p in players:
		if p.player_name == name:
			return p
	return null


func add_player(p: GamePlayer) -> void:
	players.append(p)
	if not p.is_bot:
		voice.register_speaker(p.player_name)
	# Strip-and-broadcast.
	for peer_id in connected_peers:
		var rec_username := ServerLobby.username_for_peer(peer_id)
		var view := ViewFilter.filter_player(p, rec_username, game)
		Net.player_added.rpc_id(peer_id, game.id, view)


func remove_player(name: String) -> void:
	for i in range(players.size() - 1, -1, -1):
		if players[i].player_name == name:
			players.remove_at(i)
			break
	voice.unregister_speaker(name)
	for peer_id in connected_peers:
		Net.player_removed.rpc_id(peer_id, game.id, name)


# Resolve a move on behalf of `username`; returns the apply_move result.
# Caller (ServerLobby) handles authentication. This method assumes the
# username is the legitimate one mapped from the calling peer.
func resolve_move(username: String, target_id: String) -> Dictionary:
	var result: Dictionary = GameLogic.apply_move(game, players, username, target_id)
	if result.ok:
		var action := MoveAction.new()
		action.ts_ms = int(Time.get_unix_time_from_system() * 1000.0)
		action.username = username
		action.location = target_id
		action.prev_location = result.prev_location
		moves.append(action)
		ServerStore.append_move(game.id, action)
		ServerStore.save_game(game, players)
		_broadcast_state()
		_start_turn_timer()
		if result.game_ended:
			emit_signal("finished")
		else:
			# §7: if next player is a bot, queue its turn for the next idle frame.
			var next_player: GamePlayer = get_player(game.current_turn)
			if next_player != null and next_player.is_bot:
				_bot.call_deferred("take_bot_turn", next_player.player_name)
	else:
		# Notify just the caller via error_msg.
		var peer_id: int = ServerLobby.peer_for_username(username)
		if peer_id != 0:
			Net.error_msg.rpc_id(peer_id, result.error, "Move rejected")
	return result


# ───── Mole vote (openspec/specs/mole-vote) ─────

func handle_call_mole_vote(caller: String) -> void:
	var why: String = GameLogic.is_mole_vote_callable(game, caller)
	if why != GameLogic.VOTE_OK:
		_send_error_to(caller, why, "Cannot call a mole vote right now.")
		return
	# Pause the move turn timer; capture remaining time so resolution can
	# resume it (openspec/specs/mole-vote, "Move RPCs are rejected while a
	# vote is open"; design.md Q3: pause-and-resume with remaining intact).
	_pause_turn_timer()
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var deadline: int = now_ms + int(MOLE_VOTE_SECONDS * 1000.0)
	game.mole_vote = MoleVoteState.make(caller, deadline)
	# Persist the open event into the move log for replay.
	var open_action: VoteAction = VoteAction.make_open(now_ms, caller, deadline)
	moves.append(open_action)
	ServerStore.append_action(game.id, open_action)
	ServerStore.save_game(game, players)
	_broadcast_state()
	# Wall-clock timer; uses Godot's idle frame scheduler so we don't busy-loop.
	_vote_timer.start(MOLE_VOTE_SECONDS)
	# Kick bot cops so they cast their ballot promptly.
	_dispatch_bot_votes()


func handle_cast_mole_vote(voter: String, target: String) -> void:
	if game.mole_vote == null:
		_send_error_to(voter, GameLogic.VOTE_ERR_NOT_PLAYING, "No vote is currently open.")
		return
	var why: String = GameLogic.can_cast_mole_vote(game, voter, target)
	if why != GameLogic.VOTE_OK:
		_send_error_to(voter, why, "Vote rejected.")
		return
	if game.is_expelled(voter):
		_send_error_to(voter, GameLogic.ERR_EXPELLED, "You have been expelled.")
		return
	(game.mole_vote.votes as Dictionary)[voter] = target
	if _all_eligible_voters_cast():
		_resolve_mole_vote()
		return
	_broadcast_state()


# Server-side 60-second timeout. Public via _on_vote_timeout so signal wiring
# stays in _ready.
func _on_vote_timeout() -> void:
	if game.mole_vote == null:
		return
	_resolve_mole_vote()


func _resolve_mole_vote() -> void:
	if game.mole_vote == null:
		return
	_vote_timer.stop()
	var tally: Dictionary = GameLogic.tally_mole_vote(game)
	var result: String = String(tally["result"])
	var expelled: String = String(tally["expelled"])
	var was_mole: bool = bool(tally["was_mole"])
	var votes_snapshot: Dictionary = (game.mole_vote.votes as Dictionary).duplicate()
	# Close the vote BEFORE expulsion so the expel helper's turn-order update
	# sees the vote already gone — keeps state transitions monotonic.
	game.mole_vote = null
	if result == VoteAction.RESULT_EXPELLED and expelled != "":
		GameLogic.expel_player(game, expelled)
		if was_mole:
			# openspec/specs/mole-vote: expose the Robber for the next 2 Robber
			# moves. round counter ticks on each Robber turn (see GAME_SPEC §4.3).
			game.mole_expelled = true
			game.robber_exposed_until_round = max(
				game.robber_exposed_until_round,
				game.round + 2,
			)
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var close_action: VoteAction = VoteAction.make_close(now_ms, result, expelled, votes_snapshot, was_mole)
	moves.append(close_action)
	ServerStore.append_action(game.id, close_action)
	ServerStore.save_game(game, players)
	# Resume the paused turn timer with original remaining time.
	_resume_turn_timer()
	_broadcast_state()
	# Targeted close RPC so clients can show a banner without re-parsing
	# game state.
	for peer_id in connected_peers:
		Net.mole_vote_resolved.rpc_id(peer_id, game.id, result, expelled, votes_snapshot, was_mole)
	# If the next turn is a bot's (because we just expelled the previous turn
	# holder), get them moving.
	if game.status != Const.STATUS_FINISHED:
		var next_player: GamePlayer = get_player(game.current_turn)
		if next_player != null and next_player.is_bot:
			_bot.call_deferred("take_bot_turn", next_player.player_name)


func _all_eligible_voters_cast() -> bool:
	if game.mole_vote == null:
		return false
	for c in game.cops:
		if not (game.mole_vote.votes as Dictionary).has(c):
			return false
	return true


# Asks the bot controller to dispatch every cop bot's ballot. Idempotent —
# bots that have already voted are skipped at the call site.
func _dispatch_bot_votes() -> void:
	if game.mole_vote == null:
		return
	for c in game.cops:
		var p: GamePlayer = get_player(c)
		if p != null and p.is_bot:
			_bot.call_deferred("cast_bot_vote", c)


func _pause_turn_timer() -> void:
	if _turn_timer.is_stopped():
		game.turn_timer_paused_ms = 0
		return
	# Capture remaining time so we can resume exactly where we paused.
	var remaining_s: float = _turn_timer.time_left
	_turn_timer.stop()
	game.turn_timer_paused_ms = int(remaining_s * 1000.0)
	turn_deadline_unix_ms = 0


func _resume_turn_timer() -> void:
	if game.status == Const.STATUS_FINISHED:
		return
	var remaining_ms: int = game.turn_timer_paused_ms
	game.turn_timer_paused_ms = 0
	if remaining_ms <= 0:
		# No prior timer to resume — start a fresh one for whoever's turn it is.
		_start_turn_timer()
		return
	var secs: float = max(0.05, remaining_ms / 1000.0)
	turn_deadline_unix_ms = int(Time.get_unix_time_from_system() * 1000.0) + remaining_ms
	_turn_timer.start(secs)


func _send_error_to(username: String, code: String, message: String) -> void:
	var peer_id: int = ServerLobby.peer_for_username(username)
	if peer_id != 0:
		Net.error_msg.rpc_id(peer_id, code, message)


func _broadcast_state() -> void:
	for peer_id in connected_peers:
		var rec_username := ServerLobby.username_for_peer(peer_id)
		# game_updated
		var robber_actions: Array = []
		if game.status == Const.STATUS_FINISHED:
			robber_actions = _robber_only_moves()
		var game_view := ViewFilter.filter_game(game, rec_username, robber_actions)
		ViewFilter.assert_payload_safe(game_view, rec_username, game)
		Net.game_updated.rpc_id(peer_id, game.id, game_view)
		# player_updated for each player whose state may have changed (broadcast all)
		for p in players:
			var pv := ViewFilter.filter_player(p, rec_username, game)
			Net.player_updated.rpc_id(peer_id, game.id, pv)
	# Broadcast turn_started (no hidden info, plain broadcast to game members)
	# Skip the turn-start broadcast while a mole vote is pausing the game so
	# clients don't restart their countdown UI mid-pause; resolution will fire
	# a fresh turn_started with the resumed deadline.
	if game.status != Const.STATUS_FINISHED and game.mole_vote == null:
		for peer_id in connected_peers:
			Net.turn_started.rpc_id(peer_id, game.id, game.current_turn, turn_deadline_unix_ms)


func _start_turn_timer() -> void:
	if game.status == Const.STATUS_FINISHED:
		_turn_timer.stop()
		turn_deadline_unix_ms = 0
		return
	turn_deadline_unix_ms = int(Time.get_unix_time_from_system() * 1000.0) + int(Const.TURN_SECONDS * 1000.0)
	_turn_timer.start(Const.TURN_SECONDS)


func _on_turn_timeout() -> void:
	if game.status == Const.STATUS_FINISHED:
		return
	# Forced no-op: pick a legal target. In setup → random node. In play →
	# any neighbor.
	var name: String = game.current_turn
	var p: GamePlayer = get_player(name)
	if p == null:
		return
	var target: String = ""
	if game.status == Const.STATUS_SETUP:
		var idx: int = randi() % game.nodes.size()
		target = game.nodes[idx].id
	else:
		var ns: Array = GraphUtils.neighbors(game.edges, p.location)
		if ns.is_empty():
			return
		target = ns[randi() % ns.size()]
	resolve_move(name, target)


func emit_initial_state_to(peer_id: int) -> void:
	# When a peer joins or reconnects, resync their view.
	var rec_username := ServerLobby.username_for_peer(peer_id)
	var robber_actions: Array = []
	if game.status == Const.STATUS_FINISHED:
		robber_actions = _robber_only_moves()
	var gv := ViewFilter.filter_game(game, rec_username, robber_actions)
	ViewFilter.assert_payload_safe(gv, rec_username, game)
	Net.game_updated.rpc_id(peer_id, game.id, gv)
	for p in players:
		var pv := ViewFilter.filter_player(p, rec_username, game)
		Net.player_updated.rpc_id(peer_id, game.id, pv)
	if game.status != Const.STATUS_FINISHED and game.mole_vote == null:
		Net.turn_started.rpc_id(peer_id, game.id, game.current_turn, turn_deadline_unix_ms)


func _robber_only_moves() -> Array:
	var out: Array = []
	for m in moves:
		if m.username == game.robber and m.prev_location != "":
			out.append(m)
	return out


func get_listing_dict() -> Dictionary:
	return {
		"id": game.id,
		"name": game.name,
		"map_key": game.map_key,
		"status": game.status,
		"players": players.size(),
	}


# ───── Voice (spec §18) ─────

func handle_voice_frame(sender_peer_id: int, seq: int, pcm: PackedByteArray) -> void:
	var speaker: String = ServerLobby.username_for_peer(sender_peer_id)
	if speaker == "":
		return
	if get_player(speaker) == null:
		return
	voice.accept_frame(speaker, seq, pcm, sender_peer_id)


func handle_set_self_mute(sender_peer_id: int, muted: bool) -> void:
	var speaker: String = ServerLobby.username_for_peer(sender_peer_id)
	if speaker == "":
		return
	var p: GamePlayer = get_player(speaker)
	if p == null:
		return
	if p.voice_self_muted == muted:
		return
	p.voice_self_muted = muted
	voice.set_self_muted(speaker, muted)
	# Echo to everyone (including the sender — their UI uses the cached value
	# painted by ClientNet.on_voice_state_updated).
	for peer_id in connected_peers:
		Net.voice_state_updated.rpc_id(peer_id, game.id, speaker, muted)


func handle_report_player(reporter_peer_id: int, reported_username: String, reason: String) -> void:
	var reporter: String = ServerLobby.username_for_peer(reporter_peer_id)
	if reporter == "":
		_voice_report_error(reporter_peer_id, "no_username", "Send hello first")
		return
	if reporter == reported_username:
		_voice_report_error(reporter_peer_id, "self_report", "Cannot report yourself")
		return
	var target: GamePlayer = get_player(reported_username)
	if target == null:
		_voice_report_error(reporter_peer_id, "no_such_player", "Player not in this game")
		return
	if target.is_bot:
		_voice_report_error(reporter_peer_id, "bot_target", "Cannot report a bot")
		return
	var wav: PackedByteArray = voice.snapshot_wav(reported_username)
	# Hand off to ServerLobby which talks to the sidecar — keeps the AWS bits
	# out of ServerGame so this stays test-friendly.
	ServerLobby.submit_voice_report(reporter_peer_id, game.id, reporter, reported_username, reason, wav)


func _voice_report_error(peer_id: int, code: String, message: String) -> void:
	Net.report_ack.rpc_id(peer_id, "", false, message)
	Net.error_msg.rpc_id(peer_id, code, message)


# ───── Highlighters (spec §19) ─────

func handle_highlighter(sender_peer_id: int, x: float, y: float) -> void:
	var speaker: String = ServerLobby.username_for_peer(sender_peer_id)
	if speaker == "":
		return
	if speaker == game.robber:
		return
	var p: GamePlayer = get_player(speaker)
	if p == null or p.is_bot:
		return
	for peer_id in connected_peers:
		if peer_id == sender_peer_id:
			continue
		Net.highlighter_relay.rpc_id(peer_id, speaker, x, y)


# Game-task mode: the game is constructed at task boot but the turn timer
# stays paused until the first peer authenticates, so bots and turn timeouts
# don't burn through moves while clients are still reconnecting.
func kick_off_if_idle() -> void:
	if game.status == Const.STATUS_FINISHED:
		return
	if turn_deadline_unix_ms != 0:
		return
	_broadcast_state()
	_start_turn_timer()
	var p: GamePlayer = get_player(game.current_turn)
	if p != null and p.is_bot:
		_bot.call_deferred("take_bot_turn", p.player_name)
