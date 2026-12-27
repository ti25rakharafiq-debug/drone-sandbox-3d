class_name WiringEditorUI
extends Control
## Editor pin mapping. Saat embedded (di tab workbench) tidak ada tombol Tutup.

signal wiring_changed(new_wiring: Dictionary)
signal close_requested()

const VALIDATOR = preload("res://scripts/workbench/assembly_validator.gd")
const SIM_PATH = "res://scripts/fc/arduino_board_sim.gd"
const AUTO = {
    "m1_pin": "D3", "m2_pin": "D5", "m3_pin": "D6", "m4_pin": "D9", "m5_pin": "D10", "m6_pin": "D11",
    "m7_pin": "D4", "m8_pin": "D8",
    "imu_bus": "I2C", "rx_pin": "D2", "payload_pin": "D7", "vbat_adc": "A0"
}

class Diagram extends Control:
    var cfg: Dictionary = {}
    var bad: Array = []
    var blink := false

    func _box(center: Vector2, text: String, color: Color) -> void:
        var r := Rect2(center - Vector2(34, 13), Vector2(68, 26))
        draw_rect(r, Color(0.1, 0.12, 0.16))
        draw_rect(r, color, false, 2.0)
        draw_string(ThemeDB.fallback_font, r.position + Vector2(2, 18), text, HORIZONTAL_ALIGNMENT_CENTER, 64, 11)

    func _draw() -> void:
        var mid := size * 0.5
        var wiring: Dictionary = cfg.get("wiring", {})
        var nodes: Array = []
        for i in int(cfg.get("motor_count", 4)):
            nodes.append(["m%d_pin" % (i + 1), "ESC+M%d" % (i + 1), Color.ORANGE])
        nodes.append_array([["rx_pin", "RX", Color.CYAN], ["imu_bus", "IMU", Color.VIOLET],
            ["payload_pin", "Payload", Color.GREEN], ["vbat_adc", "Baterai", Color.YELLOW]])
        for i in nodes.size():
            var a := TAU * i / nodes.size() - PI / 2.0
            var pos := mid + Vector2(cos(a) * (mid.x - 38.0), sin(a) * (mid.y - 18.0))
            var key: String = nodes[i][0]
            var color: Color = nodes[i][2]
            var pin := str(wiring.get(key, ""))
            if key in bad:
                color = Color.RED if blink else Color(0.35, 0.0, 0.0)
            elif pin == "":
                color = Color(0.4, 0.4, 0.4)
            draw_line(mid, pos, color, 2.0)
            draw_string(ThemeDB.fallback_font, mid.lerp(pos, 0.6), pin, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, color)
            _box(pos, nodes[i][1], color)
        _box(mid, "FC", Color.WHITE)

var embedded: bool = true
var _cfg: Dictionary = {}
var _auto: CheckButton
var _grid: GridContainer
var _diagram: Diagram
var _sketch: TextEdit

## Terima format lama (Array, atau key "auto") dan ubah ke Dictionary v2.
static func normalize(source: Variant) -> Dictionary:
    var w: Dictionary = {}
    if source is Dictionary:
        w = source.duplicate(true)
    elif source is Array:
        for i in source.size():
            var item: Variant = source[i]
            if item is Dictionary:
                var key := str(item.get("key", "m%d_pin" % int(item.get("idx", i + 1))))
                w[key] = str(item.get("pin", ""))
            else:
                w["m%d_pin" % (i + 1)] = str(item)
    if w.has("auto"):
        if not w.has("auto_wired"):
            w["auto_wired"] = bool(w["auto"])
        w.erase("auto")
    if not w.has("auto_wired"):
        w["auto_wired"] = w.is_empty()
    if w["auto_wired"]:
        w.merge(AUTO, true)
    return w

func _ready() -> void:
    var scroll := ScrollContainer.new()
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    add_child(scroll)
    scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var box := VBoxContainer.new()
    box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.add_child(box)
    if not embedded:
        var close := Button.new()
        close.text = "Tutup Wiring"
        close.pressed.connect(func():
            hide()
            close_requested.emit())
        box.add_child(close)
    _auto = CheckButton.new()
    _auto.text = "Auto-Wire (mati = pin manual)"
    _auto.toggled.connect(_on_auto_toggled)
    box.add_child(_auto)
    _grid = GridContainer.new()
    _grid.columns = 2
    box.add_child(_grid)
    _diagram = Diagram.new()
    _diagram.custom_minimum_size = Vector2(0, 300)
    _diagram.clip_contents = true
    box.add_child(_diagram)
    var code_btn := Button.new()
    code_btn.text = "Lihat Sketch Arduino"
    code_btn.pressed.connect(_show_sketch)
    box.add_child(code_btn)
    _sketch = TextEdit.new()
    _sketch.editable = false
    _sketch.custom_minimum_size = Vector2(0, 240)
    _sketch.visible = false
    box.add_child(_sketch)
    var timer := Timer.new()
    timer.wait_time = 0.3
    timer.autostart = true
    timer.timeout.connect(func():
        if is_visible_in_tree() and not _diagram.bad.is_empty():
            _diagram.blink = not _diagram.blink
            _diagram.queue_redraw())
    add_child(timer)
    _rebuild()

