<div align="center">
  <img src="docs/assets/logo.svg" alt="MotusVane Emblem" width="84" height="84" />
  <h1>MotusVane</h1>
  <p><strong>Ground-Up Zero-Dependency Windows USB HID Controller &amp; Auspex Telemetry Console for the Razer DeathAdder V3 Pro</strong></p>

  <p>
    <a href="https://github.com/ParkerFoundry/MotusVane/actions/workflows/ci.yml">
      <img src="https://github.com/ParkerFoundry/MotusVane/actions/workflows/ci.yml/badge.svg" alt="CI Status" />
    </a>
    <img src="https://img.shields.io/badge/Zig%200.17-Zero%20Dependencies-F7A41D?logo=zig&logoColor=white" alt="Zig 0.17" />
    <img src="https://img.shields.io/badge/Win32%20%2B%20Direct2D-Ground--Up%20UI-C81E2B" alt="Win32 + Direct2D" />
    <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11-5ba87a?logo=windows&logoColor=white" alt="Windows 10/11" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-8b8f99" alt="MIT License" />
    </a>
  </p>
</div>

---

## Why MotusVane?

Configuring DPI stages, USB polling rate, Focus Pro 30K lift-off cut-off, wireless sleep timers, and onboard button bindings on a **Razer DeathAdder V3 Pro** normally requires **Razer Synapse**—hundreds of megabytes of background services, account logins, telemetry daemons, and updater bloat.

**MotusVane** replaces that entire stack with a **ground-up, zero-dependency Zig 0.17 application (~625 KB standalone `.exe`)** built directly on Windows system DLLs (`hid.dll`, `setupapi.dll`, `user32.dll`, `d2d1.dll`, `dwrite.dll`). There is no Electron, no WebView2, no third-party UI toolkit, no `hidapi`, and no kernel driver—every HID packet, COM vtable, immediate-mode widget, Raw Input sample, and tray icon is written from scratch in pure Zig.

---

## Key Features

- **Pure User-Space Win32 HID (Zero Drivers, Zero Admin):** Speaks Razer's 90-byte USB HID Feature Report protocol (`VID 0x1532 : PID 0x00B7` wireless / `0x00B6` wired) directly through Microsoft's built-in `HidUsb` driver (`dwDesiredAccess = 0` on `MI_00`)—zero anti-cheat conflicts and zero Secure Boot issues.
- **Full DeathAdder V3 Pro Hardware Control:**
  - **Performance:** 1–5 onboard DPI stages (`100–30,000 DPI`, linked or independent X/Y), active stage switching, and USB polling rate (`125 / 500 / 1000 Hz`, plus `2K / 4K / 8K` HyperPolling ready).
  - **Optics 30K (Focus Pro Sensor):** Smart Tracking (`Low / Medium / High`) and 26-level **Asymmetric Cut-Off** (independent lift-off & landing height with live cross-section elevation visualizer) plus Motion Sync toggle.
  - **Onboard Button Remapping (Normal & HyperShift Layers):** Interactive top-down DeathAdder V3 Pro vector blueprint—click any physical button (`LMB`, `RMB`, `MMB`, `M4`, `M5`, `Scroll Up/Down`, `Bottom DPI`) to write Mouse, DPI, Multimedia (`0x0A`), Keyboard (`0x02`), Double-Click (`0x0B`), or HyperShift (`0x0C`) bindings straight to onboard Profile 1 (`0x02:0x0C`) on both Normal (`0x00`) and HyperShift (`0x01`) layers.
  - **Wireless Power Management:** Live battery percentage & charging badge in the header and Windows System Tray (turns crimson below your low-power threshold), idle sleep timeout (`1–15 min`), and low-power mode threshold (`5%–100%`).
