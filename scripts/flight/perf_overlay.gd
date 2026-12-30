extends CanvasLayer
## Overlay performa, toggle F3. Saat tersembunyi _process dimatikan.

const Biome := preload("res://scripts/world/biome_layout.gd")
const UPDATE_SEC := 0.25
const MANAGER_KEYS: Array[String] = ["traffic", "npc", "wildlife", "impact"]

var _label: Label
var _elapsed_us := 0
var _last_us := 0
var _frames := 0
var _has_road_info := false


func _ready() -> void:
    layer = 128
    process_mode = Node.PROCESS_MODE_ALWAYS

    var panel := PanelContainer.new()
    panel.position = Vector2(330.0, 8.0)
    panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var style := StyleBoxFlat.new()
    style.bg_color = Color(0.0, 0.0, 0.0, 0.7)
    style.set_content_margin_all(8.0)
    panel.add_theme_stylebox_override("panel", style)
    add_child(panel)

    _label = Label.new()
    _label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _label.add_theme_font_size_override("font_size", 11)
    panel.add_child(_label)

    # Daftar method script dipakai karena fungsi yang dicek bersifat static.
    var layout_script: GDScript = Biome
    for info: Dictionary in layout_script.get_script_method_list():
        if info["name"] == "get_road_info":
            _has_road_info = true
            break

    visible = false
    set_process(false)


func _input(event: InputEvent) -> void:
    var key := event as InputEventKey
    if key != null and key.pressed and not key.echo and key.keycode == KEY_F3:
        set_overlay_visible(not visible)
        get_viewport().set_input_as_handled()


func set_overlay_visible(on: bool) -> void:
    visible = on
    _elapsed_us = 0
    _frames = 0
    _last_us = Time.get_ticks_usec()
    set_process(on)
    if on:
        _label.text = "Mengukur..."


func _process(_delta: float) -> void:
    var now := Time.get_ticks_usec()
    _elapsed_us += now - _last_us
    _last_us = now
    _frames += 1
    if _elapsed_us < int(UPDATE_SEC * 1000000.0):
        return
    var frame_ms := float(_elapsed_us) / 1000.0 / float(_frames)
    _elapsed_us = 0
    _frames = 0

    var lines := PackedStringArray()
    lines.append("FPS: %d   frame: %.2f ms" % [Engine.get_frames_per_second(), frame_ms])
    lines.append("Draw calls: %d" % int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
    lines.append("Primitives: %d" % int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
    lines.append("Objects: %d" % int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)))
    lines.append("Physics: %.2f ms" % (Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0))
    lines.append("Process: %.2f ms" % (Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0))
    var api := "OpenGL (Compatibility)" if RenderingServer.get_rendering_device() == null else "RenderingDevice (Vulkan/Mobile)"
    lines.append("Renderer: %s %s" % [api, RenderingServer.get_video_adapter_api_version()])
    lines.append("GPU: %s" % RenderingServer.get_video_adapter_name())
    var ram := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
    lines.append("Static RAM: %s" % ("n/a (release)" if ram <= 0.0 else "%.0f MB" % ram))
    lines.append("Video RAM: %.0f MB" % (Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0))
    var preset: int = clampi(int(Engine.get_meta("v6_quality", 1)), 0, 2)
    lines.append("Preset (F4): %s" % ["KENTANG", "SEIMBANG", "TINGGI"][preset])
    var hlod := get_tree().get_first_node_in_group("hlod_proxy_manager")
    if hlod != null and hlod.has_method("get_stats"):
        var st: Dictionary = hlod.call("get_stats")
        lines.append("HLOD detail/proxy/culled: %d / %d / %d" % [st["detail_chunks"], st["proxy_chunks"], st["culled_chunks"]])
    _append_entities(lines)
    _append_zone(lines)
    _append_net(lines)
    _append_perf_ms(lines)
    _label.text = "\n".join(lines)


