class_name BlueprintStorage
extends RefCounted

const DIR = "user://blueprints"

func _sanitize(text: String) -> String:
    var out = ""
    for c in text.to_lower():
        if "abcdefghijklmnopqrstuvwxyz0123456789_-".contains(c):
            out += c
        elif c == " ":
            out += "_"
    return out.left(48)

func _path(file_name: String) -> String:
    var base = _sanitize(file_name.get_file().trim_suffix(".json"))
    return "" if base == "" else "%s/%s.json" % [DIR, base]

func _encode(value):
    if value is Vector3:
        return [value.x, value.y, value.z]
    if value is Dictionary:
        var d: Dictionary = {}
        for k in value:
            d[k] = _encode(value[k])
        return d
    if value is Array:
        return value.map(_encode)
    return value

func _decode(cfg: Dictionary) -> Dictionary:
    var v = cfg.get("battery_offset")
    if v is Array and v.size() >= 3:
        cfg["battery_offset"] = Vector3(float(v[0]), float(v[1]), float(v[2]))
    return cfg

func save_blueprint(cfg: Dictionary) -> Dictionary:
    var id = _sanitize(str(cfg.get("id", cfg.get("name", ""))))
    if id == "":
        id = "bp_%d" % int(Time.get_unix_time_from_system())
    var made = DirAccess.make_dir_recursive_absolute(DIR)
    if made != OK:
        return {"ok": false, "path": "", "err": error_string(made)}
    var path = _path(id)
    var data = cfg.duplicate(true)
    data["id"] = id
    var f = FileAccess.open(path, FileAccess.WRITE)
    if f == null:
        return {"ok": false, "path": path, "err": error_string(FileAccess.get_open_error())}
    f.store_string(export_config_clipboard(data))
    f.close()
    return {"ok": true, "path": path, "err": ""}

func load_blueprint(file_name: String) -> Dictionary:
    var path = _path(file_name)
    if path == "" or not FileAccess.file_exists(path):
        return {}
    return import_config_text(FileAccess.get_file_as_string(path))

func list_blueprints() -> Array:
    var out: Array = []
    var dir = DirAccess.open(DIR)
    if dir == null:
        return out
    for f in dir.get_files():
        if f.ends_with(".json"):
            out.append(f)
    out.sort()
    return out

func delete_blueprint(file_name: String) -> bool:
    var path = _path(file_name)
    if path == "" or not FileAccess.file_exists(path):
        return false
    return DirAccess.remove_absolute(path) == OK

func export_config_clipboard(cfg: Dictionary) -> String:
    return JSON.stringify(_encode(cfg), "  ")

func import_config_text(json_str: String) -> Dictionary:
    var json = JSON.new()
    if json.parse(json_str) != OK or not (json.data is Dictionary):
        return {}
    return _decode(json.data)
