# Cops & Robbers

An asymmetric, turn-based, hidden-information board game built in Godot 4.

One player is the **Robber**, hiding on a graph of interconnected nodes. Everyone else is a **Cop**, hunting them. Cops can see each other at all times — but the Robber's exact location is hidden, revealed only by the *type* of move they make and a handful of scheduled "exposure" rounds.

> Inspired by the Scotland Yard / 221B Baker Street family of games. This is a fresh Godot port of an earlier TypeScript/React/Ampt prototype; the full behavioral specification lives in [GAME_SPEC.md](GAME_SPEC.md).

---

## How the game works

### Setup

- 3 or more players (mix of humans and bots; bots can only ever be Cops).
- One player is chosen at random from the human players to be the Robber.
- Everyone else is a Cop. Turn order is fixed: `cop[0] → cop[1] → … → cop[N-1] → robber`, then repeats.
- Each player picks a starting node anywhere on the map (no adjacency rules during setup).

### Playing

- On your turn you have **30 seconds** to move to an *adjacent* node along an edge.
- Cops are always fully visible to everyone.
- The Robber is **invisible** to the Cops. After each Robber move, the Cops see only a clue: the *type* of edge they used.
  - **S** (short), **M** (medium), or **L** (long), determined by which line networks both endpoints belong to.
- On scheduled **exposure rounds (3, 7, and 12)**, instead of a clue, the Robber's previous node is revealed on the map. The Cops always learn where the Robber *was*, never where they currently are.

### Winning

- **Cops win** the moment any Cop ends a move on the same node as the Robber.
- **Robber wins** by surviving 15 full rounds without being caught.

### Bots

Bot Cops use Dijkstra to chase the Robber's true position one edge at a time. They're a useful filler when you don't have enough humans, but they play optimally — three human Cops will usually do better than three bots.

### Optional: the Mole

Games with 3+ humans can enable an **Enable Mole** toggle in the Waiting Room. When on, one cop is secretly assigned the Mole role — only the Robber and the Mole know who they are. The Mole moves like a cop but wants the Robber to survive. At any time during play, a cop can **call a mole vote** that pauses the game; if the cops correctly expel the Mole, the Robber's location is publicly revealed for the next two Robber moves. See [`GAME_SPEC.md`](GAME_SPEC.md) §20 for the full rules.

---

## Download & run

Pre-built desktop binaries are attached to every tagged release.

**[→ Latest release](https://github.com/mbonig/car/releases/latest)**

Pick the file for your OS:

| OS              | File                  |
| --------------- | --------------------- |
| Windows (x64)   | `cops_windows.exe`    |
| Linux (x86_64)  | `cops_linux.x86_64`   |
| macOS (universal, unsigned) | `cops_macos.zip` |

The game data is embedded directly into the binary — no separate `.pck` file to keep alongside it.

### Windows

1. Download `cops_windows.exe`.
2. Double-click to run. SmartScreen may warn the first time (the binary is unsigned); click *More info → Run anyway*.

### Linux

1. Download `cops_linux.x86_64`.
2. Make it executable and run:
   ```sh
   chmod +x cops_linux.x86_64
   ./cops_linux.x86_64
   ```

### macOS

The macOS build is **universal but unsigned**, so Gatekeeper will refuse it on first launch.

1. Download and unzip `cops_macos.zip`.
2. Strip the quarantine flag, then open:
   ```sh
   xattr -dr com.apple.quarantine "Cops and Robbers.app"
   open "Cops and Robbers.app"
   ```
   (Or right-click the app → *Open* → confirm in the dialog.)

---

## Playing online

The client connects to a hosted server by default — just launch the game, pick a username, and you'll see the lobby of open games. Create one or join an existing waiting room.

You'll need at least 3 players (humans and/or bots) before the creator can start a game. Player-count balance hints in the lobby:

- 3–4 players → Robber advantage
- 5 players → balanced
- 6+ players → Cop advantage

Voice chat is built in for waiting rooms and live games. Mute toggles live next to each player's name.

---

## Building from source

Requires **Godot 4.6.1**. Open `project.godot` in the editor, or use the headless export script:

```sh
GODOT=/path/to/godot bash scripts/build_desktop.sh
```

Outputs land in `build/`. The full server stack (matchmaking + dedicated game servers) lives under `sidecar/` and `cloudformation.yaml`; see those for self-hosting.

---

## License & credits

See [GAME_SPEC.md](GAME_SPEC.md) for the canonical game rules and design rationale.
