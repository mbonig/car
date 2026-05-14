extends "res://tests/test_base.gd"

# Covers openspec/changes/add-mole-player-type:
#   - mole-role: assignment, view filtering
#   - mole-vote: vote tallying, expulsion, exposure window


# ───── Test fixtures ─────

func _make_player(name: String, is_bot: bool = false) -> GamePlayer:
	var p := GamePlayer.new()
	p.player_name = name
	p.is_bot = is_bot
	return p


func _game_in_play(cops: Array, robber: String, round_value: int = 5) -> GameRecord:
	var g := GameRecord.new()
	g.id = "g1"
	var packed := PackedStringArray()
	for c in cops:
		packed.append(c)
	g.cops = packed
	g.robber = robber
	g.status = Const.STATUS_PLAYING
	g.round = round_value
	g.current_turn = cops[0]
	return g


# ───── Role assignment (mole-role) ─────

func test_mole_assignment_picks_non_bot_non_robber() -> void:
	# 6 players: 4 humans + 2 bots. Run many times; Mole must always be a
	# non-bot AND not the Robber.
	for trial in 200:
		var m := GameMap.new()
		m.key = "tiny"
		var n := MapNode.new(); n.id = "n0"; m.nodes = [n]
		var players: Array = [
			_make_player("a"), _make_player("b"),
			_make_player("c"), _make_player("d"),
			_make_player("bot1", true), _make_player("bot2", true),
		]
		var g := GameFactory.new_game("g", "g", "a", m.key)
		g.mole_enabled = true
		GameFactory.start_game(g, players, m)
		assert_true(g.mole != "", "mole should be assigned when enabled")
		assert_true(g.mole != g.robber, "mole != robber")
		var mole_is_bot: bool = false
		for p in players:
			if p.player_name == g.mole and p.is_bot:
				mole_is_bot = true
		assert_false(mole_is_bot, "mole must never be a bot (trial %d)" % trial)


func test_mole_assignment_skipped_when_disabled() -> void:
	var m := GameMap.new()
	m.key = "tiny"
	var n := MapNode.new(); n.id = "n0"; m.nodes = [n]
	var players: Array = [_make_player("a"), _make_player("b"), _make_player("c")]
	var g := GameFactory.new_game("g", "g", "a", m.key)
	g.mole_enabled = false
	GameFactory.start_game(g, players, m)
	assert_eq(g.mole, "")


# ───── ViewFilter redaction (mole-role) ─────

func test_view_filter_hides_mole_from_cops() -> void:
	var g := _game_in_play(["a", "b", "c"], "r")
	g.mole = "b"
	var d_for_a := ViewFilter.filter_game(g, "a")
	assert_eq(d_for_a["mole"], "", "cop a must not see mole")
	var d_for_c := ViewFilter.filter_game(g, "c")
	assert_eq(d_for_c["mole"], "", "cop c must not see mole")
	var d_for_r := ViewFilter.filter_game(g, "r")
	assert_eq(d_for_r["mole"], "b", "robber sees mole identity")
	var d_for_b := ViewFilter.filter_game(g, "b")
	assert_eq(d_for_b["mole"], "b", "mole sees own identity")


# ───── Vote tally (mole-vote) ─────

func test_tally_strict_majority_elects_expulsion() -> void:
	var g := _game_in_play(["A", "B", "C"], "R")
	g.mole = "B"
	g.mole_vote = MoleVoteState.make("A", 0)
	(g.mole_vote.votes as Dictionary)["A"] = "B"
	(g.mole_vote.votes as Dictionary)["B"] = "B"
	(g.mole_vote.votes as Dictionary)["C"] = "A"
	var t := GameLogic.tally_mole_vote(g)
	assert_eq(t["result"], VoteAction.RESULT_EXPELLED)
	assert_eq(t["expelled"], "B")
	assert_true(bool(t["was_mole"]))


func test_tally_tie_resolves_no_majority() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	g.mole_vote = MoleVoteState.make("A", 0)
	(g.mole_vote.votes as Dictionary)["A"] = "B"
	(g.mole_vote.votes as Dictionary)["B"] = "A"
	var t := GameLogic.tally_mole_vote(g)
	assert_eq(t["result"], VoteAction.RESULT_NO_MAJORITY)
	assert_eq(t["expelled"], "")


func test_tally_empty_ballot_resolves_no_majority() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	g.mole_vote = MoleVoteState.make("A", 0)
	var t := GameLogic.tally_mole_vote(g)
	assert_eq(t["result"], VoteAction.RESULT_NO_MAJORITY)


