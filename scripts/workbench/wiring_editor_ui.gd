class_name WiringEditorUI
extends Control

signal wiring_changed(new_wiring: Dictionary)

const VALIDATOR = preload("res://scripts/workbench/assembly_validator.gd")
const SIM_PATH = "res://scripts/fc/arduino_board_sim.gd"
const AUTO = {
    "m1_pin": "D3", "m2_pin": "D5", "m3_pin": "D6", "m4_pin": "D9", "m5_pin": "D10", "m6_pin": "D11",
    "imu_bus": "I2C", "rx_pin": "D2", "payload_pin": "D7", "vbat_adc": "A0"
}

class Diagram extends Control:
    var cfg: Dictionary = {}
    var validator

    func _process(_delta: float) -> void:
        if is_visible_in_tree():
            queue_redraw()

    func _box(center: Vector2, text: String, color: Color) -> void:
        var r = Rect2(center - Vector2(38, 14), Vector2(76, 28))
        draw_rect(r, Color(0.1, 0.12, 0.16))
        draw_rect(r, color, false, 2.0)
        draw_string(ThemeDB.fallback_font, r.position + Vector2(2, 19), text, HORIZONTAL_ALIGNMENT_CENTER, 72, 12)

    func _draw() -> void:
        var mid = size * 0.5
        var wiring: Dictionary = cfg.get("wiring", {})
        var bad: Array = []
        for keys in validator.pin_conflicts(cfg).values():
            bad.append_array(keys)
        var blink = int(Time.get_ticks_msec() / 300) % 2 == 0
        var nodes: Array = []
        var count: int = validator.motor_count(cfg)
        for i in count:
            nodes.append(["m%d_pin" % (i + 1), "ESC+M%d" % (i + 1), Color.ORANGE])
        nodes.append(["rx_pin", "RX", Color.CYAN])
        nodes.append(["imu_bus", "IMU", Color.VIOLET])
        nodes.append(["payload_pin", "Payload", Color.GREEN])
        nodes.append(["vbat_adc", "Baterai", Color.YELLOW])
        for i in nodes.size():
            var a = TAU * i / nodes.size() - PI / 2.0
            var pos = mid + Vector2(cos(a) * (mid.x - 45.0), sin(a) * (mid.y - 20.0))
            var key: String = nodes[i][0]
            var color: Color = nodes[i][2]
            var pin = str(wiring.get(key, ""))
            if key in bad:
                color = Color.RED if blink else Color(0.35, 0.0, 0.0)
            elif pin == "":
                color = Color(0.4, 0.4, 0.4)
            draw_line(mid, pos, color, 3.0)
            draw_string(ThemeDB.fallback_font, mid.lerp(pos, 0.62), pin, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)
            _box(pos, nodes[i][1], color)
        _box(mid, "FC/Arduino", Color.WHITE)

var _cfg: Dictionary = {}
var _auto: CheckButton
var _grid: GridContainer
var _diagram: Diagram
var _sketch: TextEdit
var _options: Dictionary = {}

func _ready() -> void:
    var panel = PanelContainer.new()
    add_child(panel)
    panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var scroll = ScrollContainer.new()
    panel.add_child(scroll)
    var box = VBoxContainer.new()
    box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.add_child(box)
    var close = Button.new()
    close.text = "Tutup Wiring"
    close.pressed.connect(hide)
    box.add_child(close)
    _auto = CheckButton.new()
    _auto.text = "Auto-Wire (mati = Manual Pin Mapping)"
    _auto.toggled.connect(_on_auto_toggled)
    box.add_child(_auto)
    _grid = GridContainer.new()
    _grid.columns = 4
    box.add_child(_grid)
    _diagram = Diagram.new()
    _diagram.validator = VALIDATOR
    _diagram.custom_minimum_size = Vector2(420, 320)
    box.add_child(_diagram)
    var code_btn = Button.new()
    code_btn.text = "Lihat Kode Arduino (Sketch Preview)"
    code_btn.pressed.connect(_show_sketch)
    box.add_child(code_btn)
    _sketch = TextEdit.new()
    _sketch.editable = false
    _sketch.custom_minimum_size = Vector2(420, 220)
    _sketch.visible = false
    box.add_child(_sketch)
    _rebuild()

