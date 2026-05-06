class_name PathType extends RefCounted

# Robber path-type classification.
# Per spec §5.2 priority order is long > medium > short. Per §17 the "short"
# classification is a fallback even if neither endpoint has is_short set;
# we deliberately preserve that quirk.

static func classify(prev: MapNode, next: MapNode) -> String:
	if prev == null or next == null:
		return Const.PATH_SHORT
	if prev.is_long and next.is_long:
		return Const.PATH_LONG
	if prev.is_medium and next.is_medium:
		return Const.PATH_MEDIUM
	return Const.PATH_SHORT


static func color_for(path_type: String) -> Color:
	match path_type:
		Const.PATH_LONG: return Palette.PATH_LONG
		Const.PATH_MEDIUM: return Palette.PATH_MEDIUM
		_: return Palette.PATH_SHORT


static func short_label(path_type: String) -> String:
	match path_type:
		Const.PATH_LONG: return "L"
		Const.PATH_MEDIUM: return "M"
		_: return "S"
