extends Node3D

signal host_pressed(port: int)
signal join_pressed(address: String, port: int)
signal leave_pressed

const PLATE_CENTER := Vector3(0, 0, -4)
const PLATE_RADIUS := 2.35
const SPAWN_HOST := Vector3(-2, 0.5, 3)
const SPAWN_GUEST := Vector3(2, 0.5, 3)

@onready var _deck: Node3D = $Lobby/Plate/Deck
@onready var _plate_collision: CollisionShape3D = $Lobby/Plate/Collision
@onready var _address: LineEdit = %Address
@onready var _port: LineEdit = %Port
@onready var _form: Control = %ConnectCard
@onready var _form_status: Label = %ConnectStatus
@onready var _session: Control = %SessionCard
@onready var _session_status: Label = %SessionStatus
@onready var _reticle: Control = %Reticle
@onready var _hud: Control = %PlayHUD
@onready var _hud_status: Label = %PlayStatus

var _plate_tween: Tween
var _connected := false
var _play_hud_visible := false


func _ready() -> void:
	%Host.pressed.connect(_on_host_pressed)
	%Join.pressed.connect(_on_join_pressed)
	%Leave.pressed.connect(_on_leave_pressed)
	_address.text_submitted.connect(_on_join_submitted)
	_port.text_submitted.connect(_on_join_submitted)
	_sync_visibility()


func set_connection(text: String, connected: bool) -> void:
	_form_status.text = text
	_session_status.text = text
	_connected = connected
	_sync_visibility()


func set_play_hud(text: String, visible_now: bool) -> void:
	_hud_status.text = text
	_hud_status.visible = not text.is_empty()
	_play_hud_visible = visible_now
	_sync_visibility()


func collapse_plate() -> void:
	if _plate_tween != null or not _deck.visible:
		return
	# May be called from a physics tick. Only the visual deck moves.
	_plate_collision.set_deferred("disabled", true)
	_plate_tween = create_tween().set_parallel(true)
	_plate_tween.tween_property(_deck, "position:y", -3.3, 0.48).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_plate_tween.tween_property(_deck, "rotation:z", -0.32, 0.48).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_plate_tween.chain().tween_callback(_deck.hide)


func reset_plate() -> void:
	if _plate_tween != null:
		_plate_tween.kill()
		_plate_tween = null
	_deck.position = Vector3.ZERO
	_deck.rotation = Vector3.ZERO
	_deck.show()
	_plate_collision.set_deferred("disabled", false)


func _sync_visibility() -> void:
	_form.visible = not _connected
	_session.visible = _connected
	_reticle.visible = _connected
	_hud.visible = _play_hud_visible


func _read_port() -> int:
	var value := _port.text.strip_edges()
	if value.is_valid_int():
		var number := value.to_int()
		if number >= 1 and number <= 65535:
			return number
	_form_status.text = "请输入 1–65535 之间的 UDP 端口。"
	_port.grab_focus()
	_port.select_all()
	return 0


func _on_host_pressed() -> void:
	var port := _read_port()
	if port != 0:
		host_pressed.emit(port)


func _on_join_pressed() -> void:
	var port := _read_port()
	if port == 0:
		return
	var address := _address.text.strip_edges()
	if address.is_empty():
		_form_status.text = "请输入房主的 IP 地址。"
		_address.grab_focus()
		return
	join_pressed.emit(address, port)


func _on_join_submitted(_text: String) -> void:
	_on_join_pressed()


func _on_leave_pressed() -> void:
	leave_pressed.emit()
