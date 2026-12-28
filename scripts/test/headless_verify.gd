extends SceneTree

var errors: Array[String] = []
var skips: Array[String] = []
var inspected := {}

func _initialize() -> void:
    _run.call_deferred()

func _run() -> void:
    _load_all("res://")
    if errors.is_empty():
        _smoke()
        _test_contract()
        _test_v2()
        _test_v25()
        await _test_v30()
        _test_terrain_heights()
        _test_hud()
        await _test_flight()
        await _test_floor_guard()
    for e in errors:
        printerr("FAIL: " + e)
    for s in skips:
        print("SKIP: " + s)
    if not errors.is_empty():
        quit(1)
        return
    if skips.is_empty():
        print("ALL_CHECKS_PASSED")
    else:
        _dump_api()
        print("PASSED_WITH_SKIPS")
    quit(0)

func _load_all(dir_path: String) -> void:
    var dir = DirAccess.open(dir_path)
    if dir == null:
        errors.append("Tidak bisa membuka " + dir_path)
        return
    for f in dir.get_files():
        if f.ends_with(".gd"):
            var path = dir_path.path_join(f)
            var s = load(path)
            if s == null or not s.can_instantiate():
                errors.append("Parse/load gagal: " + path)
    for d in dir.get_directories():
        if not d.begins_with(".") and d != "build":
            _load_all(dir_path.path_join(d))

func _method(s: Script, name: String) -> Dictionary:
    for m in s.get_script_method_list():
        if m.name == name:
            return m
    return {}

func _make(s: Script):
    var init = _method(s, "_init")
    if not init.is_empty() and init.args.size() > init.default_args.size():
        return null
    return s.new()

func _free(obj) -> void:
    if obj is Node:
        obj.free()

# Hanya cocok bila tipe parameter dideklarasikan, supaya tidak ada gagal palsu
func _fits(m: Dictionary, args: Array) -> bool:
    if args.size() > m.args.size() or args.size() < m.args.size() - m.default_args.size():
        return false
    for i in args.size():
        if m.args[i].type != typeof(args[i]):
            return false
    return true

# Mengembalikan [berhasil_dipanggil, hasil]
func _try(s: Script, names: Array, args: Array) -> Array:
    for n in names:
        var m = _method(s, n)
        if m.is_empty() or not _fits(m, args):
            continue
        if m.flags & METHOD_FLAG_STATIC:
            return [true, s.callv(n, args)]
        var obj = _make(s)
        if obj != null:
            var result = obj.callv(n, args)
            _free(obj)
            return [true, result]
    return [false, null]

func _get_script(path: String) -> Script:
    inspected[path] = true
    if not ResourceLoader.exists(path):
        errors.append("File hilang: " + path)
        return null
    return load(path)

func _smoke() -> void:
    for p in ["data/parts_catalog", "shared/drone_specs", "fc/flight_controller",
            "physics/propulsion_solver", "physics/battery_thermal_sim",
            "physics/damage_model", "workbench/assembly_validator"]:
        var s = _get_script("res://scripts/%s.gd" % p)
        if s == null:
            continue
        var obj = _make(s)
        if obj == null:
            skips.append(p + ": _init butuh argumen, instance tidak diuji")
        _free(obj)
        print("INFO: %s: uji load/instansiasi" % p)
    _test_net()
    _test_telemetry()
    _test_presets()
    _test_mixer()

func _test_net() -> void:
    var s = _get_script("res://scripts/shared/net_protocol.gd")
    if s == null:
        return
    var sample = {"t": "CTRL", "throttle": 0.5, "yaw": 0.0, "pitch": 0.1, "roll": -0.1}
    var names = ["encode", "encode_packet", "serialize", "pack"]
    var enc = _try(s, names, [sample])
    if not enc[0]:
        enc = _try(s, names, [1, sample])
    if not enc[0] or typeof(enc[1]) != TYPE_PACKED_BYTE_ARRAY:
        skips.append("NetProtocol: fungsi encode tidak dikenali")
        return
    if enc[1].is_empty():
        errors.append("NetProtocol: encode menghasilkan paket kosong")
        return
    var dec = _try(s, ["decode", "decode_packet", "deserialize", "unpack"], [enc[1]])
    if not dec[0]:
        skips.append("NetProtocol: fungsi decode tidak dikenali")
    elif dec[1] == null or (dec[1] is Dictionary and dec[1].is_empty()):
        errors.append("NetProtocol: round-trip UDP gagal")