func set_config(cfg: Dictionary) -> void:
    _cfg = cfg.duplicate(true)
    if not _cfg.has("wiring"):
        _cfg["wiring"] = AUTO.duplicate()
    if is_node_ready():
        _rebuild()

func _rebuild() -> void:
    for c in _grid.get_children():
        _grid.remove_child(c)
        c.queue_free()
    _options.clear()
    var wiring: Dictionary = _cfg.get("wiring", {})
    _auto.set_pressed_no_signal(bool(wiring.get("auto", false)))
    for key in VALIDATOR.pin_keys(_cfg):
        var label = Label.new()
        label.text = key
        _grid.add_child(label)
        var opt = OptionButton.new()
        var choices: Array = [""]
        if key == "imu_bus":
            choices.append_array(["I2C", "SPI"])
        elif key == "vbat_adc":
            for i in 6:
                choices.append("A%d" % i)
        else:
            for i in range(0, 14):
                choices.append("D%d" % i)
        var current = str(wiring.get(key, ""))
        if not current in choices:
            choices.append(current)
        for choice in choices:
            opt.add_item("-" if choice == "" else choice)
        opt.selected = choices.find(current)
        opt.disabled = _auto.button_pressed
        opt.item_selected.connect(_on_pin_selected.bind(key, opt))
        _grid.add_child(opt)
        _options[key] = opt
    _diagram.cfg = _cfg
    _sketch.visible = false

func _on_auto_toggled(on: bool) -> void:
    var wiring: Dictionary = _cfg.get("wiring", {}).duplicate()
    if on:
        wiring.merge(AUTO, true)
    wiring["auto"] = on
    _commit(wiring)

func _on_pin_selected(index: int, key: String, opt: OptionButton) -> void:
    var wiring: Dictionary = _cfg.get("wiring", {}).duplicate()
    var text = opt.get_item_text(index)
    wiring[key] = "" if text == "-" else text
    _commit(wiring)

func _commit(wiring: Dictionary) -> void:
    _cfg["wiring"] = wiring
    _rebuild.call_deferred()
    wiring_changed.emit(wiring.duplicate())

func _show_sketch() -> void:
    var code = ""
    if ResourceLoader.exists(SIM_PATH):
        var script = load(SIM_PATH)
        if script != null and script.can_instantiate():
            var sim = script.new()
            for m in script.get_script_method_list():
                if m["name"] in ["generate_sketch", "get_sketch_preview", "generate_sketch_preview"] and m["args"].size() == 1:
                    code = str(sim.call(m["name"], _cfg))
                    break
            if sim is Node:
                sim.free()
    if code == "":
        code = _fallback_sketch()
    _sketch.text = code
    _sketch.visible = true

func _fallback_sketch() -> String:
    var w: Dictionary = _cfg.get("wiring", {})
    var lines: Array = ["// Pseudo-sketch (preview)", "#include <Servo.h>"]
    for key in VALIDATOR.pin_keys(_cfg):
        lines.append("#define %s %s" % [key.to_upper(), str(w.get(key, "")).trim_prefix("D")])
    var count: int = VALIDATOR.motor_count(_cfg)
    lines.append("Servo esc[%d];" % count)
    lines.append("void setup() {")
    for i in count:
        lines.append("  esc[%d].attach(M%d_PIN, 1000, 2000);" % [i, i + 1])
    lines.append_array(["}", "void loop() {", "  readReceiver();", "  readImu();", "  mixAndWriteMotors();", "}"])
    return "\n".join(PackedStringArray(lines))
