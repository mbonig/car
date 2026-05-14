class_name BotController extends Node

## Server-side cop bot. Per spec §7.2, bots have perfect knowledge of the
## Robber's actual location. Strategy:
##   - Setup placement (§7.1): pick a uniformly random node.
##   - Play move (§7.2): Dijkstra to Robber's actual location, take first edge.
##
## Bots are never the Robber (§7).
## Bots are never the Mole (openspec/specs/mole-role).
## Bots never call a mole vote; when one is open, they cast a uniformly random
## ballot among eligible cops (excluding themselves).
##
## Triggered via ServerGame after every successful move resolution: if the
## next current_turn belongs to a bot, the controller calls take_bot_turn
## via call_deferred so back-to-back bots don't recurse on the stack (§7).

var server_game: ServerGame  # parent


func _init(sg: ServerGame = null) -> void:
	server_game = sg


func take_bot_turn(bot_name: String) -> void:
	if server_game == null:
		return
	var game: GameRecord = server_game.game
	if game.status == Const.STATUS_FINISHED:
		return
	if game.current_turn != bot_name:
		return
	var bot: GamePlayer = server_game.get_player(bot_name)
	if bot == null or not bot.is_bot:
		return

	var target: String = ""
	if game.status == Const.STATUS_SETUP:
		# §7.1: uniformly random node
		target = game.nodes[randi() % game.nodes.size()].id
	else:
		# §7.2: Dijkstra to robber's actual location, take first edge
		var robber: GamePlayer = server_game.get_player(game.robber)
		if robber == null or robber.location == "":
			return
		var path: Array = GraphUtils.dijkstra(game.nodes, game.edges, bot.location, robber.location)
		if path.size() < 2:
			# Already adjacent or same node (already-adjacent: path == [bot.location, robber.location]
			# size 2; same node: size 1 and is_finished should already be true).
			# If size 1, we can't make a legal play move (no self-moves). Pick any neighbor.
			var ns: Array = GraphUtils.neighbors(game.edges, bot.location)
			if ns.is_empty():
				return
			target = ns[randi() % ns.size()]
		else:
			target = path[1]

	server_game.resolve_move(bot_name, target)


# Casts a uniformly random ballot for `bot_name` if a mole vote is open and
# the bot hasn't voted yet. Excludes self from candidates so bots don't
# self-incriminate (a reasonable cop heuristic).
func cast_bot_vote(bot_name: String) -> void:
	if server_game == null:
		return
	var g: GameRecord = server_game.game
	if g == null or g.mole_vote == null:
		return
	if g.is_expelled(bot_name):
		return
	if (g.mole_vote.votes as Dictionary).has(bot_name):
		return
	var bot: GamePlayer = server_game.get_player(bot_name)
	if bot == null or not bot.is_bot:
		return
	var candidates: Array = []
	for c in g.cops:
		if c != bot_name:
			candidates.append(c)
	if candidates.is_empty():
		return
	var target: String = candidates[randi() % candidates.size()]
	server_game.handle_cast_mole_vote(bot_name, target)