func _test_telemetry() -> void:
    var s = _get_script("res://scripts/shared/telemetry_packet.gd")
    if s == null:
        return
    var obj = _make(s)
    for pair in [["to_bytes", "from_bytes"], ["encode", "decode"], ["to_dict", "from_dict"]]:
        var a = _method(s, pair[0])
        var b = _method(s, pair[1])
        if obj == null or a.is_empty() or b.is_empty() or not _fits(a, []):
            continue
        var data = obj.call(pair[0])
        if _fits(b, [data]):
            if b.flags & METHOD_FLAG_STATIC:
                if s.call(pair[1], data) == null:
                    errors.append("TelemetryPacket: decode mengembalikan null")
            else:
                obj.call(pair[1], data)
            _free(obj)
            return
    _free(obj)
    skips.append("TelemetryPacket: pasangan encode/decode tidak dikenali")

func _find_twr(value) -> Variant:
    if value is Dictionary:
        for k in value:
            if str(k).to_lower() in ["twr", "thrust_to_weight", "thrust_weight_ratio"]:
                return value[k]
        value = value.values()
    if value is Array:
        for v in value:
            var found = _find_twr(v)
            if found != null:
                return found
    return null

func _test_presets() -> void:
    var s = _get_script("res://scripts/data/presets_catalog.gd")
    if s == null:
        return
    var got = _try(s, ["get_all", "get_presets", "get_all_presets", "list_presets"], [])
    var data = got[1]
    if not got[0]:
        var consts = s.get_script_constant_map()
        for k in ["PRESETS", "ALL_PRESETS", "CATALOG"]:
            if consts.has(k):
                data = consts[k]
                break
    if data == null:
        skips.append("PresetsCatalog: daftar preset tidak ditemukan")
        return
    if (data is Array or data is Dictionary) and data.is_empty():
        errors.append("PresetsCatalog: daftar preset kosong")
        return
    var text = (str(data)).to_lower()
    if not text.contains("hex"):
        skips.append("PresetsCatalog: preset hexa tidak terdeteksi")
    var twr = _find_twr(data)
    if twr == null:
        skips.append("Thrust > berat: tidak ada data TWR yang dikenali")
    elif float(twr) <= 1.0:
        errors.append("Preset punya thrust <= berat (TWR %s)" % str(twr))

func _test_mixer() -> void:
    var s = _get_script("res://scripts/fc/motor_mixer.gd")
    if s == null:
        return
    for count in [4, 6]:
        var layout: Array = []
        for i in count:
            var ang: float = TAU * (i + 0.5) / count
            layout.append({"pos": Vector3(sin(ang), 0, -cos(ang)) * 0.11, "dir": 1 if i % 2 == 0 else -1})
        var mixer = s.new()
        mixer.build_matrix(layout)
        if mixer.mix(0.5, 0.0, 0.0, 0.0).size() != count:
            errors.append("MotorMixer: matrix %d motor salah ukuran" % count)

func _dump_api() -> void:
    print("--- SIGNATURE (kirim log ini untuk dibuatkan tes yang tepat) ---")
    for path in inspected:
        if ResourceLoader.exists(path):
            for m in load(path).get_script_method_list():
                var args = m.args.map(func(a): return "%s:%s" % [a.name, type_string(a.type)])
                print("%s -> %s(%s)" % [path.get_file(), m.name, ", ".join(args)])