- **Event-Driven Per-App Auto-Profile Switching:** Uses `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)` (zero polling) to automatically switch hardware profiles when focusing configured executables (e.g. `cs2.exe`, `Code.exe`), stored in `%APPDATA%\MotusVane\profiles.json`.
- **Auspex Live Raw Input Diagnostics & 90-Byte Hex Inspector:** High-resolution `WM_INPUT` + `QueryPerformanceCounter` oscilloscope measuring real-time polling Hz, inter-packet jitter ($\sigma$ ms), optical switch click-chatter (`<30 ms` bounce detector), and a live TX/RX 90-byte Razer protocol trace.
- **Snapshot Guard, Single-Instance Tray & Interactive Demo Mode (`--sim`):** Retains an immutable startup hardware snapshot for one-click rollback, enforces a single-instance Win32 mutex (`Local\MotusVane_SingleInstance_Mutex`) that wakes the tray window on relaunch, supports optional `HKCU\...\Run` startup, and includes a full simulated DeathAdder V3 Pro transport (`--sim`) so anyone can explore the app without Razer hardware.

---

## Architecture

```mermaid
flowchart LR
    subgraph UI["Ground-Up Presentation Layer (Pure Zig)"]
        App["MotusVane.exe\n(Direct2D + DirectWrite + ForgeUI)"]
        CLI["motusvane-cli.exe\n(Scriptable Diagnostic CLI)"]
    end

    subgraph Core["motusvane_core (OS-Independent Pure Zig)"]
        Ctrl["Controller\n(Snapshot Guard + 16-Frame Trace Ring)"]
        Codec["Razer 90B Codec\n(CRC-8 XOR + DPI / Sensor / Button / Power)"]
        Prof["ProfileStore\n(Built-In + JSON Persistence)"]
        Telem["TelemetryAnalyzer\n(Rolling Hz / Jitter / Chatter Detector)"]
    end

    subgraph Platform["motusvane_win32 (Zero-Dependency Win32)"]
        Hid["Win32HidTransport\n(setupapi + hid.dll dwAccess=0)"]
        Raw["RawInputMonitor\n(WM_INPUT + QPC)"]
        Tray["TrayController & AppWatcher\n(Procedural HICON + SetWinEventHook)"]
        Sim["SimTransport\n(--sim Demo Mode & Unit Tests)"]
    end

    subgraph Hardware["Razer DeathAdder V3 Pro"]
        MCU["USB HID 0x1532:0x00B7 / 0x00B6\n(MI_00 • 91-Byte Feature Report)"]
    end

    App --> Ctrl
    App --> Prof
    App --> Telem
    App --> Raw
    App --> Tray
    CLI --> Ctrl
    CLI --> Prof
    Raw --> Telem
    Ctrl --> Codec
    Ctrl --> Hid
    Ctrl --> Sim
    Hid --> MCU
```

### Engineering Highlights

| Subsystem | Implementation Details |
|---|---|
| **Zero-Dependency Zig Core (`src/core/`)** | Completely OS-independent protocol engine implementing Razer's 90-byte struct, XOR CRC-8 checksum, big-endian DPI stage codecs, Focus Pro `0x0B` optical cut-off invariants (`landing < lift`), onboard `0x02:0x0C/0x8C` button maps, JSON profile persistence, and `TelemetryAnalyzer`. Verified with 12 unit tests including live `1532:00B7` hardware captures. |
| **Pure Win32 HID & Platform (`src/platform/win32/`)** | Direct `extern "dll" fn ... callconv(.winapi)` bindings over `hid.dll`, `setupapi.dll`, `kernel32.dll`, `user32.dll`, `shell32.dll`, `gdi32.dll`, and `advapi32.dll`. Includes procedural in-memory 32×32 ARGB Mechanicus cog-and-vane `HICON` generation (zero `.ico` files) and zero-polling `SetWinEventHook` foreground tracking. |
| **Ground-Up Direct2D UI (`src/ui/`)** | Hand-written COM vtable bindings for `ID2D1Factory`, `ID2D1HwndRenderTarget`, `IDWriteFactory`, and `IDWriteTextFormat` plus a bespoke immediate-mode Mechanicus widget toolkit (`forge_ui.zig`) featuring custom sliders, switches, a clickable top-down mouse blueprint, and a real-time Raw Input oscilloscope—all compiling to a single ~625 KB binary. |
| **Live-Verified Wire Spec (`docs/PROTOCOL.md`)** | All command classes (`0x00`, `0x02`, `0x04`, `0x05`, `0x07`, `0x0B`) and wireless pacing rules verified live against a Razer DeathAdder V3 Pro (`1532:00B7`, Firmware `v1.02`). |

