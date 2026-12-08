# App 與管理器介面

## 傳輸

Android Bluetooth Classic SPP，UUID `00001101-0000-1000-8000-00805F9B34FB`。管理器輸出以換行分隔的 UTF-8 JSON，手機傳送以換行結尾的 ASCII 指令。原生 Socket 與寫入佇列在 `MainActivity.kt`，Dart 邏輯在 `main.dart`。

手機先使用 Android 系統完成藍牙配對，再從 App 選擇已配對管理器。不是 BLE GATT，也沒有 iOS 端實作。

## 遙測資料

典型管理器訊息（範例數據）：

```json
{"v":1,"type":"mask","slot":0,"paired":true,"id":123,"name":"MASK-01","online":true,"light_raw":3,"activity":2,"co2_ppm":846,"tvoc_ppb":127,"temp_humid_score":1,"worn":1,"sequence":42,"age_ms":83}
```

| 產品欄位 | JSON 欄位 | 值 |
|---|---|---|
| 燈號 | `light_raw` | 0 綠、1 黃、2 紅、3 橘、255 未知 |
| 活動等級 | `activity` | 0 靜止、1 輕、2 中、3 高、4 撞擊 |
| CO₂ | `co2_ppm` | ppm；65535 不可用 |
| TVOC | `tvoc_ppb` | ppb；65535 不可用 |
| 名稱 | `name` | 設備名稱 |
| 溫濕度評分 | `temp_humid_score` | 0–3；255 不可用 |
| 配戴狀態 | `worn` | 0 未配戴、1 配戴；255 不可用 |

`slot` 是 0–11；`id` 是穩定的設備身分。`age_ms` 表示資料年齡，不應直接當作手機藍牙已中斷。

## App 可送出的指令

| 指令 | 用途 |
|---|---|
| `UNPAIR <slot> <deviceId>` | 移除目前配對對象 |
| `ALERTGET` | 讀取提示音設定 |
| `ALERTCFG <enabled> <yellow> <red> <duration_ms>` | 舊版設定，布林以 0／1 表示 |
| `ALERTCFG2 <enabled> <yellow> <orange> <red> <duration_ms> <volume>` | 新版設定，volume 1–3，duration 1000–10000 ms |
| `ALERTTEST <light>` | 以目前設定試聽 1 黃／2 紅／3 橘 |
| `ALERTFREQ <hz>` | 大聲音調，700–6000 Hz |
| `ALERTDUTY <percent>` | 大聲 PWM，僅 25 或 50 |
| `TIME <epochSeconds>` | 同步時間；目前 Android 白名單要求十位數字 |
| `HISTGET` | 請求管理器保存的歷史事件 |

新增指令必須同步 Kotlin 白名單。`alert_config` 回覆是設定權威來源；`ok:false` 不代表已儲存。App 依 `config_version` 及 `loud_hz`／`loud_duty_percent` 欄位啟用對應功能。歷史事件是否可補取及可補取多久取決於管理器韌體與儲存容量。

完整既有橋接設計參見 [管理器架構](manager-bluetooth-architecture.md)。該文件包含早期設計範例，實際 App 欄位與上述七項資料以 `MaskData.fromJson` 為準；早期例子的 battery 欄位並非目前產品資料的一部分。
