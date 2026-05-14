## 1. Data model

- [x] 1.1 Add fields to `scripts/data/game_record.gd`: `mole_enabled: bool`, `mole: String`, `mole_expelled: bool`, `expelled_players: PackedStringArray`, `mole_vote: Resource` (nullable), `robber_exposed_until_round: int`. Initialize all to safe defaults; update any `to_dict` / `from_dict` serializers.
- [x] 1.2 Create `scripts/data/mole_vote_state.gd` as a `Resource` with `caller: String`, `deadline_ms: int`, `votes: Dictionary` (voter username → target username). Add `to_dict` / `from_dict` for replay persistence.
- [x] 1.3 Add two new action types in `scripts/data/move_action.gd` (or a new `vote_action.gd` if the file gets crowded): `MoleVoteOpenAction { caller, deadline_ms }` and `MoleVoteCloseAction { result, expelled, votes, was_mole }`. Make sure the replay player's action dispatcher can distinguish them from `MoveAction`.

## 2. Core game logic — role assignment & visibility predicate

- [x] 2.1 In `scripts/core/game_factory.gd`, after the existing Robber selection, if `mole_enabled` is true select the Mole uniformly at random from non-bot, non-Robber players; otherwise leave `mole` as `""`.
- [x] 2.2 In `scripts/core/game_logic.gd`, add `is_robber_exposed(game) -> bool` returning `game.status == 'finished' or game.round in EXPOSURE_ROUNDS or game.round <= game.robber_exposed_until_round`. Replace existing inline exposure checks with this helper.
- [x] 2.3 Add `is_mole_vote_callable(game, caller) -> bool` covering all reject conditions from `mole-vote.spec.md` (status, mole exists, not yet expelled, no nested vote, caller in cop order, caller not Robber).

## 3. View filter — per-recipient redaction

- [x] 3.1 In `scripts/net/view_filter.gd`, extend the `Game`-shaping function to clear `mole` to `""` unless the recipient is `game.robber` or `game.mole`.
- [x] 3.2 In the same filter, replace the existing Robber-location predicate with the new `is_robber_exposed(game)` call so that the post-expulsion window automatically exposes the Robber.
- [x] 3.3 Add a test/dev assertion: every outbound `Game` payload MUST flow through `ViewFilter` — wrap broadcasts with a helper and make direct `rpc()` of a Game payload an error in debug builds.

## 4. Waiting Room — toggle and gate

- [x] 4.1 Add an "Enable Mole" `CheckBox` to `scenes/lobby/waiting_room.tscn`, visible to all players, interactive only for the creator.
- [x] 4.2 In `scripts/ui/waiting_room.gd`, bind the checkbox to a `set_mole_enabled` RPC; recompute enabled/disabled on every `playerAdded` / `playerRemoved` / `gameUpdated` (disabled when human count < 3).
- [x] 4.3 In `scripts/net/server_lobby.gd`, implement `set_mole_enabled(enabled)` RPC: creator-only, `waiting-room` only, requires ≥3 humans; rejects silently otherwise. Persist on `Game.mole_enabled` and broadcast.
- [x] 4.4 In `scripts/net/server_lobby.gd`, on player-leave: if `human_count < 3`, force `mole_enabled = false` and re-broadcast.

## 5. Mole vote — server-side state machine

- [x] 5.1 In `scripts/net/server_game.gd`, add `@rpc call_mole_vote()`: validate via `is_mole_vote_callable`, set `Game.mole_vote = MoleVoteState.new(caller, now_ms + 60_000, {})`, pause the turn timer (store its remaining ms on the Game), broadcast filtered `gameUpdated`, record a `MoleVoteOpenAction` in the move log.
- [x] 5.2 Add `@rpc cast_mole_vote(target: String)`: validate voter (in cop order, not Robber, not expelled) and target (in cop order); set `Game.mole_vote.votes[voter] = target`; if every eligible voter has cast, call resolve immediately; otherwise broadcast `gameUpdated`.
- [x] 5.3 Add a server-side 60-second timer (or compare `now_ms` vs `deadline_ms` in the existing tick loop) that triggers vote resolution when fired.
- [x] 5.4 Implement `_resolve_mole_vote(game)`: tally counts, pick strict-majority winner or null, build `MoleVoteCloseAction`, mutate `Game` (`mole_vote = null`, apply expulsion + exposure-window if applicable), record action, broadcast `mole_vote_resolved` + filtered `gameUpdated`, resume turn timer with stored remaining ms, advance `currentTurn` past the expelled player if needed.

## 6. Expulsion mechanics

- [x] 6.1 Add a `_expel_player(game, username)` helper: append to `expelled_players`, remove from `Game.cops` preserving order, advance `currentTurn` past them if they were the current-turn holder.
- [x] 6.2 In move RPCs, reject moves from players in `expelled_players`. Also reject moves from anyone while `mole_vote != null`.
- [x] 6.3 In `cast_mole_vote`, reject ballots from players in `expelled_players`.
- [x] 6.4 In the win-check loop and turn-advancement loop, treat `Game.cops` as the source of truth — the expelled player is gone from cop order but still receives broadcasts.

