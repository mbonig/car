## Why

Cops & Robbers today is a pure "many-vs-one" chase: every cop is on the same team and the only hidden role is the Robber. Adding an optional traitor — the **Mole** — introduces a social-deduction layer the existing engine has no concept of, and creates new tension between cooperation and suspicion among cops. This is the most-requested gameplay extension from the original web build and is a natural fit for games of 4+ humans where the "Cop advantage" balance hint already kicks in.

## What Changes

- New player role **`mole`**, hidden among the cops. Selected uniformly at random from non-bot players at game start when enabled.
- New waiting-room toggle **"Enable Mole"** on the Waiting Room scene. Visible to all users but selectable by the creator only; disabled (and forced-off) until the game has 3 or more **human** (non-bot) players.
- Role-aware visibility:
  - Only the Robber and the Mole know who the Mole is.
  - Cops (non-mole) see no mole indicator.
- New in-game action **"Call Mole Vote"** available to any cop while the game is `playing` and a Mole exists, but no Mole has yet been expelled.
- New game phase / sub-status **`mole-vote`**:
  - Pauses the turn timer and any other moves until the vote resolves.
  - All cops (including the Mole) vote on one cop suspect.
  - 60-second vote timer; non-voters count as abstentions.
  - Strict majority of cast votes required to expel. Ties or no-majority → no expulsion, game resumes.
  - The expelled player remains in the game (can still see state, can still vote in any future mole vote that targets them irrelevant since they are out of rotation) but their slot is removed from the turn order for the remainder of the game.
- **Robber exposure follow-on**: when the vote successfully expels the **Mole**, the Robber's location is shown to all cops *immediately* and for the Robber's next two moves (i.e., until the start of the Robber's third move after expulsion). If the vote expels a non-Mole cop, no exposure happens; the Mole is still in play and the cops may call another vote later.
- Mole-vote action becomes permanently unavailable once the Mole has been expelled.
- **BREAKING (data model only — no save format compat needed; project is pre-release):** `Game` gains `mole_enabled: bool`, `mole: String`, `mole_expelled: bool`, `expelled_players: String[]`, `mole_vote: MoleVoteState?`, `robber_exposed_until_round: int`. `GamePlayer` gains nothing; expulsion is tracked at game level.

## Capabilities

### New Capabilities
- `mole-role`: Defines the Mole player role — how it is chosen, who knows about it, how its turn behavior differs (it doesn't — the Mole's *moves* are identical to a cop; only its *vote* and the engine's exposure logic differ when it is expelled), and how visibility is filtered per-recipient.
- `mole-vote`: Defines the call-vote action, the `mole-vote` paused sub-status, the 60-second timer, the vote tally rules (strict majority, ties = no expulsion), expulsion mechanics (removed from turn order, stays connected), and the post-expulsion exposure window (Robber visible for next two Robber moves only if the expelled player was the Mole).

### Modified Capabilities

> No prior `openspec/specs/` exist yet for game-rules subjects; the two new specs above will live alongside whatever the apply phase produces. If a `game-lifecycle` or `waiting-room` spec is later extracted from `GAME_SPEC.md`, this change's deltas to it would be: waiting-room gains the mole toggle, and `playing` gains the `mole-vote` paused sub-status.

## Impact

- **Code**:
  - `scripts/data/game_record.gd` — new fields (`mole_enabled`, `mole`, `mole_expelled`, `expelled_players`, `mole_vote`, `robber_exposed_until_round`).
  - New `scripts/data/mole_vote_state.gd` resource (caller, deadline_ms, votes map, target candidates).
  - `scripts/core/game_factory.gd` — role assignment at setup time when `mole_enabled`.
  - `scripts/core/game_logic.gd` — vote start/cast/resolve, turn-order skip for expelled players, exposure-window check on every broadcast.
  - `scripts/net/view_filter.gd` — per-recipient redaction of `mole` identity; per-recipient exposure during the post-expulsion window.
  - `scripts/net/server_game.gd` and `scripts/net/client_net.gd` — new RPCs: `set_mole_enabled`, `call_mole_vote`, `cast_mole_vote`, broadcast `mole_vote_updated`, `mole_vote_resolved`.
  - `scripts/net/server_lobby.gd` and `scripts/ui/waiting_room.gd` + `scenes/lobby/waiting_room.tscn` — checkbox plus 3-human-player gate.
  - `scripts/ui/game_board.gd` + `scripts/ui/hud.gd` — "Call Mole Vote" button, vote modal, vote-result banner, exposure cue extension.
  - `scripts/bot/bot_controller.gd` — bot cops never call a vote; if forced to vote (because a vote is open), they vote randomly among non-self cop suspects. Bots are never the Mole (parity with bots never being the Robber).
  - `scripts/replay/replay_player.gd` and `scripts/core/game_logic.gd` replay path — record vote events into the move log so replays reproduce them.
- **Tests**: new `tests/` cases for: enable-gate (<3 humans → can't toggle), role assignment (never a bot), per-recipient mole visibility, vote tally edge cases (tie, no majority, all abstain), expelled-player turn skip, post-expulsion exposure window math (exactly 2 robber moves), bot-in-vote behavior.
- **Networking**: 3 new client→server RPCs, 2 new server→client broadcasts. All vote-state broadcasts must continue to route through `ViewFilter` so the Mole's identity stays per-recipient-hidden.
- **No effect on**: map data, persistence schema beyond the new Game fields, voice comms, highlighter, exposure-round constants, MAX_ROUNDS, win conditions.