# ───── Vote eligibility gates (mole-vote) ─────

func test_is_mole_vote_callable_rejects_when_no_mole() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = ""
	assert_eq(GameLogic.is_mole_vote_callable(g, "A"), GameLogic.VOTE_ERR_NO_MOLE)


func test_is_mole_vote_callable_rejects_after_mole_found() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	g.mole_expelled = true
	assert_eq(GameLogic.is_mole_vote_callable(g, "A"), GameLogic.VOTE_ERR_MOLE_FOUND)


func test_is_mole_vote_callable_rejects_when_already_open() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	g.mole_vote = MoleVoteState.make("A", 0)
	assert_eq(GameLogic.is_mole_vote_callable(g, "B"), GameLogic.VOTE_ERR_ALREADY_OPEN)


func test_is_mole_vote_callable_rejects_robber() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	assert_eq(GameLogic.is_mole_vote_callable(g, "R"), GameLogic.VOTE_ERR_NOT_ELIGIBLE)


func test_is_mole_vote_callable_rejects_expelled() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	g.cops = PackedStringArray(["A"])
	g.expelled_players = PackedStringArray(["B"])
	# B is no longer in cops; calling from B is not eligible.
	assert_eq(GameLogic.is_mole_vote_callable(g, "B"), GameLogic.VOTE_ERR_NOT_ELIGIBLE)


func test_can_cast_mole_vote_target_must_be_in_cops() -> void:
	var g := _game_in_play(["A", "B"], "R")
	g.mole = "B"
	g.mole_vote = MoleVoteState.make("A", 0)
	# R is the Robber, not a valid target.
	assert_eq(GameLogic.can_cast_mole_vote(g, "A", "R"), GameLogic.VOTE_ERR_BAD_TARGET)
	# Eve is not in the game at all.
	assert_eq(GameLogic.can_cast_mole_vote(g, "A", "Eve"), GameLogic.VOTE_ERR_BAD_TARGET)
	# A voting for B is fine.
	assert_eq(GameLogic.can_cast_mole_vote(g, "A", "B"), GameLogic.VOTE_OK)


# ───── Expulsion + turn order (mole-vote) ─────

func test_expel_removes_from_cops_preserving_order() -> void:
	var g := _game_in_play(["A", "B", "C"], "R")
	g.current_turn = "A"  # not expelled — turn shouldn't advance
	GameLogic.expel_player(g, "B")
	assert_eq(Array(g.cops), ["A", "C"])
	assert_eq(g.current_turn, "A", "current_turn not the expelled player → unchanged")
	assert_eq(Array(g.expelled_players), ["B"])


func test_expel_current_turn_advances_to_next() -> void:
	# Order is A → B → C → R → A. If B holds the turn and is expelled, the next
	# turn-taker in the original order is C.
	var g := _game_in_play(["A", "B", "C"], "R")
	g.current_turn = "B"
	GameLogic.expel_player(g, "B")
	assert_eq(g.current_turn, "C")
	assert_eq(Array(g.cops), ["A", "C"])


func test_expel_current_turn_at_end_advances_to_robber() -> void:
	var g := _game_in_play(["A", "B", "C"], "R")
	g.current_turn = "C"
	GameLogic.expel_player(g, "C")
	# C was the last cop in cop order; after C, the Robber is next.
	assert_eq(g.current_turn, "R")
	assert_eq(Array(g.cops), ["A", "B"])


# ───── Move RPCs blocked while vote is open (mole-vote) ─────

func test_apply_move_rejected_while_vote_open() -> void:
	var m := GameMap.new()
	m.key = "linear"
	for i in 5:
		var n := MapNode.new()
		n.id = "n%d" % i
		n.position = Vector2(i * 100, 0)
		n.is_short = true
		m.nodes.append(n)
	for i in 4:
		var e := MapEdge.new()
		e.node_a_id = "n%d" % i
		e.node_b_id = "n%d" % (i + 1)
		m.edges.append(e)
	var players: Array = [_make_player("A"), _make_player("B"), _make_player("R")]
	players[0].location = "n0"
	players[1].location = "n2"
	players[2].location = "n4"
	var g := GameRecord.new()
	g.nodes = m.nodes
	g.edges = m.edges
	g.cops = PackedStringArray(["A", "B"])
	g.robber = "R"
	g.status = Const.STATUS_PLAYING
	g.round = 2
	g.current_turn = "A"
	g.mole_vote = MoleVoteState.make("A", 0)
	var r := GameLogic.apply_move(g, players, "A", "n1")
	assert_false(r.ok)
	assert_eq(r.error, GameLogic.ERR_VOTE_OPEN)