## 7. Bot behavior

- [x] 7.1 In `scripts/bot/bot_controller.gd`, when `Game.mole_vote != null` and the bot is in cop order and has not yet cast a ballot, on the next idle frame send `cast_mole_vote(target)` where target is a uniformly random eligible cop other than itself.
- [x] 7.2 Confirm bots never trigger `call_mole_vote` (no bot-driven vote calls).
- [x] 7.3 Confirm bots are never assigned the Mole role (`game_factory` filters them out — covered by 2.1, add a unit test).

## 8. Client UI — game board

- [x] 8.1 In `scripts/ui/hud.gd` / `scripts/ui/game_board.gd`, add a "Call Mole Vote" button visible to cops (including the Mole) when `mole != ""`, `mole_expelled == false`, `mole_vote == null`, and `status == 'playing'`. Hide for the Robber and expelled players.
- [x] 8.2 Create a mole-vote modal: shows the deadline countdown, a list of votable cop usernames (radio buttons), the current tally per candidate (visible to all voters), and a "Cast" button that sends `cast_mole_vote`. Re-enables to change vote.
- [x] 8.3 Display a `mole_vote_resolved` toast/banner with the outcome (`"<name> was expelled — they were the Mole"`, `"<name> was expelled — they were not the Mole"`, or `"Vote inconclusive"`).
- [x] 8.4 Pause/hide the 30-second turn timer while a vote is open; restore it on resolution.
- [x] 8.5 Update `scripts/ui/player_row.gd` to show an "expelled" indicator (greyed-out, struck-through name) for players in `expelled_players`.
- [x] 8.6 Extend `scripts/ui/exposure_cue.gd` to fire during the post-expulsion window in addition to the static exposure rounds.

## 9. Replay support

- [x] 9.1 In `scripts/replay/replay_player.gd`, handle the two new action types: `MoleVoteOpenAction` sets `Game.mole_vote`; `MoleVoteCloseAction` clears it, expels if applicable, sets `robber_exposed_until_round`.
- [x] 9.2 Confirm replay rendering of mole vote: the modal/timer UI is replayable, and the post-expulsion exposure window is visible on the replay map without extra wiring (since visibility flows through `is_robber_exposed`).

## 10. Persistence

- [x] 10.1 In `scripts/persistence/server_store.gd`, ensure the new `Game` fields are saved and loaded. Add the two new action types to the per-game timestamped log alongside `MoveAction`.
- [x] 10.2 Confirm that a server restart drops in-flight votes safely (game returns to its move-pending state; no orphaned `mole_vote` in any persisted record — votes are in-memory only OR are loaded with a deadline-already-past sentinel that immediately resolves to `no-majority`).

## 11. Tests

- [x] 11.1 Unit test: `game_factory` with `mole_enabled=true` over many runs — Mole distribution is uniform among non-bot non-Robber players; bots are never the Mole.
- [x] 11.2 Unit test: `ViewFilter` redacts `mole` for cops and leaves it for the Robber and the Mole.
- [x] 11.3 Unit test: waiting-room gate — `set_mole_enabled(true)` rejected with 2 humans; accepted with 3; force-flipped to false when a human leaves bringing count below 3.
- [x] 11.4 Unit test: vote tally — strict majority elects expulsion; tie at top resolves `no-majority`; zero votes resolves `no-majority`; early resolution when all eligible voters have cast.
- [x] 11.5 Unit test: move RPC rejected while `mole_vote != null`; turn timer paused and resumes with original remaining time.
- [x] 11.6 Unit test: expelling current-turn holder advances `currentTurn`; expelled player removed from `Game.cops` preserving order.
- [x] 11.7 Unit test: exposure window — Mole expelled at round 5 → `robber_exposed_until_round == 7`; predicate returns true for rounds 5, 6, 7 and false for 8+ (unless `EXPOSURE_ROUNDS`).
- [x] 11.8 Unit test: non-Mole expulsion does NOT trigger exposure window; another vote can be called later.
- [x] 11.9 Unit test: `call_mole_vote` rejected after `mole_expelled == true`.
- [x] 11.10 Unit test: bot in cop order casts a random eligible ballot when a vote is open; never votes for itself; never calls a vote.
- [x] 11.11 Replay integration test: a recorded game with one successful mole expulsion replays with the modal visible during the vote window and the Robber visible during the exposure window.

## 12. Documentation

- [x] 12.1 Append a new section to `GAME_SPEC.md` describing the Mole role and the mole-vote sub-status, matching the spec scenarios.
- [x] 12.2 Update `README.md` if it lists game modes / features.
