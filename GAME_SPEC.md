# Cops & Robbers — Game Specification

A complete behavioral spec for re-implementing the existing Cops & Robbers game in Godot (or any other engine). This is a description of *what the game does today*, derived from the current TypeScript/React/Ampt codebase. It is mechanics-first; rendering and networking are described abstractly enough to port.

---

## 1. Game Premise

Cops & Robbers is an asymmetric, turn-based, hidden-information board game played on a graph of nodes connected by edges.

- One player is the **Robber**, hidden on the run.
- The remaining players are **Cops** chasing the Robber.
- All players move along the same graph. Each move travels exactly one edge to an adjacent node.
- The Robber's exact location is hidden from the Cops most of the time. The only clue Cops normally have is the *type of edge* (short / medium / long) the Robber used on each turn.
- On a fixed schedule of "exposure" rounds, the Robber's location is briefly revealed.
- Cops win by occupying the same node as the Robber. The Robber wins by surviving a fixed number of rounds.

---

## 2. Core Constants

These come from `api/config.ts` and game-manager code; keep them as named constants in the Godot port.

| Constant            | Value             | Meaning                                                                            |
| ------------------- | ----------------- | ---------------------------------------------------------------------------------- |
| `MAX_ROUNDS`        | `15`              | The Robber survives by completing this many rounds.                                |
| `EXPOSURE_ROUNDS`   | `[3, 7, 12, 16]`  | Rounds on which the Robber's previous location is exposed in the move log. (Round 16 is unreachable since `MAX_ROUNDS = 15`; preserved for parity with original.) |
| `MIN_PLAYERS`       | `3`               | Minimum players required to start a game.                                          |
| `EDGE_COST`         | `1`               | All edges are weight-1 for pathfinding (uniform graph).                            |
| `FINISHED_TTL`      | `30 minutes`      | Finished games and their associated data are purged this long after game ends.     |

Player count balance, used as a hint in the lobby UI:
- 3–4 players → "Robber advantage"
- 5 players → "Balanced"
- 6+ players → "Cop advantage"

There is no hard maximum player count.

---

## 3. Data Model

### 3.1 Map (`GameMap`)

A map is an undirected graph of nodes and edges, plus optional rendering hints.

```
MapNode {
  id:        string      // unique, stable
  position:  { x, y }    // 2D world coordinates (floats; can be large, e.g. ±5000)
  isShort:   bool        // node lies on the short-line network
  isMedium:  bool        // node lies on the medium-line network
  isLong:    bool        // node lies on the long-line network
}

MapEdge {
  nodes:          [MapNode, MapNode]  // exactly 2 nodes; undirected
  isBezier:       bool   (optional)   // rendering only: draw as cubic Bezier
  controlPoints:  [{x,y}, ...] (optional) // Bezier control points
}

GameMap {
  nodes: MapNode[]
  edges: MapEdge[]
}
```

Notes:
- A node can belong to any combination of the three line types (e.g. `isShort && isMedium && isLong` is allowed, and common).
- Path-type classification of a *move* is a property of the **two endpoints together**, not of the edge itself (see §5.2). The booleans on nodes are the source of truth.
- `position` is in arbitrary world units. The frontend renders inside a Konva Stage with pan/zoom; coordinates can be negative and span thousands of units.

### 3.2 Players

```
GamePlayer {
  playerName:    string   // unique per game; used as the player's identity key
  joinedAt:      number   // unix ms
  connectionId:  string   // network/session handle (renderer-specific)
  location:      string   // current node id; undefined before first placement
  isBot:         bool
}
```

A player has exactly one location. There is no concept of multiple pieces, inventory, tickets, stamina, or per-player resources. Movement is unrestricted other than adjacency.

### 3.3 Game

