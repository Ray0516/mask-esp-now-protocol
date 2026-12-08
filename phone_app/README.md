# Vita Air — Android 面罩管理 App

Vita Air 的 Flutter 原始碼、完整 UI、Android Bluetooth Classic SPP 橋接與圖示資源。此目錄以 **MIT License** 開源；可下載、修改及再散布，需保留授權聲明。

目前版本：`1.3.2+15`。這是 Android App；目前未實作 iOS 藍牙連線。

## 功能

- 總覽、面罩管理、設定三個頁面，最多顯示 12 台面罩。
- 顯示面罩名稱、燈號、活動等級、CO₂、TVOC、溫濕度評分與配戴狀態。
- 燈號：`0` 綠、`1` 黃、`2` 紅、`3` 橘、`255` 未知；活動等級為 `0–4`，其中 `4` 為撞擊。
- 手機警示通知開關、事件記錄分類、管理器支援時補取歷史事件。
- 在設定中取消 ESP-NOW 面罩配對；重新加入需要管理器開啟實體配對視窗。
- 管理器蜂鳴器開關、黃／橘／紅燈提示、1–10 秒長度與三檔輸出；相容韌體另提供 700–6000 Hz 大聲音調及 25%／50% PWM 比較。

App 使用 **Bluetooth Classic SPP** 連接 ESP32 管理器；面罩與管理器之間使用 ESP-NOW。手機不直接解析 ESP-NOW 二進位封包，也不需要與管理器連到同一個 Wi-Fi。

## 建置與執行

準備 Flutter stable（內含 Dart **3.11.1 或更新的相容版本**）、Android SDK、JDK 17 與已啟用 USB 偵錯的 Android 手機。建議使用與原開發環境相容的 Flutter 版本，保留 `pubspec.lock`。

```sh
git clone https://github.com/Ray0516/mask-esp-now-protocol.git
cd mask-esp-now-protocol/phone_app
flutter pub get
flutter run
```

`flutter pub get` 會建立本機 Flutter 設定；若 Android SDK 不在預設位置，請以 `flutter config --android-sdk <你的SDK路徑>` 設定，再執行 `flutter doctor` 檢查環境。

產生 APK：

```sh
flutter build apk --release
```

產物：`build/app/outputs/flutter-apk/app-release.apk`。目前 release 設定使用開發用 debug 簽章；正式上架前應自行設定 release 簽章，私鑰不可提交。自行建置的簽章可能與既有安裝不同，請先保存需要的資料，不要直接解除安裝。

需要檢查程式時可執行：

```sh
flutter analyze
flutter test
```

此開源整理沒有重新執行測試或實機驗證；上次版本建置與安裝結果不代表其他環境已驗證。

## 連接管理器

1. 在 Android 系統藍牙設定中與 ESP32 管理器配對。
2. 開啟 App，允許「附近的裝置」權限，在設定中選擇已配對的管理器。
3. 連線後接收 UTF-8 JSON Lines；SPP UUID 為標準的 `00001101-0000-1000-8000-00805F9B34FB`。
4. 若要手機通知，另外允許通知權限。功能取決於管理器韌體回覆的能力欄位。

這個儲存庫的 `manager_receiver.ino` 是序列埠協議範例，**沒有提供 App 所需的完整 SPP 服務**。App 原始碼可獨立建置；要取得即時資料，需搭配相容的 Vita Air 管理器韌體或自行實作下列介面。

## 原始碼與 UI

| 路徑 | 內容 |
|---|---|
| `lib/main.dart` | App 入口、主題、三個頁面、面罩資料模型、SPP 控制及設定 |
| `lib/app_icons.dart` | Flutter 向量圖示繪製 |
| `lib/event_journal.dart` | 事件模型、去重與儲存協調 |
| `lib/event_journal_page.dart` | 事件記錄 UI 與篩選 |
| `lib/app_notifications.dart` | 手機通知介面 |
| `android/app/src/main/kotlin/…/MainActivity.kt` | Android SPP、指令驗證、通知、壓縮儲存 |
| `android/app/src/main/res/` | App 圖示、通知圖示與啟動畫面 |
| `assets/vita_air_app_icon.png` | App 圖示原始資源 |
| `test/` | 隨原始碼附上的既有測試 |
| `docs/` | UI 說明與 App／管理器介面 |
| `AGENTS.md` | 給 AI 開發工具閱讀的架構、限制與修改規則 |

UI 採白色背景、深灰／黑色文字及控制項，保留綠／黃／橘／紅等狀態色。實際 UI 由 Flutter 程式繪製，不依賴設計稿截圖。詳見 [UI 結構](docs/ui.md) 與 [連線介面](docs/app-interface.md)。

## 資料保存與限制

事件最多保存最近 2,000 筆，Android 端以 GZIP 壓縮寫入 App 私有儲存。解除安裝或清除 App 資料會刪除記錄。歷史補取只有在管理器提供相關功能時才可使用；不保證補回所有中斷期間的事件。

超過五秒沒有資料會顯示「可能斷連」提示，手機正式離線門檻為 60 秒；五秒提示不會單獨強制切斷藍牙。這是目前程式的既有行為，若面罩每十秒才上報一次，提示也可能出現在正常上報間隔中。

此版本沒有常駐前景服務，不能保證 App 被系統終止後仍持續收資料或通知。環境讀值與評分是參考顯示，不能當作經認證的安全判定。

公開內容未包含 Wi-Fi／OTA 密碼、簽章金鑰、實際裝置資料、手機截圖、建置快取或本機 SDK 路徑。此公開作業不會更新手機或 ESP32 韌體。

## 授權

[MIT License](LICENSE) 適用於此目錄的專案自有程式及 UI 資源。Flutter、Android、Gradle 與其他相依套件遵循各自授權；此授權不改變儲存庫其他目錄的授權狀態，也不授予 Vita Air 商標權。
