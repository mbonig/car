class_name ReportModal extends AcceptDialog

## Modal that submits a voice-comm report (spec §18). Hosted by either the
## WaitingRoom or the GameBoard via _on_player_name_clicked. Calls
## ClientNet.send_report_player and listens for ClientNet.report_ack_signal
## to surface success/failure inline.

const MAX_REASON_LEN: int = 280

@onready var _target_label: Label = $VBox/Target
@onready var _reason_edit: TextEdit = $VBox/Reason
@onready var _status: Label = $VBox/Status

var _game_id: String = ""
var _reported: String = ""
var _submitted: bool = false


func _ready() -> void:
	# AcceptDialog provides "OK"; we override its semantics: confirmed = submit.
	confirmed.connect(_on_submit)
	# Keep the modal alive after confirm so we can show the ack inline.
	get_ok_button().text = "Submit Report"
	add_cancel_button("Cancel")
	close_requested.connect(queue_free)
	_reason_edit.text = ""
	_status.text = ""
	ClientNet.report_ack_signal.connect(_on_report_ack)


func open(game_id: String, reported_username: String) -> void:
	_game_id = game_id
	_reported = reported_username
	_target_label.text = "Reporting: %s" % reported_username
	title = "Report player"
	popup_centered(Vector2i(420, 240))


func _on_submit() -> void:
	if _submitted:
		return
	var reason: String = _reason_edit.text.strip_edges()
	if reason.length() > MAX_REASON_LEN:
		reason = reason.substr(0, MAX_REASON_LEN)
	_submitted = true
	_status.text = "Submitting…"
	ClientNet.send_report_player(_game_id, _reported, reason)
	# Hold the dialog open via a follow-up popup so the user sees the ack —
	# AcceptDialog auto-hides on confirmed; reopen.
	call_deferred("popup_centered", Vector2i(420, 240))


func _on_report_ack(_report_id: String, ok: bool, message: String) -> void:
	if not _submitted:
		return
	if ok:
		_status.text = "Report submitted. Thank you."
	else:
		_status.text = "Report failed: %s" % message
		_submitted = false  # let user retry
	# Auto-close on success after a brief moment.
	if ok:
		await get_tree().create_timer(1.5).timeout
		queue_free()
