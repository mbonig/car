## ADDED Requirements

### Requirement: Calling a mole vote

While `Game.status == 'playing'` AND `Game.mole != ""` AND `Game.mole_expelled == false` AND `Game.mole_vote == null`, any player currently in the cop turn order SHALL be able to call a mole vote via a `call_mole_vote` RPC. The server SHALL reject the call in any other circumstance (Robber calling, game not playing, mole already found, another vote already open, caller already expelled).

#### Scenario: Cop opens a vote

- **GIVEN** a `playing` game with a Mole assigned and no active vote
- **WHEN** a cop sends `call_mole_vote`
- **THEN** the server sets `Game.mole_vote = { caller, deadline_ms = now + 60_000, votes = {} }`
- **AND** broadcasts `gameUpdated` so every client sees the vote is open
- **AND** any pending turn timer is paused with its remaining time stored

#### Scenario: Robber cannot call a vote

- **WHEN** the Robber sends `call_mole_vote`
- **THEN** the server rejects the action and no `mole_vote` is created

#### Scenario: No vote after mole is found

- **GIVEN** `mole_expelled == true`
- **WHEN** any player sends `call_mole_vote`
- **THEN** the server rejects the action

#### Scenario: No nested votes

- **GIVEN** `mole_vote != null`
- **WHEN** any player sends `call_mole_vote`
- **THEN** the server rejects the action

#### Scenario: Expelled player cannot call a vote

- **GIVEN** a player is in `Game.expelled_players`
- **WHEN** they send `call_mole_vote`
- **THEN** the server rejects the action

### Requirement: Vote eligibility and ballot rules

When a vote is open, every player in the **current cop turn order** (i.e., not in `expelled_players`) SHALL be eligible to cast exactly one ballot via `cast_mole_vote(target: String)`. The target MUST be a username present in the current cop turn order. Voters MAY change their vote any time before the deadline. The Robber is NOT eligible to vote. Bots in the cop turn order MUST be made to cast a random eligible ballot (excluding themselves) on the next idle frame after the vote opens.

#### Scenario: Cop casts a vote

- **GIVEN** `Game.mole_vote != null`
- **WHEN** an eligible cop sends `cast_mole_vote(target = "Bob")`
- **AND** "Bob" is an eligible target
- **THEN** the server sets `Game.mole_vote.votes[voter] = "Bob"` and broadcasts `gameUpdated`

#### Scenario: Cop changes their vote

- **GIVEN** a voter has already cast `cast_mole_vote("Bob")`
- **WHEN** the same voter sends `cast_mole_vote("Carol")` before the deadline
- **THEN** their ballot updates to "Carol"; no second tally row appears

#### Scenario: Robber's vote is rejected

- **WHEN** the Robber sends `cast_mole_vote(...)`
- **THEN** the server rejects it and no state changes

#### Scenario: Vote for an invalid target is rejected

- **WHEN** a voter sends `cast_mole_vote(target = "Eve")` where "Eve" is the Robber, a bot's name that isn't in the cop order, an expelled player, or a non-player
- **THEN** the server rejects it and no state changes

#### Scenario: Bot casts a random eligible vote

- **GIVEN** a vote opens with a bot in the cop turn order
- **WHEN** the bot's next idle frame fires
- **THEN** the bot casts `cast_mole_vote` for a uniformly random eligible target other than itself

### Requirement: Vote resolution

A mole vote SHALL resolve when either (a) every eligible voter has cast a ballot, OR (b) `now >= mole_vote.deadline_ms`. Resolution rules:
- Tally each candidate's vote count from `mole_vote.votes`.
- If exactly one candidate has a vote count strictly greater than every other candidate's count, that candidate is the **expelled** player.
- Otherwise (tie at the top, or zero votes cast), the vote resolves with no expulsion.
- The server SHALL set `Game.mole_vote = null` and broadcast `mole_vote_resolved` carrying `{ result, expelled, votes, was_mole }`. (Field `expelled` is `""` if `result == 'no-majority'`. Field `was_mole` is `true` iff `expelled == Game.mole`.)
- The paused turn timer SHALL resume with its remaining time.

#### Scenario: Strict majority elects expulsion

- **GIVEN** an open vote with eligible voters {A, B, C} and ballots A→B, B→B, C→A
- **WHEN** the vote resolves
- **THEN** B is expelled (2 > 1)
- **AND** `mole_vote_resolved` carries `result = 'expelled', expelled = 'B'`

#### Scenario: Tie at the top → no expulsion

- **GIVEN** an open vote with eligible voters {A, B} and ballots A→B, B→A
- **WHEN** the vote resolves
- **THEN** no expulsion occurs
- **AND** `mole_vote_resolved` carries `result = 'no-majority', expelled = ''`

