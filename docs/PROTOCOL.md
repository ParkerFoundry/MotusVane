# Razer DeathAdder V3 Pro (`1532:00B7`) Wire Protocol Specification

This document records the USB HID control protocol verified live against a **Razer DeathAdder V3 Pro (2.4 GHz Wireless, Firmware `v1.02`)** on Windows 11 using pure user-space `HidUsb` (`hid.dll` / `setupapi.dll` / `kernel32.dll`).

---

## 1. USB Identifiers & Windows Pure User-Space Access

| Mode | VID | PID | Control Endpoint | Feature Report Length |
|---|---|---|---|---|
| 2.4 GHz Wireless Dongle | `0x1532` | `0x00B7` (alt `0x00C3`) | `MI_00` (`UsagePage 0x0001`, `Usage 0x0002`) | **91 bytes** (`0x00` Report ID + 90-byte frame) |
| USB-C Wired | `0x1532` | `0x00B6` (alt `0x00C2`) | `MI_00` (`UsagePage 0x0001`, `Usage 0x0002`) | **91 bytes** |
| HyperPolling Dongle | `0x1532` | `0x00B3` | `MI_00` | **91 bytes** |

### Zero-Driver Windows `HidUsb` Technique
Windows exclusively locks system mouse collections (`UsagePage=0x0001, Usage=0x0002`) against `CreateFileW` with `GENERIC_READ | GENERIC_WRITE` (`ERROR_ACCESS_DENIED` / `5`).  
However, opening the `MI_00` device interface path with:
- `dwDesiredAccess = 0`
- `dwShareMode = FILE_SHARE_READ | FILE_SHARE_WRITE`

succeeds without administrator elevation, without `WinUSB`/Zadig, and without kernel drivers, and allows full `HidD_SetFeature` + `HidD_GetFeature` round-trips on the 91-byte Feature Report.

---

## 2. 90-Byte Razer Protocol Frame

Windows prepends a 1-byte Report ID (`0x00`), producing a 91-byte Feature Report buffer. Bytes `1..90` contain the 90-byte Razer protocol struct:

| Offset (90B) | Offset (91B HID) | Field | Description |
|---:|---:|---|---|
| `0` | `1` | `status` | `0x00` New Command, `0x01` Busy, `0x02` Success, `0x03` Failure, `0x04` Timeout, `0x05` Not Supported |
| `1` | `2` | `transaction_id` | `0x1F` for DeathAdder V3 Pro (wired & 2.4 GHz dongle) |
| `2..3` | `3..4` | `remaining_packets` | Big-endian `u16` (`0x0000` for single-frame requests) |
| `4` | `5` | `protocol_type` | `0x00` |
| `5` | `6` | `data_size` | Payload length in bytes (`0..80`) |
| `6` | `7` | `command_class` | Subsystem ID (`0x00` System, `0x02` Buttons, `0x04` DPI, `0x05` Profiles, `0x07` Power, `0x0B` Optics) |
| `7` | `8` | `command_id` | Bit 7 (`0x80`) set = Read (`GET`), cleared = Write (`SET`) |
| `8..87` | `9..88` | `arguments[80]` | Command payload (zero-padded) |
| `88` | `89` | `crc` | XOR checksum over 90B bytes `[2..88)` (i.e. `remaining_packets` through `arguments[79]`) |
| `89` | `90` | `reserved` | `0x00` |

### Wireless Pacing & Retry Rules
After `HidD_SetFeature`, the 2.4 GHz receiver needs ~15–20 ms for the RF round-trip to the mouse MCU. `MotusVane` waits 18 ms before polling `HidD_GetFeature` (retrying up to 8 times if `status` is `0x00` or `0x01`, and verifying `command_class` + `command_id` match the request).

---

## 3. Live-Verified Command Reference (Firmware `v1.02`)

### System & Polling (`Class 0x00`)
| Operation | Class | ID | Data Size | Payload / Response Format |
|---|---|---|---:|---|
| Get Firmware Version | `0x00` | `0x81` | `0x02` | `args[0]=major`, `args[1]=minor` (live: `01 02` -> `v1.02`) |
| Get Serial Number | `0x00` | `0x82` | `0x16` | 22-byte ASCII serial string |
| Get / Set Device Mode | `0x00` | `0x84` / `0x04` | `0x02` | `args[0]`: `0x00` Normal (onboard), `0x03` Driver Mode |
| Get / Set Polling Rate | `0x00` | `0x85` / `0x05` | `0x01` | `0x01` = 1000 Hz, `0x02` = 500 Hz, `0x08` = 125 Hz |
| Get / Set Extended Polling | `0x00` | `0xC0` / `0x40` | `0x01` / `0x02` | HyperPolling dongle: `0x01`=8K, `0x02`=4K, `0x04`=2K, `0x08`=1K |

