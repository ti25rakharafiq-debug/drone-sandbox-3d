@echo off
title Buka Port Firewall Drone Sandbox
net session >nul 2>&1
if errorlevel 1 (
    echo Meminta izin Administrator...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo === Membuka UDP 47777-47779 (Private + Public) ===
netsh advfirewall firewall delete rule name="DroneSandbox UDP In" >nul 2>&1
netsh advfirewall firewall delete rule name="DroneSandbox UDP Out" >nul 2>&1
netsh advfirewall firewall add rule name="DroneSandbox UDP In" dir=in action=allow protocol=UDP localport=47777,47778,47779 profile=private,public
netsh advfirewall firewall add rule name="DroneSandbox UDP Out" dir=out action=allow protocol=UDP localport=47777,47778,47779 profile=private,public

echo.
echo === Mematikan aturan BLOKIR untuk DroneSandbox / Godot ===
echo (Aturan blokir mengalahkan aturan izin.)
powershell -NoProfile -Command "Get-NetFirewallRule -Direction Inbound -Action Block -Enabled True -ErrorAction SilentlyContinue | Where-Object { ($_ | Get-NetFirewallApplicationFilter).Program -match 'DroneSandbox|Godot' } | ForEach-Object { Write-Host ('Dimatikan: ' + $_.DisplayName); $_ | Disable-NetFirewallRule }"

echo.
echo === Alamat IPv4 laptop ===
ipconfig | findstr /c:"IPv4"

echo.
echo === Proses yang sedang memakai port (kolom terakhir = PID) ===
netstat -ano -p udp | findstr /r ":4777[789]"
if errorlevel 1 echo Tidak ada. Port bebas, atau game belum dibuka.
echo.
tasklist | findstr /i "DroneSandbox Godot"
echo.
echo Jika ada exe lama, tutup lewat Task Manager sebelum membuka game.
pause