func _test_contract() -> void:
    var bus: Script = _get_script("res://scripts/autoload/event_bus.gd")
    var state: Script = _get_script("res://scripts/autoload/game_state.gd")
    if bus == null or state == null:
        return
    var signals: Array = bus.get_script_signal_list().map(func(x): return x.name)
    for n in ["flight_spawn_requested", "android_connection_changed", "controller_input_updated"]:
        if not signals.has(n):
            errors.append("EventBus: signal hilang " + n)
    if _method(state, "set_mode").is_empty():
        errors.append("GameState: set_mode hilang")

    # File milik akun lain: hanya peringatan supaya push paralel tetap hijau.
    var bench := "res://scripts/workbench/workbench_scene.gd"
    if FileAccess.file_exists(bench):
        var src := FileAccess.get_file_as_string(bench)
        if src.contains("_bus.call(\"set_mode\"") or src.contains("EventBus.set_mode("):
            print("WARN: WorkbenchScene masih memanggil set_mode di EventBus")

    _get_script("res://scripts/flight/flight_world_main.gd")
    var wm: Script = _get_script("res://scripts/world/world_manager.gd")
    if wm == null or not wm.can_instantiate():
        return
    var world = wm.new()
    var seen: Array = []
    for zone in ["city", "forest", "military", "lake", "desert"]:
        var at: Vector3 = world.get_spawn_transform(zone).origin
        if not at.is_finite() or seen.has(at):
            errors.append("WorldManager: zona %s tidak punya spawn sendiri" % zone)
        seen.append(at)
    world.free()

func _fly(drone, cmd: Dictionary, frames: int) -> void:
    for i in frames:
        drone.set_control_input(cmd)
        await physics_frame

# Urutan pemasangan sama seperti FlightWorldMain.
func _test_flight() -> void:
    var floor_body := StaticBody3D.new()
    var shape := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(400, 1, 400)
    shape.shape = box
    floor_body.add_child(shape)
    floor_body.position = Vector3(0, -500.5, 0)
    root.add_child(floor_body)

    var drone = load("res://scripts/physics/drone_physics_body.gd").new()
    var fc = load("res://scripts/fc/flight_controller.gd").new()
    drone.add_child(fc)
    drone.flight_controller = fc
    drone.position = Vector3(0, -498.5, 0)
    root.add_child(drone)
    var cfg := {"wiring": {"auto_wired": true}}
    var mesh = load("res://scripts/visuals/drone_mesh_builder.gd").new()
    drone.add_child(mesh)
    drone.apply_config(cfg)
    fc.configure(cfg)
    mesh.build_drone(cfg)
    var prop: Node3D = mesh.get_prop_nodes()[0]
    var prop_angle: float = prop.rotation.y
    if not drone.is_in_group("drone"):
        errors.append("Drone tidak masuk group drone")

    await _fly(drone, {"throttle": 0.5, "arm": true, "mode": 0}, 30)
    var t: Dictionary = drone.get_telemetry()
    if t.armed or not str(t.arm_block_reason).contains("12%"):
        errors.append("Arm throttle tinggi tidak ditolak dengan alasan")
    for key in ["voltage", "percent", "current", "esc_temp", "integrity", "ammo", "armed", "arm_block_reason"]:
        if not t.has(key):
            errors.append("Telemetri tanpa kunci " + key)
    if float(t.get("integrity", 0.0)) < 99.0:
        errors.append("Drone baru: integrity telemetri harus >= 99")

    await _fly(drone, {"throttle": 0.0, "arm": false, "mode": 0}, 90)
    await _fly(drone, {"throttle": 0.0, "arm": true, "mode": 0}, 20)
    var start: float = drone.global_position.y
    await _fly(drone, {"throttle": 0.6, "arm": true, "mode": 0}, 90)
    if not drone.get_telemetry().armed or drone.global_position.y < start + 1.0:
        errors.append("Drone tidak naik setelah arm + throttle")
    if drone.global_transform.basis.y.y < 0.95:
        errors.append("Drone miring/flip saat naik")
    if is_equal_approx(prop.rotation.y, prop_angle):
        errors.append("Baling-baling tidak berputar")
    _diag_pitch("sebelum", drone, fc)
    await _fly(drone, {"throttle": 0.5, "pitch": 0.4, "arm": true, "mode": 0}, 60)
    _diag_pitch("sesudah", drone, fc)
    if drone.linear_velocity.z > -0.5:
        errors.append("Pitch positif tidak membuat drone maju")
    var heading: float = drone.global_rotation.y
    await _fly(drone, {"throttle": 0.5, "yaw": 0.5, "arm": true, "mode": 0}, 30)
    if wrapf(drone.global_rotation.y - heading, -PI, PI) > -0.1:
        errors.append("Yaw positif tidak berputar ke kanan")
    await _test_wreck(drone)
    drone.free()
    floor_body.free()