```
GameStatus = 'waiting-room' | 'setup' | 'playing' | 'finished'

ExposedPosition {
  id:    string   // node id where the robber was
  empty: bool     // legacy/optional; true if no prior move recorded
}

Winner = 'robber' | 'cops'

Game {
  id:           string
  name:         string
  map:          string         // map key (e.g. "map#01")
  creator:      string         // username
  status:       GameStatus
  startedAt:    number         // unix ms, set when game leaves waiting-room
  nodes:        MapNode[]      // copied into the Game when it starts
  edges:        MapEdge[]      // copied into the Game when it starts
  cops:         string[]       // ordered list of cop usernames; turn order
  robber:       string         // single robber username
  currentTurn:  string         // username whose turn it is
  round:        number         // 0..MAX_ROUNDS+1
  maxMoves:     number         // mirrors MAX_ROUNDS (15); historical
  robberMoves:  (string | ExposedPosition)[]   // see §5.3
  winner:       Winner         // set when status = 'finished'
  ttl:          ISO timestamp  // expiration for finished games (30 min after end)
}
```

The map's `nodes` and `edges` are *copied into* the Game record at the moment the game starts. The map definition itself can change later without affecting in-progress games.

---

## 4. Game Lifecycle

### 4.1 Phases

1. **`waiting-room`** — Game has been created. Players join. The creator may add or remove bots and may change the selected map. The game cannot start until at least 3 players (real or bot) are present, but at least one must be a non-bot (because the Robber is selected from non-bots only).

2. **`setup`** — Triggered when the creator presses Start. The server:
   - Loads the chosen map's nodes and edges into the Game record.
   - Picks the Robber **uniformly at random from non-bot players**.
   - Builds the cop list as everyone else (real and bots), preserving original join order minus the Robber.
   - Sets `currentTurn` to `cops[0]` 
   - Sets `round = 0`.

   In setup, players take turns placing themselves. **Any node is a legal placement** (no adjacency restriction). Turn order during setup is the same as during play: all cops in order, then the Robber. Players have 30 seconds to pick their starting location. If this timer expires, the player is placed randomly.

