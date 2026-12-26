class_name GyroHelper
extends Node

var enabled := false
var _neutral := Vector2.ZERO
var _smooth := Vector2.ZERO


func set_enabled(on: bool) -> void:
	enabled = on
	_smooth = Vector2.ZERO
	if on:
		calibrate_neutral()


func _angles() -> Vector2:
	var g := Input.get_gravity()
	if g.length() < 0.1:
		g = Input.get_accelerometer()
	if g.length() < 0.1:
		return Vector2.ZERO # desktop / tanpa sensor
	var roll := atan2(g.x, Vector2(g.y, g.z).length())
	var pitch := atan2(g.z, -g.y)
	return Vector2(roll, pitch)


func calibrate_neutral() -> void:
	_neutral = _angles()
	_smooth = Vector2.ZERO


# x = roll (kanan +), y = pitch (maju +)
func get_tilt_pitch_roll(sensitivity: float = 1.6) -> Vector2:
	if not enabled:
		return Vector2.ZERO
	var a := _angles()
	var raw := Vector2(wrapf(a.x - _neutral.x, -PI, PI), -wrapf(a.y - _neutral.y, -PI, PI)) * sensitivity
	_smooth = _smooth.lerp(raw, 0.2)
	var out := _smooth.clamp(-Vector2.ONE, Vector2.ONE)
	if absf(out.x) < 0.06:
		out.x = 0.0
	if absf(out.y) < 0.06:
		out.y = 0.0
	return out
