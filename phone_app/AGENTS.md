# 給 AI 開發工具的專案說明

## 範圍與語言

- 此目錄是 Vita Air Android Flutter App；中文文件及回覆使用臺灣繁體中文。
- 先讀 `README.md`、`docs/app-interface.md`、`docs/ui.md`，再閱讀相關程式。文件與實作有差異時，以目前實作確認行為並同步修正文案。
- App 透過 Android Bluetooth Classic SPP 與管理器通訊。ESP-NOW 在面罩與管理器之間運作，App 不直接接收二進位 ESP-NOW 封包。
- 儲存庫的 Arduino 接收範例不是完整的 Vita Air SPP 管理器，不要宣稱燒錄範例即可使用所有 App 功能。

## 重要檔案

- `lib/main.dart`：主題、總覽、面罩清單與詳細資料、設定、資料更新、藍牙狀態與指令。
- `lib/app_icons.dart`：自繪圖示。
- `lib/event_journal.dart`、`lib/event_journal_page.dart`：事件去重、記錄與 UI。
- `lib/app_notifications.dart`：通知介面。
- `android/app/src/main/kotlin/com/vitaair/vita_air_manager/MainActivity.kt`：原生 SPP Socket、MethodChannel／EventChannel、指令白名單、通知與 GZIP 儲存。
- `test/`：既有測試。使用者要求檢查或測試時才執行或新增測試。

## 不可任意改動的行為

1. 不要修改 ESP32 的 Wi-Fi、OTA、分區、憑證或重連架構；它們不屬於此 App 開源整理範圍。
2. 燈號保留原始值：`0` 綠、`1` 黃、`2` 紅、`3` 橘、`255` 未知。不要按照數值大小推測嚴重程度，也不要把橘色誤判成未知。
3. 活動等級 `0–4`；`4` 是撞擊。缺值不可顯示成正常或零；CO₂／TVOC 的 `65535` 是不可用值。
4. 保留 `config_version`、`loud_hz`、`loud_duty_percent` 等能力判斷；舊韌體不支援的控制項不可盲目啟用。
5. 修改指令必須同步 Dart 發送端、Kotlin 指令白名單與相容管理器的介面文件。儲存失敗時顯示失敗並讀回權威設定，不可假裝已儲存。
6. 取消配對放在設定頁；以 slot 與 device ID 檢查對象，不要誤刪其他設備。重新配對需要管理器實體配對視窗，不要自動重加。
7. 保留事件分類、去重、最多 2,000 筆與舊資料保護；不能因讀取失敗而覆寫原始記錄。
8. 五秒提示與 60 秒正式離線判定是不同狀態；不要把每次資料間隔變成藍牙強制斷線。

## UI 原則

- 白底、深灰／黑色文字與操作元件，狀態色只用於資料與警示。不要添加霓虹、發光或複雜科技裝飾。
- 保留總覽／面罩／設定三個主要入口與方便點擊的底部導覽。
- 面罩清單重點是名稱及大顆圓形燈號，詳細資料在點入後呈現。
- 事件入口及取消配對放在設定頁；不要加入多餘的小字、重複品牌文字或電池欄位。
- 長名稱需有足夠空間；資料缺漏、斷連、無權限與儲存失敗都要有清楚狀態。

## 建置與交付

- 依 `pubspec.yaml` 準備相容 Flutter／Dart，執行 `flutter pub get` 後建置。保留 lockfile。
- `flutter analyze`／`flutter test` 為可用的檢查指令；只有使用者要求檢查或測試時才執行，回報實際結果，不要宣稱未執行的檢查通過。
- 實機安裝與 ESP32 OTA 是獨立操作；本次原始碼公開不授權額外更新設備。
- 禁止提交密碼、Token、簽章金鑰、`local.properties`、裝置位址清單、使用者事件記錄、手機截圖或建置快取。
- release 目前使用 debug 簽章；不可描述為正式上架配置。簽章不同的 APK 不一定能覆蓋既有安裝，不要擅自解除安裝。
- 發布前確認提交清單，只加入明確列入範圍的檔案，保留現有協議文件及範例。