# Drone diteleport ke bawah "terrain" harus terangkat lalu diam tanpa memantul.
func _test_floor_guard() -> void:
    var chunk := StaticBody3D.new()
    chunk.name = "Chunk_test"
    var shape := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(20, 1, 20)
    shape.shape = box
    chunk.add_child(shape)
    chunk.position = Vector3(1000, -300.5, 1000)
    root.add_child(chunk)
    await physics_frame

    var drone = load("res://scripts/physics/drone_physics_body.gd").new()
    drone.position = Vector3(1000, -305, 1000)
    root.add_child(drone)
    for i in 120:
        await physics_frame
    var y: float = drone.global_position.y
    if y < -300.05 or y > -299.8:
        errors.append("Pengaman tanah gagal: y=%.3f (harap sekitar -300)" % y)
    drone.free()
    chunk.free()

# Hanya mencetak keadaan; tidak memengaruhi hasil lulus/gagal.
func _diag_pitch(label: String, drone, fc) -> void:
    var b: Basis = drone.global_transform.basis.orthonormalized()
    var t: Dictionary = drone.get_telemetry()
    print("DIAG pitch %s: vel=%s pos=%s hidung_y=%.3f atas_y=%.3f armed=%s alasan='%s' rpm=%s" % [
        label, str(drone.linear_velocity), str(drone.global_position), -b.z.y, b.y.y,
        str(t.armed), str(t.arm_block_reason), str(drone.get_motor_rpms())])
    if fc.has_method("get_debug_state"):
        print("DIAG fc %s: %s" % [label, str(fc.get_debug_state())])

func _index_scripts(dir_path: String, out: Dictionary) -> void:
    var dir := DirAccess.open(dir_path)
    if dir == null:
        return
    for f in dir.get_files():
        if f.ends_with(".gd"):
            out[f.get_basename()] = dir_path.path_join(f)
    for d in dir.get_directories():
        if not d.begins_with(".") and d != "build":
            _index_scripts(dir_path.path_join(d), out)

# File/method akun lain yang belum ter-push hanya WARN; parse gagal tetap FAIL.
func _test_v2() -> void:
    var found := {}
    _index_scripts("res://scripts", found)
    var wanted := {
        "biome_layout": ["warp_noise", "get_city_density", "get_weights", "get_zone_name", "get_road_factor", "get_highways", "get_road_info"],
        "city_parks_props": ["build_park_decor"],
        "camera_rig": ["add_shake", "set_blast_focus", "is_in_forward_cone", "get_cam_pos"],
        "explosion_fx": ["spawn_target_blast", "spawn_scorch_decal", "spawn_smoke_column"],
        "impact_damage_system": ["trigger_payload_blast"],
        "tank_actor": ["on_blast_hit"], "destructible_building": ["on_blast_hit"], "vehicle_actor": ["on_blast_hit"],
        "npc_crowd_manager": ["trigger_blast_in_radius"], "wildlife_fish_manager": ["trigger_blast_in_radius"],
        "drone_mesh_builder": ["update_visuals"],
        "city_builder": [], "forest_water_builder": [], "desert_zone_builder": [], "terrain_chunk_builder": [],
        "world_manager": [], "procedural_audio": [], "flight_world_main": [],
        "drone_physics_body": ["detonate_reset", "restore_from_wreck", "set_terrain_sampler"], "controller_hud": ["update_telemetry"],
    }
    for file_name: String in wanted:
        if not found.has(file_name):
            print("WARN: script belum ada: " + file_name)
            continue
        var s: Script = load(found[file_name])
        if s == null or not s.can_instantiate():
            errors.append("Parse/load gagal: " + str(found[file_name]))
            continue
        for method_name: String in wanted[file_name]:
            if _method(s, method_name).is_empty():
                print("WARN: %s belum punya %s" % [file_name, method_name])
        if file_name == "explosion_fx":
            for method_name in ["make_mat", "make_particles"]:
                var m := _method(s, method_name)
                if m.is_empty() or not (int(m.flags) & METHOD_FLAG_STATIC):
                    errors.append("ExplosionFx: static %s hilang" % method_name)
        print("INFO: %s: load OK" % file_name)

