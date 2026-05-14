## Context

The Godot port of Cops & Robbers is a server-authoritative networked game with one dedicated headless server hosting many concurrent games over ENet. The defining architectural decision (locked in [[project_overview]]) is **per-recipient redaction**: hidden info like the Robber's location is sent to the Robber but stripped out for cop clients via a single `ViewFilter` module that loops over peers and calls `rpc_id()` with a filtered copy of the state. There is no `MultiplayerSynchronizer` for game state.

Adding the **Mole** role compounds the hidden-info surface area in two important ways:

1. **Mole identity is hidden info that is asymmetrically known** — the Robber and the Mole both know who the Mole is; everyone else does not. This is a new pattern: until now, the Robber's location was the only hidden datum, and it was known only to the Robber. The Mole's identity is the *first* piece of hidden info that has more than one "knower".
2. **Robber exposure becomes conditional and time-bounded** — when the Mole is expelled, the Robber's location is exposed for the next two Robber moves regardless of `EXPOSURE_ROUNDS`. Today exposure is a static lookup against `EXPOSURE_ROUNDS`; after this change it becomes a dynamic predicate combining the static rounds *and* the expulsion window.

The vote itself is a pause-the-world action: turn-timer must freeze, and the only legal interactions while the vote is open are casting votes (plus the disconnect/reconnect plumbing that has to keep working everywhere).

## Goals / Non-Goals

**Goals:**
- A creator-controllable toggle to enable the Mole, gated on ≥3 *human* players.
- Random role assignment among non-bots at game start, mutually exclusive with the Robber selection.
- Per-recipient visibility filtering so that Mole identity leaks to **exactly** the Robber + the Mole.
- A bounded-time pause-the-game vote with a strict-majority resolution and a deterministic expulsion + exposure-window outcome.
- Replays reproduce the vote and exposure-window exactly.

