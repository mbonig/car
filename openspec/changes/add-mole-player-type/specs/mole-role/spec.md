## ADDED Requirements

### Requirement: Mole toggle in the Waiting Room

The Waiting Room scene SHALL expose an "Enable Mole" checkbox to the game creator that controls whether one cop will be secretly designated as the Mole when the game starts. The checkbox MUST be disabled and forced to `false` whenever the game contains fewer than 3 non-bot players. The server is authoritative on the human-count gate; client UI is a mirror.

#### Scenario: Creator with two humans cannot enable the mole

- **WHEN** a game in `waiting-room` has 2 human players and any number of bots
- **THEN** the "Enable Mole" checkbox is rendered disabled for the creator and `Game.mole_enabled == false`
- **AND** a `set_mole_enabled(true)` RPC from the creator is rejected by the server with no state change

#### Scenario: Third human joins, gate opens

- **WHEN** a third human player joins a `waiting-room` game
- **THEN** the server broadcasts `playerAdded` and the creator's "Enable Mole" checkbox becomes enabled (but remains unchecked unless the creator toggles it)

#### Scenario: Human leaves, gate closes and toggle forced off

- **GIVEN** a `waiting-room` game with 3 humans and `mole_enabled == true`
- **WHEN** one human leaves, bringing the count to 2
- **THEN** the server sets `mole_enabled = false` and broadcasts a `gameUpdated` reflecting the change
- **AND** the creator's checkbox returns to disabled+unchecked state

#### Scenario: Only the creator may toggle

- **WHEN** a non-creator sends `set_mole_enabled` to the server
- **THEN** the server ignores it and emits no broadcast

### Requirement: Mole role assignment at game start

When `Game.mole_enabled` is `true` at the moment the creator presses Start, the server SHALL select the Mole uniformly at random from the set of **non-bot, non-Robber** players, after the Robber has been selected. Bots MUST NOT be eligible to be the Mole. When `mole_enabled` is `false`, no Mole is assigned and `Game.mole == ""`.

#### Scenario: Mole picked from human cops

- **GIVEN** a `waiting-room` game with 4 humans (A, B, C, D) and `mole_enabled == true`
- **WHEN** the creator starts the game
- **THEN** the server picks one of {A, B, C, D} as Robber, then picks one of the remaining three humans as Mole
- **AND** `Game.mole` is set to that human's username
- **AND** the Robber is NOT also the Mole

#### Scenario: Bot is never the Mole

- **GIVEN** a `waiting-room` game with 3 humans and 2 bots, `mole_enabled == true`
- **WHEN** the game starts
- **THEN** `Game.mole` is one of the human, non-Robber usernames, never a bot username

#### Scenario: Mole disabled — no Mole assigned

- **GIVEN** `mole_enabled == false`
- **WHEN** the game starts
- **THEN** `Game.mole == ""` and game state otherwise matches the pre-existing rules

### Requirement: Mole identity is per-recipient hidden info

For every server→client broadcast that includes the `Game` record, the server SHALL replace `Game.mole` with `""` unless the recipient peer is the Robber OR the Mole. The Mole and the Robber SHALL receive their first `gameUpdated` with the unredacted `mole` value at the moment they transition into `setup`/`playing` status, with no separate identity-disclosure RPC.

#### Scenario: Cop receives redacted mole

- **WHEN** the server broadcasts `gameUpdated` to a cop peer who is neither the Robber nor the Mole
- **THEN** the received payload has `gameData.mole == ""`

#### Scenario: Robber receives the Mole identity

- **WHEN** the server broadcasts `gameUpdated` to the Robber peer
- **THEN** the received payload has `gameData.mole` set to the Mole's username

#### Scenario: Mole receives their own identity

- **WHEN** the server broadcasts `gameUpdated` to the Mole peer
- **THEN** the received payload has `gameData.mole` set to that peer's own username

#### Scenario: Reconnecting player gets correctly-filtered state

- **GIVEN** a player disconnects and reconnects mid-game
- **WHEN** the server replays the current `gameData` to the reconnected peer
- **THEN** `mole` is `""` for cop reconnects and populated for Robber/Mole reconnects

### Requirement: Mole's gameplay actions are identical to a cop's

The Mole SHALL take their turn in cop order, MUST be subject to the same move validation as any other cop (adjacency, 30s timer, etc.), and SHALL appear in the cop list and player UI as an ordinary cop to every player except the Robber and themselves. The Mole has no extra move type, no veto, and no inventory.

#### Scenario: Mole moves like a cop

- **WHEN** it is the Mole's turn during `playing`
- **THEN** the legal-destination set is exactly the nodes adjacent to the Mole's current location
- **AND** the 30-second turn timer applies
- **AND** a missed move forfeits the turn just like any cop