#### Scenario: All abstentions → no expulsion

- **GIVEN** an open vote where no voter casts a ballot
- **WHEN** the 60-second timer fires
- **THEN** the vote closes with `result = 'no-majority'`

#### Scenario: Early resolution when all eligible voters have cast

- **GIVEN** an open vote with three eligible voters and three ballots cast
- **WHEN** the third ballot lands at the server
- **THEN** the vote resolves immediately (without waiting for the deadline) and `mole_vote_resolved` is broadcast

#### Scenario: Move RPCs are rejected while a vote is open

- **GIVEN** `Game.mole_vote != null`
- **WHEN** the current-turn player sends `moveToNode`
- **THEN** the server rejects it; no move resolves

### Requirement: Expelled player removed from turn rotation

When a vote expels a player, the server SHALL:
- Append the player's username to `Game.expelled_players`.
- Remove the player from `Game.cops` (preserving the order of the remaining cops).
- If the expelled player was the `currentTurn` holder, advance `currentTurn` to the next non-expelled player.
- Keep the player's network connection alive; they continue receiving `gameUpdated` broadcasts and can spectate the rest of the game.
- The expelled player MUST NOT be eligible to vote in any future mole vote.

#### Scenario: Expelled cop skipped in turn order

- **GIVEN** `Game.cops == [A, B, C]` and `currentTurn == A`
- **WHEN** B is expelled
- **THEN** `Game.cops == [A, C]` and `currentTurn` stays `A`
- **AND** after A moves, `currentTurn == C`, then the Robber, then back to A

#### Scenario: Expelling the current-turn holder advances the turn

- **GIVEN** `currentTurn == B` (B is in cop order)
- **WHEN** B is expelled
- **THEN** `currentTurn` advances to the next non-expelled player in cop order
- **AND** B does not get the move back

#### Scenario: Expelled cop cannot vote later

- **GIVEN** A was expelled in a prior vote and B later opens a new vote
- **WHEN** A sends `cast_mole_vote`
- **THEN** the server rejects it

### Requirement: Robber exposure window after successful Mole expulsion

If a vote resolves with `was_mole == true`, the server SHALL set `Game.mole_expelled = true` and `Game.robber_exposed_until_round = max(Game.robber_exposed_until_round, Game.round + 2)`. The Robber's location SHALL be visible to all peers (via the standard `is_robber_exposed` predicate) for as long as `Game.round <= Game.robber_exposed_until_round`. If the resolved vote did NOT expel the Mole, no exposure occurs and `mole_expelled` remains `false`; another vote may be called later.

#### Scenario: Successful Mole expulsion exposes the Robber for two Robber moves

- **GIVEN** the Robber is at node X and `Game.round == 5` when a vote resolves with `was_mole == true`
- **WHEN** the vote closes
- **THEN** `mole_expelled = true` and `robber_exposed_until_round = 7`
- **AND** every cop's `gameUpdated` payload carries the Robber's true location for rounds 5, 6, and 7
- **AND** starting at round 8, the Robber's location is redacted again

#### Scenario: Expelling a non-Mole does not expose the Robber

- **GIVEN** a vote resolves with `expelled = "Alice"` where Alice is not the Mole
- **WHEN** the vote closes
- **THEN** `mole_expelled = false`, `robber_exposed_until_round` is unchanged
- **AND** the Robber's location remains redacted to cops on non-exposure rounds

#### Scenario: Mole vote becomes unavailable after Mole is expelled

- **GIVEN** `mole_expelled == true`
- **WHEN** any cop attempts `call_mole_vote`
- **THEN** the server rejects it; the in-game button is hidden client-side

### Requirement: Vote events recorded in the move log for replay

The server SHALL persist a `MoleVoteOpenAction { caller, deadline_ms }` at vote start and a `MoleVoteCloseAction { result, expelled, votes, was_mole }` at vote resolution, interleaved by timestamp with normal `MoveAction` entries. The replay engine SHALL apply these in timestamp order, reproducing the vote pause, expulsion, and exposure window on playback.

#### Scenario: Replay reproduces vote and exposure

- **GIVEN** a finished game where round-5 vote successfully expelled the Mole
- **WHEN** the replay scrubs through round 5 to round 8
- **THEN** the replay state shows `mole_vote != null` for the duration of the open vote
- **AND** the Robber's piece is visible to the (replay-perspective cop) viewer for rounds 5, 6, 7
- **AND** the Robber's piece is hidden again at round 8 (unless the round is an `EXPOSURE_ROUNDS` member)
