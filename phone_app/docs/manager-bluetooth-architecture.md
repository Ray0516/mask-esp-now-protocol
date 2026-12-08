> 此文件保留管理器設計背景；目前 App 的欄位與指令契約請先閱讀 [app-interface.md](app-interface.md)。

# Phone link: Bluetooth Classic SPP

## Decision

The manager firmware uses Bluetooth Classic SPP as a serial telemetry and validated control link. The AI-Thinker ESP32-CAM uses the original ESP32 SoC, which supports Bluetooth BR/EDR and the Serial Port Profile. This choice targets Android phones, whose apps can open an RFCOMM/SPP connection.

**Compatibility boundary:** ordinary iOS apps cannot open generic Bluetooth Classic SPP. If iPhone support is required, keep this payload schema and implement a BLE GATT transport (or use a product-specific MFi accessory route); do not assume the SPP service will appear as an iPhone app connection.

## Radio and concurrency model

```text
Mask nodes ── ESP-NOW telemetry ──┐
                                  v
                           ESP32-CAM manager ── ST7735S: device name + light color
                                  │
                                  └── Bluetooth Classic SPP / RFCOMM ── Android app
```

ESP-NOW and Bluetooth are both enabled while the manager is in Wi-Fi station mode. They do **not** transmit at the same instant: the original ESP32 has one 2.4 GHz RF chain and Espressif arbitrates Wi-Fi/BT airtime by time slicing. Espressif lists ESP-NOW receive with Classic Bluetooth inquiry, page, and connected states as stable in STA mode. A setup SoftAP is a different coexistence case, so the app link is best-effort while the recovery portal is active. Wi-Fi scans and Bluetooth discovery temporarily consume airtime; avoid running either during time-critical telemetry or an OTA transfer. The manager skips BLE discovery while an SPP phone is connected.

Keep all Bluetooth reads/writes and JSON serialization in the main loop. ESP-NOW callbacks only enqueue frames; they never access the Bluetooth stack or draw the TFT. The phone connection is optional: no phone, Bluetooth failure, or app disconnect must not stop ESP-NOW reception, the TFT, Wi-Fi recovery, or OTA. SPP sends one roster slot every 100 ms, so all twelve entries are refreshed in about 1.2 seconds; a received telemetry frame is reflected on the next pass through its slot.

## Connection flow

1. On boot, after the existing BLE scanner is initialized, start an SPP server advertised as `VitaAir-Manager`.
2. The Android app asks the user to pair with that device in Android Bluetooth settings, then opens the standard SPP/RFCOMM service (UUID `00001101-0000-1000-8000-00805F9B34FB`).
3. On connect, the manager sends a `manager` line and begins sending all twelve roster slots round-robin. The app reconstructs the list by `slot`; unpaired slots have `paired:false` and null values.
4. Each `mask` line carries raw received light code and the cached sensor values. The phone visualizes the raw light code as green/yellow/orange/red and shows detailed sensor values. The small TFT continues to render only the light color and device name.
5. Pairing remains a physical-button action on the manager. The phone can remove a roster entry and change the manager buzzer policy over SPP; it cannot enroll a mask node. Firmware OTA continues through the separate authenticated Wi-Fi/ArduinoOTA path.

## SPP application framing

The stream is UTF-8 newline-framed. The manager sends compact JSON Lines; phone commands are ASCII command lines; command replies are JSON Lines. RFCOMM is a byte stream, so the phone app must buffer bytes until newline; a read callback is not guaranteed to return exactly one message. Ignore unknown fields and unknown message types. `v` is the SPP schema version, independent of the ESP-NOW frame version.

Initial server message:

```json
{"v":1,"type":"manager","name":"Vita Air Manager","slots":12,"interval_ms":1200}
```

Roster-slot message:

```json
{"v":1,"type":"mask","slot":0,"paired":true,"id":27375793,"name":"MASK-A01","online":true,"light_raw":2,"activity":2,"co2_ppm":846,"tvoc_ppb":127,"battery_pct":91,"boot_id":2103050753,"sequence":42,"age_ms":83}
```

Field meanings and sentinels:

| Field | Type | Meaning |
| --- | --- | --- |
| `slot` | integer 0–11 | Manager's stable local roster index |
| `paired`, `online` | boolean | Enrolled identity and fresh telemetry (10-second freshness window) |
| `id`, `name` | integer/string or `null`/empty string | Stable mask-node ID and its announced name |
| `light_raw` | 0, 1, 2, 3, or `null` | Forwarded ESP-NOW light code: green, yellow, red, orange; unknown maps to null |
| `activity` | 0–4 or `null` | 0 still, 1 light, 2 medium, 3 high, 4 impact |
| `co2_ppm`, `tvoc_ppb` | integer or `null` | Latest ESP-NOW reading; unavailable sentinel maps to null |
| `battery_pct` | 0–100 or `null` | Optional packet value; not required to be displayed by the app |
| `boot_id`, `sequence` | integer or `null` | Source packet identity/order for deduplication and diagnostics |
| `age_ms` | integer or `null` | Age of the most recently accepted sample when this line was emitted |

No health interpretation is inferred from sensor values or light code. This phone-facing transport preserves the values accepted by the ESP-NOW parser.

## Buzzer control API

