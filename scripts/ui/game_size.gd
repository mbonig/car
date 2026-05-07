extends Node

## Global size multiplier for in-game graph drawables (NodeView, EdgeView,
## PlayerPiece, Highlighter). Drawables read `GameSize.multiplier` in their
## `_draw()` and connect to `multiplier_changed` to invalidate.
##
## Default is 2.0 — the bare visuals were too small when zoomed out. The
## bottom-right SizeTweak panel exposes this live for tuning. Once a final
## value is locked in, this autoload (and the per-file `* GameSize.multiplier`
## sites) can be inlined back into constants.

signal multiplier_changed(value: float)

const MIN_MULTIPLIER: float = 0.5
const MAX_MULTIPLIER: float = 4.0

var multiplier: float = 2.6:
	set(v):
		v = clampf(v, MIN_MULTIPLIER, MAX_MULTIPLIER)
		if is_equal_approx(v, multiplier):
			return
		multiplier = v
		multiplier_changed.emit(v)