### Wireless Power (`Class 0x07`)
| Operation | Class | ID | Data Size | Payload / Response Format |
|---|---|---|---:|---|
| Get Battery Level | `0x07` | `0x80` | `0x02` | `args[1]` = `0..255` (`percent = raw * 100.0 / 255.0`) |
| Get Charging Status | `0x07` | `0x84` | `0x02` | `args[1]` = `0x00` discharging, `0x01` charging |
| Get / Set Idle Sleep Timer | `0x07` | `0x83` / `0x03` | `0x02` | Big-endian `u16` seconds (`60..900`, e.g. `00 B4` = 180s) |
| Get / Set Low-Power Threshold | `0x07` | `0x81` / `0x01` | `0x01` | `args[0]` = `0..255` (`0x4C` = ~30%) |

### DPI & Stage Table (`Class 0x04`)
| Operation | Class | ID | Data Size | Payload / Response Format |
|---|---|---|---:|---|
| Get / Set Active DPI XY | `0x04` | `0x85` / `0x05` | `0x07` | `[0x01 (VARSTORE), x_hi, x_lo, y_hi, y_lo, 0x00, 0x00]` (`100..30000`, step 50) |
| Get / Set DPI Stages | `0x04` | `0x86` / `0x06` | `0x26` | `[0x01, active_stage(1..5), count(1..5), (idx, x_hi, x_lo, y_hi, y_lo, 0, 0) × 5]` |

Live capture verified on `1532:00B7`:
```text
01 04 05  01 01 90 01 90 00 00  02 03 20 03 20 00 00  03 06 40 06 40 00 00  04 0C 80 0C 80 00 00  05 19 00 19 00 00 00
-> Active Stage 4/5: 400, 800, 1600, 3200*, 6400 DPI
```

### Focus Pro 30K Optical Sensor (`Class 0x0B`)
| Operation | Class | ID | Data Size | Payload / Response Format |
|---|---|---|---:|---|
| Get / Set Calibration Mode | `0x0B` | `0x83` / `0x03` | `0x03` | `[0x00, 0x04 (sensor ID), mode]` (`0x00` Smart Tracking, `0x01` Asymmetric Cut-Off) |
| Get / Set Tracking / LOD | `0x0B` | `0x8B` / `0x0B` | `0x05` | `[0x00, 0x04, smart_preset (0=Low,1=Med,2=High), lift(2..26), landing(1..lift-1)]` |
| Get Sensor Capabilities | `0x0B` | `0x8E` | `0x08` | Live response: `04 00 00 00 00 12 00 00` |

### Onboard Profiles & Button Mapping (`Class 0x05` & `Class 0x02`)
| Operation | Class | ID | Data Size | Payload / Response Format |
|---|---|---|---:|---|
| Get Onboard Profile Count | `0x05` | `0x80` | `0x01` | Live response: `0x01` (1 onboard memory profile) |
| Get / Set Button Binding | `0x02` | `0x8C` / `0x0C` | `0x0A` | `[profile(0x01), btn_id, layer(0x00=Normal, 0x01=HyperShift), action_type, arg_len, arg0..arg3]` |

**Verified DeathAdder V3 Pro Button IDs** (enumerated via `0x02:0x84`):
`0x01` Left · `0x02` Right · `0x03` Middle · `0x04` Side Back (M4) · `0x05` Side Forward (M5) · `0x09` Scroll Up · `0x0A` Scroll Down · `0x60` Bottom DPI Button.

**Verified Action Types (Live-Tested on Firmware `v1.02`):**
- `0x00` Disabled (`arg_len = 0`)
- `0x01` Mouse Button (`arg_len = 1`: `0x01`..`0x05`, `0x09` Scroll Up, `0x0A` Scroll Down)
- `0x02` Keyboard Key (`arg_len = 2`: `[modifier_mask, hid_usage_id]`, e.g. `0x01, 0x06` = `Ctrl+C`, `0x00, 0x68` = `F13`)
- `0x06` DPI Function (`arg_len = 1`: `0x01` Stage Up, `0x02` Stage Down, `0x05` Clutch, `0x06` Cycle Up, `0x07` Cycle Down)
- `0x0A` Multimedia / Consumer Control (`arg_len = 2`, big-endian 16-bit HID usage: `00 E9` Vol+, `00 EA` Vol-, `00 E2` Mute, `00 CD` Play/Pause)
- `0x0B` Double-Click (`arg_len = 1`: `0x01`)
- `0x0C` HyperShift / Fn (`arg_len = 1`: `0x01`; write to both layer `0x00` and `0x01`)
