# Drone Sandbox 3D

Sandbox drone 3D **100% gratis**: tanpa pay-to-win, tanpa mata uang, semua drone dan komponen terbuka. Dibangun dengan Godot 4.3 (`gl_compatibility`), seluruhnya dari kode teks.

> **Status:** repo ini baru berisi fondasi (autoload, boot, export preset, CI, kontrak). Fitur gameplay di bawah adalah target yang dikerjakan modul lain. Modul yang belum ada ditampilkan di layar diagnostik.

## Hasil build

| Berkas | Fungsi |
|---|---|
| `DroneSandbox.exe` | Game PC Windows 64-bit, satu file |
| `DroneController.apk` | Remote control Android via Wi-Fi/hotspot LAN |

## Fitur (target)

- Merakit drone secara fisik: frame, motor brushless, baling, ESC, FC/Arduino, baterai LiPo, kamera FPV, VTX, receiver, payload, wiring, PID tuning.
- Drone siap pakai dari kelas Rp100 ribuan sampai Rp25 juta lebih, semua gratis.
- Open world 2048x2048 m: hutan, gunung, kota, danau, ikan, hewan, mobil, motor, NPC, tank dan gedung yang bisa hancur.

## Kontrol PC (target)

| Aksi | Tombol |
|---|---|
| Throttle / Yaw | W, S / A, D |
| Pitch / Roll | Panah atas, bawah / kiri, kanan |
| Arm / Disarm | Enter |
| Ganti kamera | C |
| Payload | Spasi |
| Respawn | R |
| Return to Home | H |

Tabel ini menjadi acuan untuk modul flight.

## Kontrol Android (target)

Dua stik virtual Mode 2: kiri throttle/yaw, kanan pitch/roll. Tombol arm, mode terbang, payload, kamera, respawn, dan RTH.

## Cara pairing

1. Sambungkan PC dan HP ke Wi-Fi yang sama, atau PC ke hotspot HP.
2. Buka `DroneSandbox.exe`, catat **ID 6 digit**.
3. Buka **Drone Controller** di HP, masukkan ID tersebut.
4. Di PC, setujui **"Percayai Perangkat Ini"**.
5. Jika tidak terdeteksi, izinkan aplikasi di Windows Firewall (jaringan Private) untuk UDP 47777-47779. Beberapa Wi-Fi publik memblokir komunikasi antar perangkat.

## Unduh .exe dan .apk

1. Buka tab **Actions** di repo GitHub.
2. Pilih run **Build Drone Sandbox** yang berstatus hijau.
3. Di bagian **Artifacts**, unduh `DroneSandbox-Windows-EXE` dan `DroneController-Android-APK` (berbentuk zip, perlu login GitHub).

Untuk rilis permanen:

```bash
git tag v0.1.0
git push origin v0.1.0
```

Binary akan muncul di tab **Releases**.

### Catatan instalasi

- APK adalah build debug. Keystore dibuat ulang di setiap run CI, jadi **uninstall versi lama** sebelum memasang versi baru.
- EXE tidak ditandatangani; jika SmartScreen muncul, pilih *More info* lalu *Run anyway*.

## Menjalankan dari source

```bash
godot --headless --import
godot --path .
godot --path . -- --android-mode   # uji UI controller di PC
```

## Struktur

```
project.godot            scenes/main.tscn
scripts/boot.gd          scripts/autoload/
export_presets.cfg       .github/workflows/build.yml
docs/SHARED_CONTRACT.md  (kontrak antar modul)
```
