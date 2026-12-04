# IQ Tool

[English](README.md) | 繁體中文

<div align="center">

[![Swift](https://img.shields.io/badge/Swift-5-orange?style=for-the-badge&logo=swift&logoColor=white)](https://www.swift.org/)
[![Platform](https://img.shields.io/badge/Platform-iOS-black?style=for-the-badge&logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Bluetooth](https://img.shields.io/badge/Bluetooth-CoreBluetooth-0082FC?style=for-the-badge&logo=bluetooth&logoColor=white)](https://developer.apple.com/documentation/corebluetooth)
[![SideStore](https://img.shields.io/badge/SideStore-Source-7B2CBF?style=for-the-badge&logo=ios&logoColor=white)](https://raw.githubusercontent.com/jonas7414/iqos_tool_ios_app/main/apps.json)

</div>

IQ Tool 是一款 iOS 工具 App，僅供教育與研究用途。它可以透過藍牙連線到支援的 IQOS 系列裝置，查看裝置資訊、追蹤使用紀錄，並執行支援的控制功能。

此 App 源自並參考 [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli) 的裝置控制研究，再重新實作成適合 iPhone 使用的介面。

> 本專案與 Philip Morris International 無關，未受其授權、背書或贊助。IQOS 與相關商標、名稱及權利歸 Philip Morris International 與其權利人所有。

## 功能

- 掃描附近裝置並連線到已知裝置，可同時連線多台，並可自行為每台命名。
- 在裝置詳情與統計頁可看到裝置自身的終身累計：出廠以來的支數、口數與加熱時數。
- 顯示裝置名稱、型號、連線狀態、電量、訊號強度、序號、韌體、產品編號與溫度。
- 讀取韌體版本、產品編號、總使用次數、使用天數與電壓等診斷資訊。
- 以「每台裝置 × 小時」為單位記錄使用量：支數、口數、加熱時間與花費，並可彙總為日、週、年。
- 統計頁可切換彙總維度與指標（支數 / 口數 / 加熱時間 / 金額），並提供熱力圖、柱狀圖、趨勢線、平均每支口數與日均加熱時間。
- 可為週、月、年產生報表，並匯出成一張可分享的圖片：寬度對齊手機、跟隨目前的淺色或深色外觀，內容是一個大數字、一句結論、每天的格子、代價，以及開啟健康鎖時的規則。
- 圖表可用手指讀取：提示框跟著手指移動，放開後數字留在下方；選了多台裝置時每根柱子會分段著色。
- 可進入記錄明細，逐筆查看 App 實際讀取的時間。
- 開啟 App 時可自動搜尋已知裝置，並在連線後自動更新資料。
- 可自訂資料更新間隔、背景更新、背景掃描與自動搜尋。
- 可設定健康鎖定：偵測到新增一支後，裝置會持續上鎖直到鎖定時間結束。
- 開啟 App 時會依設定間隔持續讀取已知裝置；日誌會保存下來，重開 App 仍可看到先前發生什麼事。
- 可將使用紀錄、已配對裝置與設定匯出成一個 JSON 檔，並在另一台手機匯入 —— 可合併到現有資料，或直接取代。
- 支援裝置控制：
  - 指示燈亮度
  - Battery Mode：Performance / Eco
  - Pause Mode
  - FlexPuff
  - Auto Start
  - Smart Gesture
  - 震動設定
  - 上鎖 / 解鎖
  - 尋找裝置
- 可切換淺色、深色或跟隨系統外觀。
- 可開啟或關閉除錯紀錄，並將診斷資訊匯出成一個文字檔。
- 內建繁體中文與英文介面。

## 安裝

### SideStore Source

在 SideStore 加入以下 source URL：

```text
https://raw.githubusercontent.com/jonas7414/iqos_tool_ios_app/main/apps.json
```

目前 release 版 IPA 指向：

```text
https://github.com/jonas7414/iqos_tool_ios_app/releases/download/v1.0.4/iqos_tool-v1.0.4.ipa
```

SideStore 會下載 unsigned IPA，並使用你設定的 Apple ID 重新簽名後安裝。

### 手動安裝 IPA

1. 打開 GitHub Release 頁面。
2. 下載 `.ipa` 檔案。
3. 打開 SideStore。
4. 匯入下載的 IPA。

## 相容性說明

功能是否可用取決於連線裝置型號與韌體版本。有些控制功能僅在較新的 ILUMA i 系列裝置上可用。

| 功能               | 可用性             |
| ------------------ | ------------------ |
| 電量與狀態         | 支援裝置           |
| 診斷資料與使用計數 | 支援裝置           |
| 指示燈亮度         | 支援裝置           |
| 尋找裝置           | 支援裝置           |
| 上鎖 / 解鎖        | 支援裝置           |
| FlexPuff           | 部分型號           |
| Battery Mode       | 部分型號           |
| Auto Start         | 部分型號           |
| Smart Gesture      | 部分型號           |
| 桌面小工具         | 此版本未隨 App 打包 |

## 小工具狀態

小工具擴充功能仍在專案中，但已不再打包進 App。側載版本重新簽名時所用的描述檔不包含 App Group，App 與擴充功能因此無法共用快照檔，小工具才會一直顯示 0。要重新啟用，需要帶有 `group.iqos-tool.iqos-tool` 的描述檔。

## 背景行為

是否真的能在背景更新或維持掛起連線，由 iOS 決定；App 只負責提出請求並處理系統給的結果。裝置連不上時所寫入的設定會排入佇列，等下次連線時套用；讀取失敗時數值維持上一次的結果，不會變成 0。

## 支援版本

| 版本   | 最低 iOS 版本 | Build SDK | 狀態 |
| ------ | ------------- | --------- | ---- |
| v2.2.0 | iOS 26.4      | iOS 26.4  | 支援 |
| v2.1.0 | iOS 26.4      | iOS 26.4  | 支援 |
| v2.0.0 | iOS 26.4      | iOS 26.4  | 支援 |
| v1.0.4 | iOS 26.4      | iOS 26.4  | 支援 |

## 已知問題

1. 使用天數顯示數量目前可能不正確，後續版本會再修正診斷資料解析與顯示邏輯。
2. 健康鎖定只能在 App 連得到裝置時解鎖。排定的通知就是提醒你開 App 的機制；若拒絕通知權限，鎖定會等到你下次連線才解除。
3. 新增支數是從裝置的終身計數推算，因此在其他 App 或電腦佔用連線期間發生的使用量，會記到之後第一次讀取的時間點。
4. 背景讀取受 iOS 限制。App 只爭取兩件事：每台裝置一組掛起連線（在 `bluetooth-central` 背景模式下，裝置變得可連線時 iOS 會喚醒 App，這時才能讀），以及一次機會性的 `BGAppRefreshTask`。兩者都不是定時器，且從多工列強制關閉 App 後都會失效；只有前景才會依間隔持續讀取。

## 系統需求

- 已開啟藍牙的 iPhone
- SideStore，或用於本機開發的 Xcode
- 附近有支援的裝置
- iOS 26.4 或更新版本

此 App 使用以下系統能力：

- Bluetooth access
- Background Bluetooth mode

## 開發

打開專案：

```bash
open iqos_tool.xcodeproj
```

建立 simulator 測試 build：

```bash
xcodebuild build-for-testing \
  -project iqos_tool.xcodeproj \
  -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator'
```

建立 unsigned iPhoneOS app 以便包成 IPA：

```bash
xcodebuild \
  -project iqos_tool.xcodeproj \
  -scheme iqos_tool \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## 專案結構

```text
.
├── apps.json
├── iqos_tool.xcodeproj
├── iqos_tool/
│   ├── ContentView.swift
│   ├── TodayUsageStore.swift
│   ├── iqos_toolApp.swift
│   ├── IQOSClient/
│   ├── en.lproj/
│   └── zh-Hant.lproj/
├── iqos_tool_widget/
│   ├── iqos_tool_widget.swift
│   ├── en.lproj/
│   └── zh-Hant.lproj/
├── iqos_toolTests/
└── iqos_toolUITests/
```

## 上游來源

本專案源自並參考以下專案的研究與 protocol 行為：

- [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli)
- [`hauntedfail/iqos`](https://github.com/hauntedfail/iqos)

## 法律與安全聲明

IQ Tool 僅供教育與研究用途。

App 內包含首次啟動合規確認。本 App 不意圖提供給當地法律禁止的地區或情境使用。使用者需自行遵守所在地法律與裝置使用條款。

IQOS、裝置名稱、商標與相關智慧財產權均歸 Philip Morris International 與其權利人所有。

## 授權

散布 binary 或修改版本前，請先確認上游專案授權。本專案參考 GPL 授權上游專案的 protocol 行為，因此重新散布時可能有相應授權義務。