# Manager boleh menyediakan get_perf_counts() -> {"active": int, "throttled": int}.
# Tanpa itu yang ditampilkan hanya jumlah node anak langsung.
func _append_entities(lines: PackedStringArray) -> void:
    var world := get_tree().get_first_node_in_group("world_manager")
    if world == null or not world.has_method("get_manager"):
        lines.append("Entitas: tidak tersedia")
        return
    var parts := PackedStringArray()
    for key: String in MANAGER_KEYS:
        var found: Variant = world.call("get_manager", key)
        if not is_instance_valid(found):
            continue
        var manager: Node = found
        if manager.has_method("get_perf_counts"):
            var raw: Variant = manager.call("get_perf_counts")
            if raw is Dictionary:
                var counts: Dictionary = raw
                parts.append("%s %s aktif/%s throttled" % [key, _metric(counts, ["active"]), _metric(counts, ["throttled"])])
                continue
        parts.append("%s %d node" % [key, manager.get_child_count()])
    lines.append("Entitas: %s" % ("-" if parts.is_empty() else ", ".join(parts)))


func _append_zone(lines: PackedStringArray) -> void:
    var camera := get_viewport().get_camera_3d()
    if camera == null:
        return
    var p := camera.global_position
    lines.append("Zona: %s (%d, %d) kota %d%% jalan %d%%" % [
        Biome.get_zone_name(p.x, p.z), int(p.x), int(p.z),
        int(Biome.get_city_density(p.x, p.z) * 100.0), int(Biome.get_road_factor(p.x, p.z) * 100.0)])
    if not _has_road_info:
        return
    var layout_script: GDScript = Biome
    var raw: Variant = layout_script.call("get_road_info", p.x, p.z)
    if not (raw is Dictionary):
        return
    var info: Dictionary = raw
    if float(info.get("factor", 0.0)) <= 0.0:
        return
    var kind := "jalan"
    if bool(info.get("is_highway", false)):
        kind = "jalan raya"
    elif bool(info.get("is_dirt", false)):
        kind = "jalan tanah"
    lines.append("Ruas: %s, lebar %.0f m" % [kind, float(info.get("width", 0.0))])


func _append_net(lines: PackedStringArray) -> void:
    var server: Variant = PCNetServer.primary
    if not is_instance_valid(server):
        server = get_tree().get_first_node_in_group("pc_net_server")
    if not is_instance_valid(server):
        server = get_tree().root.find_child("PCNetServer*", true, false)
    if not is_instance_valid(server) or not server.has_method("get_status"):
        lines.append("Net: server tidak ditemukan")
        return
    var st: Dictionary = server.call("get_status")
    if bool(st.get("connected", false)):
        lines.append("Net: TERHUBUNG %s %s" % [st.get("dev_name", ""), st.get("dev_ip", "")])
        lines.append("Ping: %d ms  Rx: %.0f Hz" % [int(st.get("ping_ms", -1)), float(st.get("rx_hz", 0.0))])
    else:
        lines.append("Net: menunggu HP, IP PC %s" % ", ".join(PackedStringArray(st.get("local_ips", []))))


func _append_perf_ms(lines: PackedStringArray) -> void:
    var raw: Variant = Engine.get_meta("perf_ms", {})
    if not (raw is Dictionary) or raw.is_empty():
        lines.append("PHY ms: belum ada data")
        return
    var worst := "-"
    var worst_ms := -1.0
    var row := PackedStringArray()
    for k: String in ["drone", "traffic", "npc", "wild", "boat", "tank", "tram", "mono", "impact", "world", "hlod", "flight"]:
        var text := k + "=-"
        if raw.has(k):
            var ms := float(raw[k])
            text = "%s=%.1f" % [k, ms]
            if ms > worst_ms:
                worst = k
                worst_ms = ms
        row.append(text)
        if row.size() == 6:
            lines.append("PHY ms: " + " ".join(row))
            row.clear()
    lines.append(">> TERBERAT: %s %.1f ms" % [worst, worst_ms])


func _metric(m: Dictionary, keys: Array) -> String:
    for k in keys:
        if m.has(k):
            var v: Variant = m[k]
            if v is float:
                return "%.1f" % v
            return str(v)
    return "-"