See [docs/PROTOCOL.md](docs/PROTOCOL.md) for the complete byte-level `1532:00B7` protocol specification and live hardware captures.

---

## Requirements

- **OS:** Windows 10 / Windows 11 (x64)
- **Hardware:** Razer DeathAdder V3 Pro (`VID 0x1532 : PID 0x00B7` 2.4 GHz Wireless or `PID 0x00B6` USB-C Wired; also supports alt PIDs `0x00C2`/`0x00C3` and HyperPolling dongle `0x00B3`).
- **No Razer Mouse?** Launch with `--sim` (or let MotusVane fall back automatically) to explore the complete console, blueprint, and Raw Input oscilloscope using the built-in simulated controller.

---

## Quick Start (Pre-Built Release — No Zig Required)

1. Download **`MotusVane-v0.1.0-win-x64.zip`** from the [Releases](https://github.com/ParkerFoundry/MotusVane/releases) page and extract it anywhere.
2. Run **`MotusVane.exe`** to open the desktop console & system tray daemon, or **`motusvane-cli.exe inspect`** from a terminal.
3. Optional flags: `--sim` (interactive Demo Mode without Razer hardware) or `--minimized` (start silently in the Windows System Tray).

---

## Building & Running Locally

### Prerequisites
- [Zig 0.17.1](https://ziglang.org/download/) (`winget install --id zig.zig`) — zero other dependencies or SDKs required!

### Commands

```powershell
# 1. Run all pure-Zig core unit tests
zig build test

# 2. Build tiny standalone ReleaseSmall executables (~625 KB)
zig build -Doptimize=ReleaseSmall

# 3. Launch the Mechanicus Direct2D desktop console
zig build run
# Optional flags:
#   zig build run -- --sim        Force interactive simulated DeathAdder V3 Pro mode
#   zig build run -- --minimized  Launch silently into the Windows System Tray
```

### Hardware Diagnostic CLI

A standalone CLI (`motusvane-cli.exe`) is built alongside the GUI for read-only hardware inspection and scripting:

```powershell
# Full read-only hardware, sensor, button map, and USB HID collection report
zig build cli -- inspect

# Quick wireless battery & sleep timer readout
zig build cli -- battery

# Set active DPI (linked X/Y or independent X Y)
zig build cli -- dpi 1600
zig build cli -- dpi 1600 1800

# Switch active onboard DPI stage (1..5) or USB polling rate (Hz)
zig build cli -- stage 3
zig build cli -- poll 1000

# List or apply named profiles (add --sim to test without hardware)
zig build cli -- profiles
zig build cli -- profile "Skitarii Precision"
```

---

## Project Layout

```text
├── .github/workflows/ci.yml        # Automated Windows CI (zig fmt, zig build test, ReleaseSmall, --sim smoke)
├── build.zig / build.zig.zon       # Zero-dependency Zig 0.17 build graph
├── docs/
│   ├── PROTOCOL.md                 # Live-verified 1532:00B7 90-byte Razer HID protocol specification
│   └── assets/logo.svg             # Mechanicus brass cog & directional vane SVG emblem
└── src/
    ├── core/                       # OS-independent Zig protocol codec, controller, profiles, telemetry, tests
    ├── platform/win32/             # Zero-dependency Win32 HID, Raw Input, procedural tray, foreground hook, storage
    ├── ui/                         # Ground-up Direct2D/DirectWrite COM bindings, ForgeUI widgets, console app
    ├── cli/main.zig                # Standalone diagnostic & scripting CLI (motusvane-cli.exe)
    └── main.zig                    # Desktop GUI entry point (MotusVane.exe)
```

---

## Disclaimer & License

MotusVane communicates directly with your Razer mouse over standard Windows USB HID Feature Reports using community-documented and live-verified protocol frames. Hardware control is provided without warranty under the [MIT License](LICENSE).