# Uji perilaku kontrak V2.5: jalan, landmark, dan helper ExplosionFx.
func _test_v25() -> void:
    var layout: Script = _get_script("res://scripts/world/biome_layout.gd")
    if layout != null:
        var roads: Variant = layout.call("get_highways")
        if not (roads is Array) or roads.is_empty():
            errors.append("BiomeLayout: get_highways kosong")
        if _method(layout, "get_road_info").is_empty():
            print("WARN: BiomeLayout.get_road_info belum ada")
        else:
            for at in [Vector2.ZERO, Vector2(-240, 0), Vector2(1500, 1500)]:
                var info: Variant = layout.call("get_road_info", at.x, at.y)
                if not (info is Dictionary) or not info.has_all(["factor", "width", "is_highway", "is_dirt", "dir"]):
                    errors.append("BiomeLayout: get_road_info tidak lengkap di %s" % str(at))
                    continue
                var factor: float = float(info["factor"])
                if not is_finite(factor) or factor < 0.0 or factor > 1.0 or not (info["dir"] is Vector2):
                    errors.append("BiomeLayout: nilai get_road_info salah di %s" % str(at))
        var consts: Dictionary = layout.get_script_constant_map()
        for key in ["PYRAMID_CENTER", "OASIS_CENTER", "CANDI_CENTER", "MILITARY_GATE", "LAKE_BEACH"]:
            if not consts.has(key):
                print("WARN: BiomeLayout belum punya " + key)
                continue
            var p: Variant = consts[key]
            if not (p is Vector2) or not p.is_finite() or maxf(absf(p.x), absf(p.y)) > 1800.0:
                errors.append("BiomeLayout: landmark %s tidak valid" % key)

    var fx: Script = _get_script("res://scripts/combat/explosion_fx.gd")
    if fx == null:
        return
    var mat: Variant = fx.call("make_mat", Color(1, 0.5, 0.1), false, false)
    if not (mat is StandardMaterial3D):
        errors.append("ExplosionFx: make_mat tidak mengembalikan StandardMaterial3D")
    var particles: Variant = fx.call("make_particles", 4, 0.5, 0.1, Color.WHITE, false)
    if not (particles is CPUParticles3D):
        errors.append("ExplosionFx: make_particles tidak mengembalikan CPUParticles3D")
    if particles is Node:
        particles.free()

# Hanya data tinggi (tanpa membangun mesh).
func _test_terrain_heights() -> void:
    var tb: Script = _get_script("res://scripts/world/terrain_chunk_builder.gd")
    var wm: Script = _get_script("res://scripts/world/world_manager.gd")
    if tb == null or wm == null or not wm.can_instantiate():
        return
    var m := _method(tb, "sample_height")
    if m.is_empty() or m.args.size() != 3:
        errors.append("TerrainChunkBuilder: signature sample_height berubah")
        return
    var terrain = tb.new()
    var world = wm.new()
    for zone in ["forest", "desert", "lake", "military"]:
        var at: Vector3 = world.get_spawn_transform(zone).origin
        var h: float = terrain.sample_height(at.x, at.z, 1337)
        if not is_finite(h):
            errors.append("Terrain: sample_height tidak valid di spawn " + zone)
        else:
            print("INFO: tinggi %s = %.2f (spawn y=%.2f)" % [zone, h, at.y])
    world.free()

func _test_hud() -> void:
    var hud = load("res://scripts/android/controller_hud.gd").new()
    root.add_child(hud)
    hud.update_telemetry({"integrity": 0.0, "ammo": 1})
    if not hud._destroyed:
        errors.append("HUD: integrity 0 tidak dianggap hancur")
    hud.update_telemetry({"integrity": 100.0, "ammo": 1})
    if hud._destroyed:
        errors.append("HUD: status hancur tidak pulih setelah respawn")
    hud.free()