The Settings page controls the ESP32-CAM manager's GPIO4 buzzer through the existing paired Bluetooth Classic SPP link. This is a device-side sound policy, separate from Android phone notifications. The phone reads the saved device setting on connect; the manager stores changes in NVS so they survive reboot.

Read the current policy by sending `ALERTGET`. Set it with:

```text
ALERTCFG2 <enabled:0|1> <yellow:0|1> <orange:0|1> <red:0|1> <duration_ms:1000..10000> <volume:1..3>
ALERTTEST <light:1|2|3>
ALERTFREQ <hz:700..6000>
ALERTDUTY <percent:25|50>
```

For example, `ALERTCFG2 1 1 1 1 2000 2` enables all three colors for two seconds at medium volume. `ALERTCFG2 0 1 1 1 2000 2` mutes immediately while retaining these selections. Volume 1/2 uses 8-bit PWM duty 16/64 on GPIO4 (6.25%/25%). Volume 3 uses selectable duty 64 or 128 (25% or 50%), defaulting to 25%. These are output levels, not calibrated sound-pressure levels; audible results depend on the buzzer and its driver. `ALERTTEST 3` plays the orange pattern using the saved duration and volume, only if the master and orange switches are enabled. The response is `{"type":"alert_test","ok":true}` or `ok:false`.

The manager replies with its authoritative saved state:

```json
{"v":1,"type":"alert_config","ok":true,"config_version":2,"enabled":true,"yellow":true,"orange":true,"red":true,"duration_ms":2000,"volume":2}
```

`ok:false` means validation or NVS persistence failed; the remaining fields still report the manager's current policy. Small/medium frequencies are yellow 2200 Hz, orange 2500 Hz and red 2800 Hz; large mode uses the saved loud tone frequency for all colors (default 4000 Hz). Changing frequency changes pitch and does not guarantee higher measured sound pressure. Their pulse patterns remain firmware-defined. The phone checks `config_version` before enabling orange, volume and test controls. The legacy command `ALERTCFG <enabled> <yellow> <red> <duration_ms>` remains accepted and preserves the existing orange/volume settings. V2 settings use `alertcfg/config2`; the old `config` record is retained and is read only as fallback. Configuration is written on explicit commands, not periodically.

### Five-second data warning

After more than 5000 ms without a mask sample, the TFT shows a small separate gray marker and the phone shows a link warning without replacing the received lamp color. Phone detail labels this `可能斷連`. The phone also marks its manager connection indicator orange if no manager messages arrive for more than five seconds. These warnings clear when data returns, cause no disconnect/reconnect action by themselves, and do not create offline events. Existing formal timeout thresholds remain unchanged (TFT 30 s; phone 60 s; manager offline journal 60 s). If nodes transmit every ten seconds, the five-second warning will appear during normal reporting intervals.

This API requires the phone to be connected to the manager over SPP. It does not require Wi-Fi and does not change the separate OTA path.

### Loud tone selection (App 1.3.1)

`ALERTFREQ` changes only the large-volume tone frequency, which defaults to 4000 Hz. Successful commands store a uint16 in `alertcfg/loudhz` and return the full `alert_config` with `loud_hz`. Invalid values or storage failures return `ok:false` with the current authoritative setting. Repeating the same frequency avoids another NVS write. Existing config/config2 records are unchanged.

The app enables the frequency selector only when the manager advertises `loud_hz`. It offers 700, 800 and 900 Hz, followed by 1000–6000 Hz in 500 Hz steps. Select volume “大”, choose a frequency, then use the same light's test button to compare. The selected tone changes pitch; the acoustic loudest frequency has to be identified by listening or measurement on the fitted buzzer. Small and medium modes keep the per-color frequencies.

## OTA decision

**Yes: use manager OTA for this firmware change.** The existing project already has two application slots, an OTA boot selector, ArduinoOTA authentication, and delayed boot confirmation/rollback logic. Build using the `ota` environment and update only the currently running manager. Do not change the partition table as part of adding SPP. Mask-node OTA/FOTA remains out of scope; its transport and verification protocol are not implemented.

Before deployment, confirm the SPP build fits the existing app partition and confirm OTA is reachable on the saved Wi-Fi. After upload, verify the TFT and ESP-NOW path recover before the 60-second rollback confirmation; only then test an Android SPP pairing. If the SPP link is unavailable or consumes too much heap, the existing receiver behavior must still continue without rebooting.

### Loud waveform selection (App 1.3.2)

`ALERTDUTY 25` and `ALERTDUTY 50` select the large-volume PWM waveform. The reply includes `loud_duty_percent` in the full authoritative `alert_config`. The app enables the selector only when this field is present and valid.

The setting is persisted independently in `alertcfg/loudduty`; missing values default to 25%. Repeating the current setting avoids another flash write. Invalid commands or storage failures return `ok:false`, preserving the current setting. Small/medium modes, saved frequency, Wi-Fi profiles and OTA partitions are unchanged. Changing waveform stops the current sound; the same-color test button can compare both at a fixed frequency.

Murata documents a model-specific example where 25% duty improves output by exciting an even harmonic. This is not a measured gain for the fitted buzzer: https://www.murata.com/en-global/support/faqs/sound/sounder/char/sch0006
