# IQ Tool

[English](README.md) | [简体中文](README.zh-Hans.md) | 繁體中文

[![iOS 26.4+](https://img.shields.io/badge/iOS-26.4%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Latest release](https://img.shields.io/github/v/release/MartialBE/iqos_tool)](https://github.com/MartialBE/iqos_tool/releases)
[![SideStore source](https://img.shields.io/badge/SideStore-source-7B2CBF)](https://raw.githubusercontent.com/MartialBE/iqos_tool/main/apps.json)

IQ Tool 是一款 iOS App，透過低功耗藍牙連線 IQOS ILUMA 裝置。它能讀出韌體會回應的資訊——型號、
序號、韌體版本、電量、終身計數、鎖定狀態——並把終身計數換算成每台裝置的用量帳本：支數、口數、
加熱時間與花費，附上統計、可分享的報表圖片，以及選用的健康鎖定。僅供教育與研究用途。

> **本儲存庫是 fork。** 上游是
> [`jonas7414/iqos_tool_ios_app`](https://github.com/jonas7414/iqos_tool_ios_app)，本 fork 以
> [`MartialBE/iqos_tool`](https://github.com/MartialBE/iqos_tool) 維護，重做了介面、用量帳本、
> 背景下讀取路徑與藍牙用戶端。Release 與 SideStore 來源都從本儲存庫發佈；fork 特有的問題請提到這裡，
> 不要提到上游。

> 本專案與 Philip Morris International 無關，未受其授權、背書或贊助。IQOS 及相關名稱、商標與
> 權利均歸 Philip Morris International 與其權利人所有。

## 螢幕截圖

<table>
  <tr>
    <td><img src="docs/screenshots/zh-Hant/devices.png" width="330" alt="裝置列表"></td>
    <td><img src="docs/screenshots/zh-Hant/device.png" width="330" alt="裝置詳情"></td>
  </tr>
  <tr>
    <td>已配對裝置：電量、今天用了多少，以及正在運作的健康鎖定。</td>
    <td>裝置詳情：讀取結果、可用的設定、鎖定狀態與終身計數。</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/zh-Hant/stats.png" width="330" alt="統計"></td>
    <td><img src="docs/screenshots/zh-Hant/report.png" width="330" alt="報表"></td>
  </tr>
  <tr>
    <td>三台裝置的一個月：合計、每天一根分段長條、與上一期的比較、提前解除的次數。</td>
    <td>報表卡片，算成一張圖片交給分享面板。</td>
  </tr>
</table>

## 功能

### 裝置

- 掃描、配對多台裝置，每台都可以自行命名。
- 每台一張卡片：電量、型號、序號、是否可連，以及今天的用量。
- 裝置本身的終身計數，與「配對後本 App 觀察到的那部分成長」分開顯示。
- 裝置拿遠後卡片直接顯示無法連線，數字停在上一次讀取結果，重連依遞增間隔退避，而不是收到廣播就重試。

### 用量帳本

裝置只回報終身計數，不保存每天的歷史，所以帳本由相鄰兩次讀取相減得出：

- 每次成功讀取都是一筆帶真實時間的觀察記錄，依時間倒序排在 **記錄明細** 裡。
- 成長量記到觀察時刻所屬的小時，再合計成日、週、月、年。
- 支數、口數與加熱秒數一定記錄；金額要設定每包價格之後才開始記，更早的日子可依需求重新計價。
- 計數變小代表裝置被重置，這時重建基準，而不是記成負數的日子。

### 統計

- 週期：日、週、月、年、自訂區間或全部記錄；指標可切換為支數、口數、加熱時間或金額，並給出與上一週期的比較。
- 分段長條圖，每台裝置一種顏色，按住可讀出某一天的數字。
- 小時與星期的熱力圖，另有節奏卡片：連續天數、最多的一天、第一支與最後一支、平均每支口數、健康鎖定被提前解除的次數。
- 裝置選擇器，統計可以只算一台，也可以算全部。

### 報表

- 週、月、年三種週期，算成一張手機螢幕寬度的圖片：主數字、與上一期相比的結論、每天的格子、花費、各裝置占比，以及健康鎖定的規則。
- 依目前的淺色或深色外觀算圖，透過系統分享面板分享。

### 健康鎖定

- 選用功能。某次讀取發現多了一支之後，App 鎖住裝置，等設定的時間過去再解鎖。
- 鎖定期間，鎖定畫面與動態島以即時動態顯示目前持有的全部鎖定，並在可以拿起裝置時發出通知。
- 鎖定時長有上限，可以手動提前解除，已經過期的鎖定不會事後再套用。提前解除會記入記錄與統計。

### 背景下讀取

- 背景下重新整理由 iOS 決定。App 為每台裝置登記一個待連請求，`bluetooth-central` 會在裝置變為可連時喚醒它——那是唯一能讀出計數的時機；另有一個機會性的 `BGAppRefreshTask` 作為備援。背景下重新整理可按裝置關閉。
- 兩者都不是計時器，從多工畫面強制關閉 App 後都會失效；只有前景是依固定間隔讀取。
- IQOS 未被拿起或按下按鍵時會關閉射頻。App 在前景掃描已知裝置，一收到廣播就連上去，讀完釋放連線。

### 設定

只顯示目前型號確實回應得上的控制項。在 ILUMA i ONE 上是這四項：

| 控制項 | 作用 |
| --- | --- |
| 指示燈 | 狀態燈亮度，0–100 %，5 % 一階 |
| Auto Start | 插入菸彈後自動開始加熱 |
| FlexPuff | FlexPuff 菸彈的額外口數 |
| 裝置鎖定 | 鎖住加熱，直到再次解鎖 |

每一次寫入都會驗證：先讀 type-0 的判定，再讀回值本身，被拒絕就照實回報，而不是讓開關看起來撥動了。裝置連不上時的寫入會排隊，下次連上後套用。

### 備份與記錄

- 帳本、已配對裝置與設定可輸出成一個 JSON 檔，在另一支手機匯入，可合併或取代。
- 開啟除錯記錄後可以把診斷資訊輸出成文字檔；記錄會跨啟動保留，隔天再查「一直連不上」的現場也來得及。

## 相容性

| | ILUMA i ONE | 其他 ILUMA i | ILUMA / ILUMA PRIME |
| --- | --- | --- | --- |
| 電量、狀態、診斷、終身計數 | 支援 | 支援 | 支援 |
| 指示燈亮度 | 支援 | 支援 | 支援 |
| 裝置鎖定 | 支援 | 支援 | 支援 |
| Auto Start | 支援 | 支援 | — |
| FlexPuff | 支援 | 支援 | — |

**只有 ILUMA i ONE 在實機上驗證過**，其餘型號走同一套協定，讀寫屬於盡力而為。「支援」表示該暫存器在實機上有回應。Smart Gesture、Pause Mode、FlexBattery、震動區塊與 Find My IQOS 都能被用戶端解析，但沒有做成控制項，因為 ILUMA i ONE 會拒絕它們（`C9/0x93`、`C9/0x8C`、`C9/0x94`、`C9/0x13`、`C0/0x89` 回應拒絕碼 2 或 259）。暫存器表、拒絕碼與影格格式見 [`PROTOCOL.md`](PROTOCOL.md)。

目前只有 iPhone 版，沒有 Android 或網頁用戶端。

## 系統需求

- 已開啟藍牙的 iPhone，系統 **iOS 26.4 或更新**
- 附近有一台受支援的 IQOS 裝置
- 側載安裝需要 [SideStore](https://sidestore.io) 或 AltStore，或自備 Xcode（iOS SDK ≥ 26.4）自行建置

App 會請求藍牙權限、背景下藍牙模式、通知權限（健康鎖定用）與即時動態。

## 安裝

### SideStore 來源

```text
https://raw.githubusercontent.com/MartialBE/iqos_tool/main/apps.json
```

把該位址加為來源，SideStore 會下載未簽章的 IPA 並用你自己的 Apple ID 簽章。目前版本：**v2.5.6（build 33）**。

### 手動安裝

1. 開啟 [Releases 頁面](https://github.com/MartialBE/iqos_tool/releases)。
2. 下載 `.ipa` 檔案。
3. 在 SideStore 或 AltStore 中匯入並讓它簽章。

### 越獄裝置

`./packaging/build_local.sh` 也會產出可交給 Sileo 或 Zebra 的 `.ipk`：預設 rootless 裝到 `/var/jb/`，`IPK_ROOTFUL=1` 則為 rootful。CI 只發佈 `.ipa`。

### 從原始碼建置

完整說明見 [`BUILD.md`](BUILD.md)，簡要版：

```bash
git clone https://github.com/MartialBE/iqos_tool.git
cd iqos_tool
open iqos_tool.xcodeproj

# 用模擬器 SDK 做編譯檢查
xcodebuild build-for-testing -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator'

# 未簽章的真機建置，CI 打包成 IPA 的就是這一份
xcodebuild -project iqos_tool.xcodeproj -scheme iqos_tool -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## 已知限制

1. **只驗證了一種型號。** ILUMA i ONE 在實機上被讀取、上鎖、解鎖與寫入過，其他型號屬於盡力而為。
2. **小工具顯示 0。** 擴充功能隨 App 一起打包，但它讀的那份快照檔目前沒有任何地方去寫。健康鎖定的即時動態是另一套機制，可以正常運作。
3. **側載版本沒有 App Group。** SideStore 重新簽章用的描述檔不含 `group.iqos-tool.iqos-tool`，所有儲存都退回 App 自己的 defaults。資料仍然保存，只是無法與擴充功能共用；App 只記一次記錄。
4. **被別的 App 用掉的量記到下一次讀取。** 裝置不保存每支菸彈的時間，其他 App 或電腦佔著藍牙連線時用掉的量，會落在下一次觀察上。
5. **背景下讀取受 iOS 限制。** 待連請求與 `BGAppRefreshTask` 都只是機會，不是保證，也都不敵強制關閉。
6. **健康鎖定要靠通知才準時。** 鎖定只能在 App 還連得到裝置時解開，排定的通知是讓 App 及時被開啟的那一步。拒絕通知權限，鎖定就會等到下次連上。
7. **「使用天數」不採信。** 韌體對該欄位的回報並不一致，統計一律從計數推算。

## 開發

- 六層，單向相依：transport → codec → device actor → services → domain → SwiftUI。介面層不碰 `CoreBluetooth`，`Domain/` 不碰單例。
- 沒有第三方相依：只用 Foundation、CoreBluetooth、WidgetKit 與 SwiftUI。
- 只用 XCTest。單元測試掛在 App scheme 上，需要已安裝的 iOS ≥ 26.4 模擬器：

  ```bash
  xcodebuild test -project iqos_tool.xcodeproj -scheme iqos_tool \
    -destination 'platform=iOS Simulator,name=iPhone 17' \
    -only-testing:iqos_toolTests
  ```

- [`BUILD.md`](BUILD.md) 講打包、版本號與排錯；[`PROTOCOL.md`](PROTOCOL.md) 是逆向出來的 BLE 參考，改動 `IQOSClient/` 時同步更新。

```text
.
├── iqos_tool/
│   ├── App/             # 合規確認、分頁外殼
│   ├── IQOSClient/      # 傳輸、影格編解碼、暫存器表、模型
│   ├── Domain/          # 帳本、查詢、週期、重試排程、備份
│   ├── Services/        # 裝置管理器、各類儲存、健康鎖定、背景下重新整理
│   ├── Features/        # 裝置、統計、報表、設定
│   ├── Design/          # 卡片外觀與設計 token
│   └── {en,zh-Hans,zh-Hant}.lproj/
├── Shared/              # 合計與金額格式化，與擴充功能共用
├── iqos_tool_widget/    # 用量小工具與健康鎖定即時動態
├── iqos_toolTests/      # 單元測試
├── iqos_toolUITests/
└── packaging/           # .ipa / .ipk 打包腳本
```

## 致謝

- [`jonas7414/iqos_tool_ios_app`](https://github.com/jonas7414/iqos_tool_ios_app)：本儲存庫所 fork 的上游 iOS App
- [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli)：協定研究的最初來源
- [`hauntedfail/iqos`](https://github.com/hauntedfail/iqos)

## 免責聲明

IQ Tool 僅供教育與研究用途。App 內含首次啟動的合規確認，不意圖提供給當地法律禁止的地區或情境使用；使用者需自行遵守所在地法律與裝置使用條款。IQOS、裝置名稱、商標與相關智慧財產權均歸 Philip Morris International 與其權利人所有。

## 授權

本儲存庫與上游儲存庫都沒有附授權檔，因此預設不授予任何授權，權利歸各作者所有。本專案的協定行為來自上面列出的 GPL 授權上游專案，重新散佈時可能帶有相應義務。若要散佈修改版，請先與上游溝通。