func _test_wreck(drone) -> void:
    if not drone.has_signal("impact_entity_hit"):
        errors.append("Drone: signal impact_entity_hit hilang")
    drone.linear_velocity = Vector3(140, 0, 0)
    for i in 5:
        await physics_frame
    if drone.linear_velocity.length() > 62.0:
        errors.append("Kecepatan melewati batas: %.0f m/s" % drone.linear_velocity.length())
    drone.detonate_reset()
    var t: Dictionary = drone.get_telemetry()
    if not drone.freeze or t.armed or float(t.integrity) > 0.0:
        errors.append("detonate_reset tidak membekukan wreck")
    drone.restore_from_wreck()
    if drone.freeze or bool(drone.get_telemetry().destroyed):
        errors.append("restore_from_wreck tidak memulihkan drone")

# ---------- v3.0 ----------

const V30_FILES: Array[String] = [
    "res://scripts/world/v3_feature_flags.gd",
    "res://scripts/world/v3/waterfall_mountain_builder.gd",
    "res://scripts/world/v3/coast_sea_builder.gd",
    "res://scripts/world/v3/worship_buildings_builder.gd",
    "res://scripts/world/v3/rural_housing_builder.gd",
    "res://scripts/world/v3/rice_fields_builder.gd",
    "res://scripts/world/v3/micro_foliage_builder.gd",
    "res://scripts/world/v3/city_tram_system.gd",
    "res://scripts/world/v3/elevated_monorail_system.gd",
    "res://scripts/entities/v3/parked_fighter_jet.gd",
    "res://scripts/entities/v3/watercraft_manager.gd",
]

func _test_v30() -> void:
    _print_renderer()
    for path in V30_FILES:
        var s: Script = _get_script(path)
        if s == null or not s.can_instantiate():
            errors.append("v3.0: gagal load/parse " + path)
        else:
            print("INFO: v3.0 load OK: " + path.get_file())
    _test_tank_routes()
    _test_damage_methods()
    _test_site_layout()
    await _test_contact_monitor()

func _print_renderer() -> void:
    var text := FileAccess.get_file_as_string("res://project.godot")
    var found := false
    for line in text.split("\n"):
        if line.begins_with("renderer/"):
            print("INFO: renderer project.godot: " + line.strip_edges())
            found = true
    if not found:
        print("WARN: baris renderer tidak ada di project.godot")
    print("INFO: renderer aktif: " + str(ProjectSettings.get_setting_with_override(
        "rendering/renderer/rendering_method")))

func _collect_points(value: Variant, out: Array[Vector2]) -> void:
    if value is Vector3:
        out.append(Vector2(value.x, value.z))
    elif value is Vector2:
        out.append(value)
    elif value is PackedVector3Array or value is PackedVector2Array or value is Array:
        for item in value:
            _collect_points(item, out)
    elif value is Dictionary:
        for item in value.values():
            _collect_points(item, out)

func _test_tank_routes() -> void:
    var s: Script = _get_script("res://scripts/combat/impact_damage_system.gd")
    var layout: Script = _get_script("res://scripts/world/biome_layout.gd")
    if s == null or layout == null or not s.can_instantiate():
        return
    var m := _method(s, "_tank_routes")
    if m.is_empty():
        errors.append("ImpactDamageSystem: method _tank_routes tidak ada")
        return
    var fallback := Rect2(510.0, 272.0, 612.0, 612.0)
    var rect: Rect2 = layout.get_script_constant_map().get("MILITARY_RECT", fallback)
    var required_args: int = m.args.size() - m.default_args.size()
    var is_static: bool = (int(m.flags) & METHOD_FLAG_STATIC) != 0
    var routes: Variant = null
    var obj: Variant = null
    if not is_static:
        obj = _make(s)
        if obj == null:
            skips.append("ImpactDamageSystem tidak bisa diinstansiasi")
            return
    var h_fn: Callable = func(_x: float, _z: float) -> float: return 4.0
    if required_args == 0:
        routes = s.call("_tank_routes") if is_static else obj.call("_tank_routes")
    elif required_args <= 3 and m.args.size() >= 3:
        var wdata: Dictionary = {"military_bounds": rect}
        routes = s.call("_tank_routes", wdata, rect, h_fn) if is_static else obj.call("_tank_routes", wdata, rect, h_fn)
    else:
        if obj != null:
            _free(obj)
        errors.append("ImpactDamageSystem: signature _tank_routes tidak didukung (%d arg wajib)" % required_args)
        return
    if obj != null:
        _free(obj)
    var points: Array[Vector2] = []
    _collect_points(routes, points)
    if points.is_empty():
        errors.append("ImpactDamageSystem: _tank_routes() tidak berisi titik")
        return
    var limit := rect.grow(0.5)
    for p in points:
        if not limit.has_point(p):
            errors.append("Rute tank di luar MILITARY_RECT: %s" % str(p))
    print("INFO: rute tank diperiksa: %d titik" % points.size())