3. **`playing`** — Triggered the moment the Robber has placed (i.e., immediately after the Robber's setup move). All subsequent moves are constrained to adjacent nodes.

4. **`finished`** — Triggered when a win condition fires. The Game is stamped with a `winner` and a 30-minute `ttl`; all of the Robber's previously-anonymous moves become exposed (positions revealed in the move log).

### 4.2 Turn order

Turn order is **fixed** for the whole game:

```
cops[0] → cops[1] → ... → cops[N-1] → robber → cops[0] → ...
```

Each player takes exactly one move per turn. A player has 30 seconds to make their move. If no move is made after 30 seconds, the player loses their move and it progresses to the next player in turn. This time is on display to all users all the time and begins flashing when there are 5 seconds left. 

### 4.3 Round counter

`round` increments **the moment the Robber's turn begins to be processed**, before resolving the Robber's move. Concretely: when the player whose turn it currently is happens to be the Robber, `round` becomes `round + 1` for that move. Implication:

- After each cop move, `round` is unchanged.
- After each Robber move, `round` is one higher than it was before.
- Setup ends with `round = 1` (the Robber's setup placement triggers the +1, even though it produces no entry in `robberMoves`; see §5.3).
- The first "real" Robber move ends with `round = 2`.
- The 14th real Robber move ends with `round = 15`.
- The 15th real Robber move ends with `round = 16` → Robber wins (see §6).

### 4.4 Exiting setup

Setup ends as soon as the Robber has placed. Detection: `status == 'setup'` and the player who just moved is the Robber → set `status = 'playing'`. The Robber's setup placement is considered "round 1" by the round counter but does **not** push an entry to `robberMoves`.

---

## 5. Movement

### 5.1 Validation

A move is `{ username, gameId, location }`. Server rules:

1. The player whose turn it is must be `username`.
2. If `status == 'setup'`, any node id present on the map is valid.
3. If `status == 'playing'`, the move is valid iff:
   - The target node is **different** from the player's current location, AND
   - There exists an edge whose `nodes` include both the player's current location and the target.

There is no fog-of-war on cops' own movement — a cop sees the entire map. There is no path-type restriction on cops' moves; cops can use any incident edge.

### 5.2 Path-type classification (Robber moves)

When the Robber moves from `prev` to `next`, the path type is computed from the two nodes:

```
isShortLine  = prev.isShort  && next.isShort
isMediumLine = prev.isMedium && next.isMedium
isLongLine   = prev.isLong   && next.isLong

if isLongLine   → "long"
elif isMediumLine → "medium"
else            → "short"
```

Priority order is **long → medium → short**. "Short" is the fallback even if neither endpoint is on a short line. (The original code does not require an actual short-line membership for the "short" classification.)

Cops do not use this classification for their own moves; it is only stored for the Robber.

### 5.3 The Robber move log

`game.robberMoves` is an append-only list that the cops read. Each entry is one of:

- A **string** (`"short" | "medium" | "long"`) — a vague clue, only the path type used.
- An **`ExposedPosition`** (`{ id }`) — a specific node id where the Robber **was** at the start of that move (i.e., the node they moved *from*).

A new entry is appended **only** when the Robber moves, and only if `round != 0` (skipping the Robber's setup placement). The decision is:

```
if game.round (read BEFORE the +1 for this move) is in EXPOSURE_ROUNDS
   OR the move ends the game:
    push { id: prevLocation }
else:
    push pathType
```

Important consequences:
- `robberMoves[i]` is the `i`th real Robber move (0-indexed).
- Exposure rounds 3, 7, 12 produce exposed entries at `robberMoves[2]`, `robberMoves[6]`, `robberMoves[11]` respectively.
- An exposed entry reveals where the Robber **was**, not where they are now — by the time the cops see it, the Robber has already moved.
- When the game ends, *all* prior entries are conceptually replaced by their exposed forms (the server resends/persists in a state where cops see everything, e.g., during replay).

### 5.4 Visibility of player locations

When broadcasting state, the Robber's `location` is stripped to `undefined` for non-Robber recipients **unless**:
- `status == 'finished'`, OR
- `game.round` is in `EXPOSURE_ROUNDS`.

Cop locations are always visible to everyone. The Robber sees the Robber's own location at all times.

In the Godot port, this fog can be implemented either server-authoritatively (don't send the Robber's location to cop clients) or — for a local-only port — by hiding the sprite client-side based on the same predicate.

---

## 6. Win Conditions

After every move, the server evaluates:

1. **Cops win** if any cop's `location` equals the Robber's `location`. (Equality of node ids — being on the same node, not adjacent.)
2. **Robber wins** if `round > MAX_ROUNDS` (i.e., `round >= 16`). This is checked using the *post-increment* round value, so it triggers on the move that *would* have been Robber's 16th-round move, but in practice fires immediately after the Robber's 15th in-game move resolves.
3. Otherwise the game continues.

When a win fires:
- `status = 'finished'`
- `winner` is set
- `ttl` is set to now + 30 minutes
- `currentTurn` is still advanced (cosmetic; no further moves accepted)
- The final move's `robberMoves` entry is forced to `ExposedPosition` form (game-end reveal)

There is no draw condition. There is no surrender, timeout, or forfeit (a stalled game just sits).

---

## 7. Bots

Bots are first-class players, marked `isBot: true`. They cannot be the Robber (the Robber is chosen from non-bots only). They take their turn synchronously after the previous player's move resolves — there is no animation delay; in the original code a bot move is invoked directly in the same handler that just processed the prior move.

### 7.1 Bot placement (during setup)

The bot picks a **uniformly random node** from the map.

### 7.2 Bot movement (during play)

The bot is always a cop in practice. Its strategy:

1. Compute the shortest path (Dijkstra, all edges weight 1) from its current location to the Robber's *current actual* location.
   - **Note:** The bot has perfect information about the Robber's location. This is a known property of the existing implementation; replicate or harden as desired in the port. A "fair" bot that obeys exposure rules is a future improvement.
2. Take the first edge of that path (move one node toward the Robber).

If multiple shortest paths exist, the bot uses whichever one Dijkstra returns first.

There is no bot for the Robber role.

---

## 8. Maps

The shipping game has three maps: `map-01`, `map-02`, `map-03`. Each is stored as JSON with the same `GameMap` structure described in §3.1.

Stylized counts (from the existing data):
- `map-01`: medium-sized graph
- `map-02`: similar size
- `map-03`: roughly twice as many nodes / edges (~80 lines vs ~40)

Map authoring (the original has a built-in editor; a Godot port can provide a tool scene or accept JSON):
- Place nodes at `(x, y)` and toggle `isShort` / `isMedium` / `isLong`.
- Connect nodes with edges. Optionally mark edges as Bezier and supply control points purely for visual flair.
- The graph is undirected.
- Nodes have **no labels or stable names**, only ids; the visual representation is just colored circles.

Recommended visual treatment (matches the original):
- Edges colored by path type using the *node* booleans they connect — e.g., a green hue for short, orange for medium, red for long. (Since nodes can belong to multiple line types, a clean scheme is to draw multiple edges or layered strokes per shared type.)

---

## 9. Rendering & UX

This section is engine-agnostic. Treat as required user-visible behavior; pick Godot primitives to match.

### 9.1 Map canvas

- A pannable/zoomable 2D view over a large coordinate space (the source maps go to ±5000 units).
- Nodes are circles; edges are lines or quadratic/cubic Bezier curves.
- Node hit-testing for clicks/taps; hover-highlight indicates legal move destinations during the player's own turn.
- During a move, animate or just snap a "movement marker" line from the player piece to the target node. The original snaps.

### 9.2 Player pieces

- Each player has a colored circle drawn on top of their current node.
- Color assignment (port these literal hex values for parity):
  - Robber: `#e74c3c` (red)
  - Cops, in cop-list order: `#3498db`, `#9b59b6`, `#1abc9c`, `#f39c12`, `#2ecc71`, `#e67e22`
- The Robber's piece is hidden from cops except on exposure rounds and at game end. Show it to the Robber player at all times.

### 9.3 Top bar / HUD

- Round counter: `current / 15`
- Whose turn it is, with a "Your turn" affordance for the local player
- List of cops with their colors and names
- Robber name and color
- The Robber move log: a row of chips, one per Robber move so far. A path-type chip shows just the type ("S" / "M" / "L") with a colored background; an exposed-position chip shows a small map-pin with the node id (or, more usefully, draws a marker on the map at that node for a moment).

### 9.4 Screens / scenes

| Scene             | Purpose                                                                                            |
| ----------------- | -------------------------------------------------------------------------------------------------- |
| Loading / Sign-in | Auth gate (Clerk in original; for Godot port, can be skipped or replaced).                         |
| Lobby             | List of joinable games (`waiting-room`, `setup`, `playing` statuses); "New Game" button.          |
| Waiting Room      | Game name, player list, balance hint, map selector (creator only), Add/Remove Bot, Start, Leave. |
| Game Board        | The map canvas + HUD during `setup` and `playing`.                                                 |
| Winner            | End-of-game overlay showing who won and a "Watch Replay" button.                                   |
| Replay            | Step through the recorded move list of a finished game; supports a slider/scrub.                  |
| AI Test           | Standalone scene for selecting two nodes and visualizing the Dijkstra path between them.          |
| Map Editor        | Author maps: place nodes, toggle line types, connect edges.                                       |

---

## 10. Networking & Action Protocol

The original uses WebSockets with JSON messages, plus REST for game listing/creation. For a Godot port you can keep this shape or collapse the whole thing into a local single-player + hot-seat experience. Either way, the same logical actions exist.

### 10.1 Client → server actions

All actions carry `{ type, gameId, token, ...payload }`. `token` is auth (drop for offline ports).

| `type`                     | Payload                       | Effect                                                                                |
| -------------------------- | ----------------------------- | ------------------------------------------------------------------------------------- |
| `join`                     | `{ username }`                | Add player to the game's player list. Allowed only in `waiting-room`.                 |
| `start`                    | `{ map? }`                    | Creator only. Transition `waiting-room → setup`. Optionally override the map choice.  |
| `moveToNode`               | `{ username, location }`      | Submit a move for the current turn. Server validates and resolves.                    |
| `addBot`                   | `{}`                          | Creator only. Append a bot player with a generated name (Faker-style in the original).|
| `removeBot`                | `{ username, botName }`       | Creator only. Remove the named bot.                                                   |
| `leave`                    | `{ player }`                  | Remove the player from the game.                                                       |
| `updatePlayerConnection`   | `{ username }`                | Reconcile the current connection id with the named player (reconnection).             |

### 10.2 Server → client broadcasts

| `type`           | Payload                              | When                                                                                 |
| ---------------- | ------------------------------------ | ------------------------------------------------------------------------------------ |
| `playerAdded`    | `{ gameId, player }`                 | Player joined (location stripped per §5.4).                                          |
| `playerRemoved`  | `{ gameId, player }`                 | Player left or was kicked.                                                           |
| `playerUpdated`  | `{ gameId, player }`                 | Any player state change (notably, `location` changes).                               |
| `gameUpdated`    | `{ gameId, gameData: Game }`         | Any change to the Game record. Always sent alongside `playerUpdated` after a move.   |

`gameData` does **not** include hidden state filtering — the Robber's location lives on the player record, which *is* filtered. The Game record is broadcast whole.

Bots do not have connections; the broadcast loop skips them.

### 10.3 REST surface (in the original)

| Method | Path                              | Effect                                                       |
| ------ | --------------------------------- | ------------------------------------------------------------ |
| GET    | `/api/game`                       | List all non-finished games.                                 |
| GET    | `/api/game/:gameId`               | Get one game with full move history (used for replay).        |
| GET    | `/api/game/:gameId/players`       | Get the player list for a game.                              |
| PUT    | `/api/game`                       | Create a new game (`waiting-room`); creator joined as first player. |
| PUT    | `/api/map?id=XX`                  | Upload/replace a map. (Creator/admin tooling.)               |

For a single-player Godot port, none of this is required; treat the actions in §10.1 as in-process function calls.

---

## 11. Persistence

The original uses Ampt's key/value store with these key shapes:

```
game:board:{gameId}              → Game
game:{gameId}:player:{username}  → GamePlayer
game:{gameId}:{timestampMs}      → MoveToNodeAction (full move log; replay source)
map#{id}                         → GameMap
connection:{connectionId}        → { connectionId, connectedAt, playerId? }
```

Each `moveToNode` action is persisted under a unique timestamp key; the replay screen reads `game:{gameId}:*`, separates player records from move records, and replays in timestamp order.

When a game finishes, every key under `game:{gameId}:*` has its `ttl` set to 30 minutes from now. After expiry, the game and its move log are deleted.

For the Godot port: a single save file per game (or one per active session) suffices. Keep the move list separately so replay is just "iterate".

---

## 12. Replay

A replay reconstructs game state turn-by-turn from the persisted move list and the map snapshot stored on the Game record.

Algorithm:
1. Start from a synthetic empty state: status `setup`, all players unplaced, `round = 0`.
2. For each move in timestamp order, apply the same logic as a live move (see §5 and §4.3) — including round increments, status transitions, robberMoves appends, and win checks.
3. At each step, surface to the viewer a faithful cop-perspective view: the Robber's location is hidden except on exposure rounds.
4. Provide a slider/seek; the viewer can scrub to any move.

At end of game, all robber moves are revealed (the original re-broadcasts in unstripped form when status flips to `finished`; replay should respect that and show full positions for moves at-or-before the end-of-game step).

---

## 13. Authentication & Identity

In the original, every WebSocket message carries a Clerk JWT. The server verifies it and attaches a canonical `username` derived from (in priority order):

1. `user.username`
2. `user.externalAccounts[0].username`
3. `user.firstName`
4. The local part of `user.emailAddresses[0].emailAddress` (i.e., `before@`).

For a single-player or hot-seat Godot port, replace with a local profile or a per-controller name prompt. The only contract the rest of the system needs is: a stable, unique-per-game string identifier.

---

## 14. End-to-end Sample Flow

A 3-player game on `map-01`:

1. Alice creates a game, status `waiting-room`. She is in the player list.
2. Bob and Carol join. Three players present.
3. Alice clicks Start. Server picks (say) Bob as Robber. `cops = [Alice, Carol]`. Status `setup`. `round = 0`. `currentTurn = Alice`.
4. Alice moves to any node (her choice, no adjacency restriction). `currentTurn = Carol`. Round still 0.
5. Carol places. `currentTurn = Bob`. Round still 0.
6. Bob places. Round becomes 1, status flips to `playing`, `currentTurn = Alice`. No `robberMoves` entry yet.
7. Alice moves to an adjacent node. Round 1, `currentTurn = Carol`.
8. Carol moves. Round 1, `currentTurn = Bob`.
9. Bob moves. Round becomes 2. `robberMoves[0]` appended, classified by Bob's previous-vs-new node attributes (e.g., `"medium"`).
10. ...this repeats. After Bob's 3rd real move, `robberMoves[2]` is `{ id: <node Bob was on at round 3> }` because round was 3 when getRobberMoves ran. Cops see it on the map.
11. ...at any point, if a cop ends a turn on Bob's node, the game ends with `winner = 'cops'`.
12. If Bob completes 15 real moves without being caught, his 15th move pushes `round` to 16, the win check returns `winner = 'robber'`, status flips to `finished`, all robber moves are exposed.

---

## 15. Suggested Godot Mapping

This is non-prescriptive; just a starting set of correspondences.

- `MapNode` → a `Node2D` (or `Marker2D`) child of a "Map" scene; metadata in a custom `Resource`.
- `MapEdge` → a `Line2D` or a `Path2D` (when Bezier) connecting two node markers.
- `GameMap` → a custom `Resource` (e.g., `MapData.tres`) loadable at runtime.
- `Game` state → a script-driven autoload or a single `GameController` node holding the authoritative state.
- Turn loop → a state machine on `GameController` advancing through `cops[i]` then `robber`, emitting signals like `turn_started(player)` and `move_resolved(player, from, to)`.
- Bot → a script that listens for `turn_started(player)`; if `player.is_bot`, computes Dijkstra and submits a move on the next idle frame.
- Replay → drive the same `GameController` state machine off a recorded list of moves with a scrubber UI.
- Multiplayer (optional) → Godot's high-level multiplayer API; the state machine remains server-authoritative and broadcasts the same events §10.2 describes.

---

## 16. Things Deliberately Not Specified

These are absent from the current game; do not add unless explicitly desired:

- No per-player resources (no tickets, energy, action points).
- No fog-of-war on cop positions (cops are always fully visible).
- No multi-step moves, sprints, or special abilities.
- No directional / one-way edges.
- No edge-type restrictions (cops are not limited to specific path types).
- No scoring or progression beyond binary win/loss.
- No matchmaking — players join games by id from a lobby list.
- No surrender, timeout, or auto-pass on disconnect.
- No spectator mode (replay aside).

---

## 17. Known Quirks (preserve or fix knowingly)

- `EXPOSURE_ROUNDS` includes `16`, which is unreachable. Harmless.
- The exposed position is the *previous* node, not the current one — i.e., cops always learn where the Robber *was*, never where they are. This is intentional and is the core tension of the game.
- The "short" classification is the fallback. A move between two nodes that share *no* line types is still classified "short" by the current code, even if neither endpoint has `isShort = true`. Decide whether to keep this fallback or treat it as an error.
- Bots have perfect knowledge of the Robber's actual location. If the port wants symmetric difficulty, gate bot pathfinding on `EXPOSURE_ROUNDS` (last known position) instead of the live position.
- The Robber's setup placement increments `round` to 1 even though no `robberMoves` entry is recorded for it. This keeps round numbering aligned with "real" robber turns thereafter.

## 18. Voice Communication

In waiting rooms and during games, there should be live voice communication. 

The overall experience with comms should be the same whether in the Waiting Room or in-game.

Next to each player name there is a microphone icon. Clicking the microphone icon will either mute and unmute the comms, if clicking on oneself. Or, if clicking on another player, will mute/unmute the comms for just yourself. When a user speaks, and their comms are enabled, their respective microphone icon should like up red as they talk. 

Clicking on the player name itself will bring up a modal window that allows the user to report the player for voice comm violation. When reported, a record should be written to a DynamoDB table recording the player name who reported the offense, the player that was reported, the day and time of the offense, the game_id of the game, and a pointer to the voice recording. 

Voice recordings should be stored in S3 and purged after 14 days. 

## 19. In game highlighting

To better describe locations and nodes in the game, each player gets to control a highlighter. All players see all other player's highlighters, except for the robber. So only cops get highlighters. The position of the highlighter is shared in real-time to all other players. The highlighter should be an arrow that is colored the same as the player's avatar/button color. 

On desktops with a mouse, this highlighter is controlled with mouse movements. On mobile, there is a button in the lower left that the player must press and hold. This 'activates' the highlighter and allows the user to move the highligther around the screen by dragging another finger. Releasing the button in the lower left freezes the highlighter in the current position.

In desktop, the highlighter should not interfere with the player selecting a node (if it is the player's turn). So, when it's the player's turn, then moving the cursor/highlighter over a node stops controlling the highlighter and switches to a finger which allows the user to select the node for movement.

## 20. The Mole (optional role)

The Mole is an opt-in social-deduction role. When enabled, one of the cops is secretly working for the Robber. The full requirements live in `openspec/changes/add-mole-player-type/specs/`; this section is the user-facing summary.

### 20.1 Enabling the Mole

- The Waiting Room shows an **"Enable Mole"** checkbox, visible to all players. Only the creator can toggle it. The checkbox is disabled (and forced to `false`) until the game has at least 3 **non-bot** players. The server is authoritative on this gate.
- When `Enable Mole` is on at the moment the creator presses Start, the server picks one non-bot, non-Robber player at random and assigns them the Mole role.
- Bots can never be the Mole (parity with bots never being the Robber).

### 20.2 Hidden info

- Only the Robber and the Mole know who the Mole is. Cops (including the Mole's HUD as far as other cops are concerned) see no indication of who the Mole is.
- The Mole moves and is targeted by win conditions exactly like a cop. The Mole's only mechanical lever is their `cast_mole_vote` ballot during a vote.

### 20.3 Calling a mole vote

- During `playing`, any cop in the current turn order can call a mole vote via the **"Call Mole Vote"** HUD button. The Robber cannot call a vote.
- Calling the vote pauses the game: the 30-second turn timer freezes with its remaining time, and no moves are accepted until the vote resolves.
- One vote may be active at a time. Once the Mole has been expelled (`mole_expelled == true`), no further votes can be called.

### 20.4 Voting

- All players currently in the cop turn order are eligible to cast one ballot (including the Mole). Expelled players cannot vote.
- Each voter has 60 seconds. Bots cast a uniformly random eligible ballot (excluding themselves) on the next idle frame after the vote opens.
- Voters can change their ballot any time before resolution.
- Resolution fires either when all eligible voters have cast or when the 60-second deadline elapses.

### 20.5 Resolving the vote

- Strict-majority rule: exactly one candidate must have strictly more votes than every other candidate.
- Ties at the top, or zero votes cast, resolve to **no-majority** — no expulsion, the game resumes.
- A successful expulsion removes the player from `Game.cops` (preserving order), appends them to `Game.expelled_players`, and advances `current_turn` past them if they held it.
- Expelled players stay connected — they continue to receive `gameUpdated` broadcasts and can spectate, but can't move or vote in any future vote.

### 20.6 Robber exposure after expelling the Mole

- If the resolved vote expelled the actual Mole, the server sets `robber_exposed_until_round = round + 2`.
- The Robber's location is visible to all peers while `round <= robber_exposed_until_round` (in addition to the static `EXPOSURE_ROUNDS` and the finished-game reveal).
- If the vote expelled a non-Mole, no exposure window opens and the cops may call another vote later.

### 20.7 Replay

- The move log records two new action types: `MoleVoteOpenAction { caller, deadline_ms }` and `MoleVoteCloseAction { result, expelled, votes, was_mole }`, interleaved by timestamp with `MoveAction` entries.
- The replay engine applies them in order so the open-vote modal, the expulsion, and the post-expulsion exposure window all reproduce automatically.

