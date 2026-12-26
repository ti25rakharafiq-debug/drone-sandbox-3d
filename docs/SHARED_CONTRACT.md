# Shared Contract: Drone Sandbox 3D

Kontrak ini **terkunci**. Semua akun (1-15) wajib mengikuti persis. Perubahan hanya lewat pemilik file (Akun 1).

## 1. Teknis dasar

- Godot 4.3-stable, renderer `gl_compatibility`, GDScript, semua file ditulis sebagai teks.
- Autoload HANYA dua: `EventBus` dan `GameState`. Jangan menambah autoload.
- Satuan fisika wajib SI: m, kg, s, N, N*m, V, A, rad/s. 1 unit Godot = 1 meter.
- Window 1280x720, stretch `canvas_items`, aspect `expand`.

## 2. Modul yang dimuat boot.gd

| Mode | Script | Kapan |
|---|---|---|
| `workbench` | `res://scripts/workbench/workbench_scene.gd` | default desktop |
| `flight` | `res://scripts/flight/flight_world_main.gd` | desktop, mode flight |
| `android_controller` | `res://scripts/android/android_app_main.gd` | Android, `--android-mode`, atau `GameState.force_android_ui` |

Aturan modul:

- Script wajib `extends Node` atau turunannya (`Node3D`, `Control`), dan `_init()` tanpa argumen wajib.
- Boot membuatnya dengan `script.new()`, jadi modul membangun child-nya sendiri lewat kode.
- Saat mode berganti, modul lama di-`queue_free()`. Simpan data yang harus bertahan di `GameState`.

### Alur terbang

1. `GameState.set_drone_config(config)`
2. `GameState.selected_spawn_zone = zone`
3. `GameState.set_mode("flight")`

Modul flight membaca config dan zona dari `GameState` di `_ready()`. Signal `flight_spawn_requested` dipakai untuk spawn ulang saat flight **sudah** aktif; signal ini tidak mengganti mode. Kembali ke bengkel: `GameState.set_mode("workbench")`.

## 3. EventBus signals

```gdscript
signal mode_changed(new_mode: String)
signal drone_config_changed(config: Dictionary)
signal flight_spawn_requested(config: Dictionary, spawn_zone: String)
signal pairing_request_received(device_id: String, device_name: String, ip: String, port: int)
signal pairing_status_changed(connected: bool, device_name: String, ip: String)
signal controller_input_updated(input: Dictionary)
signal telemetry_updated(telem: Dictionary)
signal entity_destroyed(entity_type: String, position: Vector3, score_points: int)
signal drone_damaged(part_slot: String, integrity: float, reason: String)
signal world_reset_requested()
signal toast_message(text: String, level: String)
```

## 4. Nilai string

- Mode: `"workbench"`, `"flight"`, `"android_controller"`.
- Spawn zone: `"city"`, `"forest"`, `"military"`, `"lake"`.

## 5. GameState

Variabel: `active_mode`, `active_drone_config`, `selected_spawn_zone`, `force_android_ui`, `is_armed`, `session_pair_code`, `trusted_devices`, `last_control_input`, `last_telemetry`, `sandbox_stats`, `world_seed`.

| Method | Perilaku |
|---|---|
| `set_mode(new_mode)` | validasi, simpan, emit `mode_changed` (diabaikan jika sama) |
| `set_drone_config(config)` | salin, emit `drone_config_changed` |
| `get_drone_config()` | salinan config |
| `record_kill(entity_type)` | `tank`, `vehicle`/`car`/`motorcycle`, `building`, `npc`/`animal`/`wildlife`/`fish`, `crash` |
| `reset_stats()` | nolkan `sandbox_stats` |
| `generate_pair_code()` | ID 6 digit baru (String) |
| `is_device_trusted(device_id)` | bool |
| `add_trusted_device(device_id, device_name, ip)` | simpan ke `user://trusted_devices.json` |
| `remove_trusted_device(device_id)` | hapus dan simpan |

Statistik **tidak** dicatat otomatis: pihak yang menghancurkan entitas memanggil `GameState.record_kill()` **dan** emit `entity_destroyed`. Penerima signal tidak boleh memanggil `record_kill` lagi.

`is_armed` ditulis oleh modul flight. `last_control_input` dan `last_telemetry` diperbarui otomatis dari signal.

### last_control_input

```gdscript
{"throttle":0.0,"yaw":0.0,"pitch":0.0,"roll":0.0,"arm":false,"mode":"ANGLE",
 "trigger_payload":false,"cam_next":false,"respawn":false,"rth":false,"source":"keyboard"}
```

### sandbox_stats

```gdscript
{"kills_tank":0,"kills_vehicle":0,"kills_building":0,"kills_npc":0,"crashes":0}
```

## 6. Jaringan

```
DISCOVERY_PORT = 47777
CONTROL_PORT   = 47778
TELEMETRY_PORT = 47779
MAGIC          = "DRNSBX1"
PROTOCOL_VER   = 1
```

Protokol UDP. Konstanta tersedia di `GameState` (contoh: `GameState.CONTROL_PORT`).

## 7. Collision layer (1-indexed)

| Layer | Isi | Nilai bit |
|---|---|---|
| 1 | Terrain/World | 1 |
| 2 | PlayerDrone | 2 |
| 3 | DestructibleBuildings | 4 |
| 4 | Vehicles | 8 |
| 5 | Tanks | 16 |
| 6 | NPC/Wildlife/Fish | 32 |
| 7 | Debris/Projectiles | 64 |

## 8. Target yang bisa rusak

Masuk group `"damageable"` dan punya method:

```gdscript
func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary
```