func set_config(cfg: Dictionary) -> void:
    _cfg = cfg.duplicate(true)
    _cfg["wiring"] = normalize(_cfg.get("wiring", {}))
    if is_node_ready():
        _rebuild()

func _rebuild() -> void:
    for c in _grid.get_children():
        _grid.remove_child(c)
        c.queue_free()
    if _cfg.is_empty():
        return
    var wiring: Dictionary = _cfg.get("wiring", {})
    _auto.set_pressed_no_signal(bool(wiring.get("auto_wired", false)))
    for key in VALIDATOR.pin_keys(_cfg):
        var label := Label.new()
        label.text = str(key)
        _grid.add_child(label)
        var opt := OptionButton.new()
        opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        var choices: Array = [""]
        if key == "imu_bus":
            choices.append_array(["I2C", "SPI"])
        elif key == "vbat_adc":
            for i in 6:
                choices.append("A%d" % i)
        else:
            for i in 14:
                choices.append("D%d" % i)
        var current := str(wiring.get(key, ""))
        if not current in choices:
            choices.append(current)
        for choice in choices:
            opt.add_item("-" if choice == "" else str(choice))
        opt.selected = choices.find(current)
        opt.disabled = _auto.button_pressed
        opt.item_selected.connect(_on_pin_selected.bind(str(key), opt))
        _grid.add_child(opt)
    var bad: Array = []
    for keys in VALIDATOR.pin_conflicts(_cfg).values():
        bad.append_array(keys)
    _diagram.cfg = _cfg
    _diagram.bad = bad
    _diagram.queue_redraw()
    _sketch.visible = false

func _on_auto_toggled(on: bool) -> void:
    var wiring: Dictionary = _cfg.get("wiring", {}).duplicate()
    wiring["auto_wired"] = on
    if on:
        wiring.merge(AUTO, true)
    _commit(wiring)

func _on_pin_selected(index: int, key: String, opt: OptionButton) -> void:
    var wiring: Dictionary = _cfg.get("wiring", {}).duplicate()
    var text := opt.get_item_text(index)
    wiring[key] = "" if text == "-" else text
    _commit(wiring)

func _commit(wiring: Dictionary) -> void:
    _cfg["wiring"] = wiring
    _rebuild.call_deferred()
    wiring_changed.emit(wiring.duplicate())

func _show_sketch() -> void:
    var code := ""
    if ResourceLoader.exists(SIM_PATH):
        var script: Script = load(SIM_PATH)
        if script != null and script.can_instantiate():
            for m in script.get_script_method_list():
                if m.name != "generate_arduino_sketch_preview":
                    continue
                var sim: Object = script.new()
                var required: int = m.args.size() - m.default_args.size()
                if m.args.size() >= 1 and required <= 1:
                    code = str(sim.call(m.name, _cfg.duplicate(true)))
                elif required == 0:
                    for setup in ["configure", "setup", "load_config", "apply_config"]:
                        if sim.has_method(setup):
                            sim.call(setup, _cfg.duplicate(true))
                            break
                    code = str(sim.call(m.name))
                if sim is Node:
                    sim.free()
                break
    if code == "":
        code = _fallback_sketch()
    _sketch.text = code
    _sketch.visible = true

func _fallback_sketch() -> String:
    var w: Dictionary = _cfg.get("wiring", {})
    var count := int(_cfg.get("motor_count", 4))
    var lines := PackedStringArray(["// Pseudo-sketch (preview cadangan)", "#include <Servo.h>"])
    for key in VALIDATOR.pin_keys(_cfg):
        var pin := str(w.get(key, "")).trim_prefix("D")
        lines.append("#define %s %s" % [str(key).to_upper(), pin if pin != "" else "-1"])
    lines.append("Servo esc[%d];" % count)
    lines.append("void setup() {")
    for i in count:
        lines.append("  esc[%d].attach(M%d_PIN, 1000, 2000);" % [i, i + 1])
    lines.append_array(PackedStringArray(["}", "void loop() {", "  readReceiver();", "  readImu();", "  mixAndWriteMotors();", "}"]))
    return "\n".join(lines)