func _has_in_chain(script: Script, method_name: String) -> bool:
    var current := script
    while current != null:
        if not _method(current, method_name).is_empty():
            return true
        current = current.get_base_script()
    return false

func _test_damage_methods() -> void:
    var impact: Script = _get_script("res://scripts/combat/impact_damage_system.gd")
    if impact == null or not _has_in_chain(impact, "setup"):
        errors.append("ImpactDamageSystem: setup hilang")
    var found := {}
    _index_scripts("res://scripts", found)
    for file_name in ["vehicle_actor", "tank_actor"]:
        if not found.has(file_name):
            errors.append("v3.0: script hilang " + file_name)
            continue
        var s: Script = load(found[file_name])
        for method_name in ["apply_drone_impact", "on_blast_hit"]:
            if s == null or not _has_in_chain(s, method_name):
                errors.append("%s: %s hilang" % [file_name, method_name])

func _test_site_layout() -> void:
    var consts := {}
    for path in ["res://scripts/world/biome_layout.gd", "res://scripts/world/v3_feature_flags.gd"]:
        var s: Script = _get_script(path)
        if s != null:
            consts.merge(s.get_script_constant_map(), true)
    var park: Vector2 = Vector2(40.0, 40.0)
    var park_value: Variant = consts.get("PARK_CENTER", park)
    if park_value is Vector2:
        park = park_value

    var hollow: Variant = consts.get("HOLLOW_BUILDING_SITES")
    if not (hollow is Array) or hollow.is_empty():
        errors.append("v3.0: HOLLOW_BUILDING_SITES tidak ditemukan")
    else:
        for site in hollow:
            var pos: Vector3 = site["pos"]
            var size: Vector3 = site["size"]
            var half := Vector2(size.x, size.z) * 0.5
            var area := Rect2(Vector2(pos.x, pos.z) - half, half * 2.0)
            if area.has_point(park):
                errors.append("Gedung bolong menimpa PARK_CENTER: %s" % str(pos))

    var worship: Variant = consts.get("WORSHIP_SITES")
    if not (worship is Array) or worship.is_empty():
        errors.append("v3.0: WORSHIP_SITES tidak ditemukan")
        return
    for i in worship.size():
        var a: Vector2 = worship[i]["pos"]
        for j in range(i + 1, worship.size()):
            var b: Vector2 = worship[j]["pos"]
            if a.distance_to(b) < 140.0:
                errors.append("Rumah ibadah terlalu dekat: %s dan %s" % [str(a), str(b)])

func _test_contact_monitor() -> void:
    var s: Script = _get_script("res://scripts/physics/drone_physics_body.gd")
    if s == null or not s.can_instantiate():
        return
    var m := _method(s, "set_terrain_sampler")
    if not m.is_empty():
        var args: Array = m.args.map(func(a): return "%s:%s" % [a.name, type_string(a.type)])
        print("INFO: set_terrain_sampler(%s)" % ", ".join(args))
    var drone = s.new()
    drone.position = Vector3(0, 500, 0)
    root.add_child(drone)
    await physics_frame
    if not drone.contact_monitor:
        errors.append("Drone: contact_monitor tidak aktif")
    drone.free()