func test_apply_move_rejected_for_expelled_player() -> void:
	var m := GameMap.new()
	m.key = "linear"
	for i in 3:
		var n := MapNode.new()
		n.id = "n%d" % i
		n.position = Vector2(i * 100, 0)
		n.is_short = true
		m.nodes.append(n)
	var e := MapEdge.new()
	e.node_a_id = "n0"
	e.node_b_id = "n1"
	m.edges.append(e)
	var players: Array = [_make_player("A"), _make_player("R")]
	players[0].location = "n0"
	players[1].location = "n2"
	var g := GameRecord.new()
	g.nodes = m.nodes
	g.edges = m.edges
	g.cops = PackedStringArray([])
	g.robber = "R"
	g.expelled_players = PackedStringArray(["A"])
	g.status = Const.STATUS_PLAYING
	g.round = 2
	g.current_turn = "R"
	var r := GameLogic.apply_move(g, players, "A", "n1")
	assert_false(r.ok)
	assert_eq(r.error, GameLogic.ERR_EXPELLED)


# ───── Robber exposure window (mole-vote) ─────

func test_is_robber_exposed_static_rounds_still_apply() -> void:
	var g := _game_in_play(["A"], "R", 3)
	assert_true(GameLogic.is_robber_exposed(g), "round 3 is an EXPOSURE_ROUNDS member")


func test_is_robber_exposed_window_active_after_mole_expulsion() -> void:
	var g := _game_in_play(["A"], "R", 5)
	g.robber_exposed_until_round = 7
	assert_true(GameLogic.is_robber_exposed(g), "round 5 ≤ 7")
	g.round = 6
	assert_true(GameLogic.is_robber_exposed(g))
	g.round = 7
	assert_true(GameLogic.is_robber_exposed(g))
	g.round = 8
	assert_false(GameLogic.is_robber_exposed(g), "round 8 > 7 → exposure ends")


func test_is_robber_exposed_finished_game_always_true() -> void:
	var g := _game_in_play(["A"], "R", 1)
	g.status = Const.STATUS_FINISHED
	assert_true(GameLogic.is_robber_exposed(g))


# ───── Mole-vote action persistence ─────

func test_vote_action_roundtrips_through_dict() -> void:
	var open: VoteAction = VoteAction.make_open(123, "A", 500)
	var d_open: Dictionary = open.to_dict()
	assert_true(VoteAction.is_vote_dict(d_open))
	var open_back: VoteAction = VoteAction.from_dict(d_open)
	assert_eq(open_back.kind, VoteAction.KIND_OPEN)
	assert_eq(open_back.caller, "A")
	assert_eq(open_back.deadline_ms, 500)
	var close: VoteAction = VoteAction.make_close(456, VoteAction.RESULT_EXPELLED, "B", {"A": "B", "C": "B"}, true)
	var d_close: Dictionary = close.to_dict()
	var close_back: VoteAction = VoteAction.from_dict(d_close)
	assert_eq(close_back.result, VoteAction.RESULT_EXPELLED)
	assert_eq(close_back.expelled, "B")
	assert_eq(close_back.was_mole, true)
	assert_eq(close_back.votes.size(), 2)


func test_game_record_roundtrips_with_mole_fields() -> void:
	var g := GameRecord.new()
	g.id = "x"
	g.cops = PackedStringArray(["A", "B"])
	g.robber = "R"
	g.mole_enabled = true
	g.mole = "B"
	g.mole_expelled = false
	g.expelled_players = PackedStringArray([])
	g.mole_vote = MoleVoteState.make("A", 999)
	(g.mole_vote.votes as Dictionary)["A"] = "B"
	g.robber_exposed_until_round = 7
	g.turn_timer_paused_ms = 12345
	var d := g.to_dict()
	var g2 := GameRecord.from_dict(d)
	assert_eq(g2.mole_enabled, true)
	assert_eq(g2.mole, "B")
	assert_eq(g2.expelled_players.size(), 0)
	assert_eq(g2.robber_exposed_until_round, 7)
	assert_eq(g2.turn_timer_paused_ms, 12345)
	assert_true(g2.mole_vote != null)
	assert_eq(g2.mole_vote.caller, "A")
	assert_eq(String(g2.mole_vote.votes["A"]), "B")