**Non-Goals:**
- Multiple Moles per game.
- Letting the Robber participate in the vote (the Robber takes no turn during a vote; the vote is a cop-only mechanism).
- A Mole-specific UI for sabotage actions beyond "do not vote yourself out". The Mole's only mechanical lever is their vote and their (cop-identical) movement.
- Bots as the Mole. Bots are already excluded from being the Robber for the same authoring reason (they have no hidden strategy); the Mole follows the same rule.
- Changing `MAX_ROUNDS`, `EXPOSURE_ROUNDS`, win conditions, or path-type classification.
- Saving in-progress mole votes across server restarts. A server restart aborts the vote (game returns to the move-pending state of whoever's turn was interrupted).

## Decisions

### D1. Mole identity lives on the `Game` record, not on `GamePlayer`

`Game.mole: String` holds the username; cops never receive a non-empty value (it's redacted to `""` for everyone except the Robber and the named Mole). The alternative — a per-`GamePlayer` `is_mole` flag broadcast inside the already-filtered player record — was rejected because the existing `ViewFilter` is keyed on the *recipient*, not on the *subject*, and adding "redact a boolean on player X for everyone except player Y and player Z" doubles the filter surface. Keeping it on `Game` lets `ViewFilter` reuse its existing "stamp this field empty unless the recipient is in the allow-list" path.

**Alternative considered:** add `is_mole: bool` on `GamePlayer` and filter per-recipient. Rejected — too easy to leak through a future broadcast that forgets to redact. One field on `Game` is auditable in one place.

### D2. Vote sub-status is a field on `Game`, not a separate `GameStatus`

`GameStatus` stays `'waiting-room' | 'setup' | 'playing' | 'finished'`. A vote pauses the game in-place: `Game.mole_vote: MoleVoteState?` is null normally and non-null while a vote is open. Move-handling RPCs reject moves when `mole_vote != null`. Turn timer freezes by reading "is a vote open" before decrementing.

**Alternative considered:** add `'mole-vote'` to `GameStatus`. Rejected — it would force every place that checks `status == 'playing'` to also accept `mole-vote`, which is risky in the replay engine and the win-check loop. A nullable side-channel is the smaller blast radius.

### D3. Vote uses strict majority of *cast* votes, with ties = no expulsion

Tally rules:
- Eligible voters: every player currently in the cop turn order (i.e., not previously expelled). The Robber does not vote.
- Each eligible voter has 60 seconds (synchronized server-side deadline) to cast one vote for a cop username. Voting for oneself is permitted (the Mole would prefer not to, but the rule is uniform).
- Abstentions: any voter who has not cast a vote when the timer fires is treated as abstain.
- Resolution at deadline (or earlier if everyone has voted):
  - If exactly one candidate has more votes than every other candidate, that candidate is expelled.
  - Tie at the top, or zero votes cast, → no expulsion. Vote closes with `result = 'no-majority'`.

**Alternative considered:** plurality with random tiebreak. Rejected — random expulsion based on a 1-1 tie is too punishing and creates a bad incentive for the Mole (force a tie, get a coin flip).

### D4. Exposure window: "next two Robber moves" = next two `robber_move_resolved` events after expulsion

When the **Mole is expelled**, set `robber_exposed_until_round = current_round + 2`. The exposure predicate becomes:

```gdscript
func is_robber_exposed(game: Game) -> bool:
    return (
        game.status == 'finished'
        or game.round in EXPOSURE_ROUNDS
        or game.round <= game.robber_exposed_until_round
    )
```

The boundary `<=` means: if the Mole is expelled when `round == 5`, the Robber is exposed at the moment of expulsion *and* through rounds 6 and 7 (the next two Robber moves, since `round` increments on the Robber's turn). After the Robber's 7th-round move resolves, `round` is 8 (>7) on the next state read, and exposure ends naturally.

**Edge case — vote during the Robber's setup placement:** the vote can only be called during `status == 'playing'`, so this is impossible by construction. Round is always >= 1 when a vote is allowed.

**Edge case — vote at round 14:** if the Mole is expelled at round 14, `robber_exposed_until_round = 16`. The Robber wins at round 16 anyway, so this collapses into "Robber visible for the final two moves". Acceptable.

**Alternative considered:** count "robber moves" rather than rounds. Rejected — the round counter already increments exactly on the Robber's turn, so it's the same value with less new state.

### D5. Per-recipient broadcasting goes through one filter call

Extend `ViewFilter.filter_game_for(recipient_username, game)` to:
- Clear `game.mole` unless `recipient_username in [game.robber, game.mole]`.
- For each `GamePlayer` in the player list, set `location = ""` if the player is the Robber AND `not is_robber_exposed(game)` AND `recipient_username != game.robber`.
- Leave `mole_vote` (a public state) untouched.

The "Mole and Robber learn the Mole's identity at game start" handshake reuses the post-setup broadcast that already sends each player their first authoritative `game_updated`. No new "tell the Mole privately" RPC.

### D6. Bots in a vote

When a vote opens:
- Bots are not eligible to *call* a vote (they have no vote-call action). Only humans can call.
- Bots that are cops *are* eligible to vote. The bot controller, when it sees `game.mole_vote != null`, casts a uniformly random vote among eligible candidates (excluding itself if possible — preserve "no self-incrimination" for symmetry with a reasonable human heuristic). It does so on the same idle-frame schedule it uses for moves.

This keeps games with bot cops from softlocking on vote deadlines and prevents bots from being a free majority for the Mole.

### D7. Replay records vote events as new move-log entries

The replay engine reads a flat list of timestamped actions. Today those are all `MoveAction`. Add two new action types:

- `MoleVoteOpenAction { caller, deadline_ms }`
- `MoleVoteCloseAction { result: 'expelled' | 'no-majority', expelled: String, votes: {voter -> target}, was_mole: bool }`

The replay player applies them in order: `Open` sets `game.mole_vote`, `Close` clears it and applies expulsion + exposure window. The exposure cue then plays naturally because `is_robber_exposed` reads the same predicate. Per-vote ballots are stored on `Close` so the viewer can see who voted for whom.

The Robber's hidden location during replay is still gated by the same predicate, so replays correctly show the exposure window after a successful Mole expulsion even with no special replay-side logic.

### D8. Waiting-room toggle is server-validated

`set_mole_enabled(enabled: bool)` RPC: creator-only, allowed only in `waiting-room`, allowed only when the player list has ≥3 non-bot players. The server is the source of truth for "human count"; the UI re-evaluates the gate on every `playerAdded`/`playerRemoved` broadcast and disables the checkbox locally. If a human leaves and brings the count below 3, the server force-flips `mole_enabled` back to false and broadcasts the change.

## Risks / Trade-offs

- **Risk:** Mole identity leaks via a code path that forgets to route through `ViewFilter` (e.g., a future bot/log/replay broadcast). → **Mitigation:** add a unit test that subscribes a fake "cop" peer to every server→client RPC and asserts `game.mole == ""` in every received payload. Make `ViewFilter` the only constructor for outbound `Game` payloads (private constructor + factory pattern in GDScript: a `static func to_wire(...)` that always strips, and a separate `for_recipient(...)` that conditionally unstrips).
- **Risk:** Vote ends in a tie repeatedly, stalling games of unmotivated cops. → **Mitigation:** the vote is opt-in (cops must actively call it). If they don't call, the game proceeds normally. Tie just resumes the game. No softlock.
- **Risk:** Cop accidentally calls a vote thinking it's free; expels a real cop; gives the Mole +1 advantage. → **Mitigation:** this is *intentional design tension* and matches the user's "Cops can continue having mole votes until they find the mole" rule. No mitigation in code; covered in the spec scenarios so it's obvious to readers.
- **Trade-off:** Exposure window of "next two Robber moves" is generous (effectively 6+ in-game turns of public Robber position). Calibrating shorter (one move? round-based?) is possible after playtesting. The user specified two; ship as specified.
- **Trade-off:** Single Mole only. A multi-Mole variant would require restructuring `Game.mole: String` to `Game.moles: String[]` and changing the redaction allow-list. Easy to extend later but not part of v1.
- **Risk:** Disconnect during a vote — voter never casts. → Treated as abstain. If the disconnected player reconnects before the deadline, they can still vote. Consistent with how moves handle disconnects (timer keeps running).

## Migration Plan

This is pre-release; no live data to migrate. New `Game` fields default to:
- `mole_enabled: false`
- `mole: ""`
- `mole_expelled: false`
- `expelled_players: []`
- `mole_vote: null`
- `robber_exposed_until_round: 0`

Existing in-memory games on the server during a deploy: server restart drops them already (no persistence across restarts for in-flight games). No rollback concerns.

## Open Questions

- **Q1:** Should a player expelled from the cop rotation also be ineligible to vote in *future* votes? The user's spec says they "must sit out the rest of the game", which is ambiguous on voting. **Tentative decision:** they cannot vote in future votes (they sit out *everything*). Confirm during apply.
- **Q2:** Should the "Call Mole Vote" button be hidden from the player who is the Mole (the Mole knows there's no point voting themselves out, and pressing it just helps the cops)? Mechanically irrelevant since the Mole would never press it — but a sophisticated Mole might *want* to call a vote to redirect suspicion. **Tentative decision:** keep the button available to all cops including the Mole. This is real social-deduction play.
- **Q3:** What happens to the 30-second move timer that was running when the vote was called? Pause-and-resume, or reset? **Tentative decision:** pause and resume with the remaining time intact. Matches the user's "pauses the game" wording.
