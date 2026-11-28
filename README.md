# KasaMac

A macOS menu bar app for controlling TP-Link Kasa/Tapo smart plugs on your local network and automatically keeping your MacBook's battery within a healthy charge range.

## Features

- **Smart plug control**: Discover Kasa/Tapo plugs (including multi-outlet power strips) on your LAN and toggle them directly from the menu bar.
- **Battery optimizer**: Uses macOS `IOKit` power source notifications natively (no `pmset` polling) to turn a designated charger plug off at your upper charge limit (default `80%`) and back on at your lower limit (default `20%`).
- **Modern Kasa/Tapo auth support**: Optional TP-Link account email & password stored in macOS Keychain for newer KLAP/Tapo firmware.

## Setup (macOS)

1. **Install Python dependencies** (one-time):
   ```bash
   ./scripts/setup_python.sh
   ```
   This creates a virtual environment at `~/Library/Application Support/KasaMac/venv` and installs `python-kasa` from `requirements.txt`.

2. **Build & run in Xcode**:
   - Open `KasaMac.xcodeproj` in Xcode 15.4+ (macOS 14.5+).
   - Select the `KasaMac` scheme and press **Run (`⌘R`)**.
   - On macOS 15+, grant **Local Network** access when prompted so discovery broadcasts can reach your plugs.

3. **Optional settings** (gear icon in the menu bar popover):
   - **TP-Link Account**: Only needed if your plugs run newer firmware requiring local authentication.
   - **Python Environment**: Auto-detects `~/Library/Application Support/KasaMac/venv/bin/python3` (or local `.venv`), or you can specify a custom `python3` path.
   - **Broadcast Target**: Override `255.255.255.255` (e.g., `192.168.1.255`) if your Mac has multiple network interfaces or a VPN active.

## Architecture

- `KasaMac/Services/BatteryMonitor.swift` — Native macOS `IOKit.ps` battery & AC power listener.
- `KasaMac/Services/KasaService.swift` — Async `Process` runner invoking the bundled `kasa_cli.py` JSON bridge.
- `KasaMac/Python Files/kasa_cli.py` — `python-kasa` CLI wrapper supporting discovery, toggling, multi-outlet strips, and clean disconnects.
- `KasaMac/ViewModels/KasaViewModel.swift` — `@MainActor` state, persisted preferences, and battery hysteresis loop.
- `KasaMac/Views/` — Window-style `MenuBarExtra` UI (`ContentView`, `PlugListView`, `BatteryOptimizerView`, `SettingsView`).
