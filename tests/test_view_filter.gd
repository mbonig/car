extends "res://tests/test_base.gd"

# The whole-game security boundary. The Robber's location must never reach a
# cop recipient on a non-exposure round in a non-finished game.

func _make_game(round_value: int, status: String, exposure_check_only: bool = false) -> GameRecord:
	var g := GameRecord.new()
	g.id = "g1"
	g.cops = PackedStringArray(["alice", "bob"])
	g.robber = "carol"
	g.round = round_value
	g.status = status
	g.current_turn = "alice"
	if exposure_check_only:
		pass
	return g


func _make_player(name: String, location: String) -> GamePlayer:
	var p := GamePlayer.new()
	p.player_name = name
	p.location = location
	p.peer_id = 1234
	return p


func test_robber_location_hidden_from_cops_during_play() -> void:
	var g := _make_game(2, Const.STATUS_PLAYING)
	var robber := _make_player("carol", "n_secret")
	# alice is a cop
	var view := ViewFilter.filter_player(robber, "alice", g)
	assert_eq(view["location"], "")
	# Robber's own view sees the location.
	var own_view := ViewFilter.filter_player(robber, "carol", g)
	assert_eq(own_view["location"], "n_secret")


func test_robber_location_revealed_on_exposure_round() -> void:
	for round_value in Const.EXPOSURE_ROUNDS:
		var g := _make_game(round_value, Const.STATUS_PLAYING)
		var robber := _make_player("carol", "n_secret")
		var cop_view := ViewFilter.filter_player(robber, "alice", g)
		assert_eq(cop_view["location"], "n_secret",
			"round %d should reveal location" % round_value)


func test_robber_location_revealed_when_finished() -> void:
	var g := _make_game(5, Const.STATUS_FINISHED)
	var robber := _make_player("carol", "n_secret")
	var cop_view := ViewFilter.filter_player(robber, "alice", g)
	assert_eq(cop_view["location"], "n_secret")


func test_cop_locations_always_visible() -> void:
	var g := _make_game(2, Const.STATUS_PLAYING)
	var cop := _make_player("alice", "n_visible")
	# Even from the robber's perspective, cops are public.
	var v1 := ViewFilter.filter_player(cop, "carol", g)
	assert_eq(v1["location"], "n_visible")
	# And from another cop's perspective.
	var v2 := ViewFilter.filter_player(cop, "bob", g)
	assert_eq(v2["location"], "n_visible")


func test_peer_id_always_stripped() -> void:
	var g := _make_game(2, Const.STATUS_PLAYING)
	var p := _make_player("alice", "n1")
	var v := ViewFilter.filter_player(p, "alice", g)
	assert_false(v.has("peer_id"))


func test_filter_all_players_handles_mixed_recipients() -> void:
	var g := _make_game(2, Const.STATUS_PLAYING)
	var alice := _make_player("alice", "n_a")
	var bob := _make_player("bob", "n_b")
	var carol := _make_player("carol", "n_c")
	var arr_for_cop := ViewFilter.filter_all_players([alice, bob, carol], "alice", g)
	assert_eq(arr_for_cop[0]["location"], "n_a")
	assert_eq(arr_for_cop[1]["location"], "n_b")
	assert_eq(arr_for_cop[2]["location"], "")  # robber hidden from cop
	var arr_for_robber := ViewFilter.filter_all_players([alice, bob, carol], "carol", g)
	assert_eq(arr_for_robber[2]["location"], "n_c")  # robber sees self
