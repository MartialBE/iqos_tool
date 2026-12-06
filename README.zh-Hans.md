# IQ Tool

[English](README.md) | 简体中文 | [繁體中文](README.zh-Hant.md)

[![iOS 26.4+](https://img.shields.io/badge/iOS-26.4%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Latest release](https://img.shields.io/github/v/release/MartialBE/iqos_tool)](https://github.com/MartialBE/iqos_tool/releases)
[![SideStore source](https://img.shields.io/badge/SideStore-source-7B2CBF)](https://raw.githubusercontent.com/MartialBE/iqos_tool/main/apps.json)

IQ Tool 是一款 iOS App，通过低功耗蓝牙连接 IQOS ILUMA 设备。它可以读出固件会回应的信息——型号、
序号、固件版本、电量、终身计数、锁定状态——并把终身计数换算成每台设备的用量账本：支数、口数、
加热时间与花费，附带统计、可分享的报表图片，以及可选的健康锁定。仅用于教育与研究。

> **本仓库是 fork。** 上游是
> [`jonas7414/iqos_tool_ios_app`](https://github.com/jonas7414/iqos_tool_ios_app)，本 fork 以
> [`MartialBE/iqos_tool`](https://github.com/MartialBE/iqos_tool) 维护，重做了界面、用量账本、
> 后台读取路径与蓝牙客户端。Release 与 SideStore 源都从本仓库发布；fork 特有的问题请提到这里，
> 不要提到上游。

> 本项目与 Philip Morris International 无关，未受其授权、背书或赞助。IQOS 及相关名称、商标与
> 权利均归 Philip Morris International 与其权利人所有。

## 截图

<table>
  <tr>
    <td><img src="docs/screenshots/zh-Hans/devices.png" width="330" alt="设备列表"></td>
    <td><img src="docs/screenshots/zh-Hans/device.png" width="330" alt="设备详情"></td>
  </tr>
  <tr>
    <td>已配对设备：电量、今天用了多少，以及正在运行的健康锁定。</td>
    <td>设备详情：读取结果、可用的设置、锁定状态与终身计数。</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/zh-Hans/stats.png" width="330" alt="统计"></td>
    <td><img src="docs/screenshots/zh-Hans/report.png" width="330" alt="报表"></td>
  </tr>
  <tr>
    <td>三台设备的一个月：合计、每天一根分段柱、与上期的比较、提前解除的次数。</td>
    <td>报表卡片，渲染成一张图片交给分享面板。</td>
  </tr>
</table>

## 功能

### 设备

- 扫描、配对多台设备，每台都可以自己命名。
- 每台一张卡片：电量、型号、序号、是否可连，以及今天的用量。
- 设备自身的终身计数，与「配对后本 App 观察到的那部分增长」分开显示。
- 设备拿远后卡片直接显示不可连，数字停在上一次读取结果，重连按递增间隔退避，而不是收到广播就重试。

### 用量账本

设备只回报终身计数，不保存每天的历史，所以账本由相邻两次读取相减得出：

- 每次成功读取都是一条带真实时间的观察记录，按时间倒序列在 **记录明细** 里。
- 增长量记到观察时刻所在的小时，再合计成日、周、月、年。
- 支数、口数与加热秒数一定记录；金额要设定每包价格之后才开始记，更早的日子可按需重新计价。
- 计数变小说明设备被重置，这时重建基准，而不是记成负数的日子。

### 统计

- 周期：日、周、月、年、自定义区间或全部记录；指标可切换为支数、口数、加热时间或金额，并给出与上一周期的对比。
- 分段柱状图，每台设备一种颜色，按住可读出某一天的数字。
- 小时与星期的热力图，另有节奏卡片：连续天数、最多的一天、第一支与最后一支、平均每支口数、健康锁定被提前解除的次数。
- 设备选择器，统计可以只算一台，也可以算全部。

### 报表

- 周、月、年三种周期，渲染成一张手机屏幕宽度的图片：主数字、与上期相比的结论、每天的格子、花费、各设备占比，以及健康锁定的规则。
- 按当前的浅色或深色外观渲染，通过系统分享面板分享。

### 健康锁定

- 可选。某次读取发现多了一支之后，App 锁住设备，等设定的时间过去再解锁。
- 锁定期间，锁定屏幕与灵动岛以实时活动显示当前持有的全部锁定，并在可以拿起设备时发出通知。
- 锁定时长有上限，可以手动提前解除，已经过期的锁定不会事后再套用。提前解除会记入日志与统计。

### 后台读取

- 后台刷新由 iOS 决定。App 为每台设备登记一个待连请求，`bluetooth-central` 会在设备变为可连时唤醒它——那是唯一能读出计数的时机；另有一个机会性的 `BGAppRefreshTask` 作为备用。后台刷新可按设备关闭。
- 两者都不是定时器，从多任务界面强制关闭 App 后都会失效；只有前台是按固定间隔读取。
- IQOS 未被拿起或按键时会关闭射频。App 在前台扫描已知设备，一收到广播就连上去，读完释放链路。

### 设置

只显示当前型号确实回应得上的控制项。在 ILUMA i ONE 上是这四项：

| 控制项 | 作用 |
| --- | --- |
| 指示灯 | 状态灯亮度，0–100 %，5 % 一档 |
| Auto Start | 插入烟弹后自动开始加热 |
| FlexPuff | FlexPuff 烟弹的额外口数 |
| 设备锁定 | 锁住加热，直到再次解锁 |

每次写入都会验证：先读 type-0 的判定，再读回值本身，被拒绝就照实报告，而不是让开关看起来拨动了。设备连不上时的写入会排队，下次连上后套用。

### 备份与日志

- 账本、已配对设备与设置可导出为一个 JSON 文件，在另一支手机上导入，可合并或替换。
- 打开调试日志后可以把诊断信息导出成文本文件；日志跨启动保留，隔天再查「一直连不上」的现场也来得及。

## 兼容性

| | ILUMA i ONE | 其他 ILUMA i | ILUMA / ILUMA PRIME |
| --- | --- | --- | --- |
| 电量、状态、诊断、终身计数 | 支持 | 支持 | 支持 |
| 指示灯亮度 | 支持 | 支持 | 支持 |
| 设备锁定 | 支持 | 支持 | 支持 |
| Auto Start | 支持 | 支持 | — |
| FlexPuff | 支持 | 支持 | — |

**只有 ILUMA i ONE 在实机上验证过**，其余型号走同一套协议，读写属于尽力而为。「支持」表示该寄存器在实机上有回应。Smart Gesture、Pause Mode、FlexBattery、震动区块与 Find My IQOS 都能被客户端解析，但没有做成控制项，因为 ILUMA i ONE 会拒绝它们（`C9/0x93`、`C9/0x8C`、`C9/0x94`、`C9/0x13`、`C0/0x89` 回应拒绝码 2 或 259）。寄存器表、拒绝码与帧格式见 [`PROTOCOL.md`](PROTOCOL.md)。

目前只有 iPhone 版，没有 Android 或网页客户端。

## 系统需求

- 已开启蓝牙的 iPhone，系统 **iOS 26.4 或更新**
- 附近有一台受支持的 IQOS 设备
- 侧载安装需要 [SideStore](https://sidestore.io) 或 AltStore，或自备 Xcode（iOS SDK ≥ 26.4）自行构建

App 会请求蓝牙权限、后台蓝牙模式、通知权限（健康锁定用）与实时活动。

## 安装

### SideStore 源

```text
https://raw.githubusercontent.com/MartialBE/iqos_tool/main/apps.json
```

把该地址加为源，SideStore 会下载未签名的 IPA 并用你自己的 Apple ID 签名。当前版本：**v2.5.6（build 33）**。

### 手动安装

1. 打开 [Releases 页面](https://github.com/MartialBE/iqos_tool/releases)。
2. 下载 `.ipa` 文件。
3. 在 SideStore 或 AltStore 中导入并让它签名。

### 越狱设备

`./packaging/build_local.sh` 还会产出可交给 Sileo 或 Zebra 的 `.ipk`：默认 rootless 装到 `/var/jb/`，`IPK_ROOTFUL=1` 则为 rootful。CI 只发布 `.ipa`。

### 从源码构建

完整说明见 [`BUILD.md`](BUILD.md)，简要版：

```bash
git clone https://github.com/MartialBE/iqos_tool.git
cd iqos_tool
open iqos_tool.xcodeproj

# 用模拟器 SDK 做编译检查
xcodebuild build-for-testing -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator'

# 未签名的真机构建，CI 打包成 IPA 的就是这一份
xcodebuild -project iqos_tool.xcodeproj -scheme iqos_tool -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## 已知限制

1. **只验证了一种型号。** ILUMA i ONE 在实机上被读取、上锁、解锁与写入过，其他型号属于尽力而为。
2. **小工具显示 0。** 扩展随 App 一起打包，但它读的那份快照文件目前没有任何地方去写。健康锁定的实时活动是另一套机制，可以正常工作。
3. **侧载版本没有 App Group。** SideStore 重新签名用的描述档不含 `group.iqos-tool.iqos-tool`，所有存储都退回 App 自己的 defaults。数据仍然保存，只是无法与扩展共享；App 只记一次日志。
4. **被别的 App 用掉的量记到下一次读取。** 设备不保存每支烟弹的时间，其他 App 或电脑占着蓝牙链路时用掉的量，会落在下一次观察上。
5. **后台读取受 iOS 限制。** 待连请求与 `BGAppRefreshTask` 都只是机会，不是保证，也都不敌强制关闭。
6. **健康锁定要靠通知才准时。** 锁定只能在 App 还连得到设备时解开，排定的通知是让 App 及时被打开的那一步。拒绝通知权限，锁定就会等到下次连上。
7. **「使用天数」不采信。** 固件对该字段的回报不一致，统计一律从计数推算。

## 开发

- 六层，单向依赖：transport → codec → device actor → services → domain → SwiftUI。界面层不碰 `CoreBluetooth`，`Domain/` 不碰单例。
- 没有第三方依赖：只用 Foundation、CoreBluetooth、WidgetKit 与 SwiftUI。
- 只用 XCTest。单元测试挂在 App scheme 上，需要已安装的 iOS ≥ 26.4 模拟器：

  ```bash
  xcodebuild test -project iqos_tool.xcodeproj -scheme iqos_tool \
    -destination 'platform=iOS Simulator,name=iPhone 17' \
    -only-testing:iqos_toolTests
  ```

- [`BUILD.md`](BUILD.md) 讲打包、版本号与排错；[`PROTOCOL.md`](PROTOCOL.md) 是逆向出来的 BLE 参考，改动 `IQOSClient/` 时同步更新。

```text
.
├── iqos_tool/
│   ├── App/             # 合规确认、分页外壳
│   ├── IQOSClient/      # 传输、帧编解码、寄存器表、模型
│   ├── Domain/          # 账本、查询、周期、重试排程、备份
│   ├── Services/        # 设备管理器、各类存储、健康锁定、后台刷新
│   ├── Features/        # 设备、统计、报表、设置
│   ├── Design/          # 卡片外观与设计 token
│   └── {en,zh-Hans,zh-Hant}.lproj/
├── Shared/              # 合计与金额格式化，与扩展共用
├── iqos_tool_widget/    # 用量小工具与健康锁定实时活动
├── iqos_toolTests/      # 单元测试
├── iqos_toolUITests/
└── packaging/           # .ipa / .ipk 打包脚本
```

## 致谢

- [`jonas7414/iqos_tool_ios_app`](https://github.com/jonas7414/iqos_tool_ios_app)：本仓库所 fork 的上游 iOS App
- [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli)：协议研究的最初来源
- [`hauntedfail/iqos`](https://github.com/hauntedfail/iqos)

## 免责声明

IQ Tool 仅提供教育与研究用途。App 内含首次启动的合规确认，不意图提供给当地法律禁止的地区或情境使用；使用者需自行遵守所在地法律与设备使用条款。IQOS、设备名称、商标与相关知识产权均归 Philip Morris International 与其权利人所有。

## 授权

本仓库与上游仓库都没有附授权文件，因此默认不授予任何授权，权利归各作者所有。本项目的协议行为来自上面列出的 GPL 授权上游项目，重新散布时可能带有相应义务。若要分发修改版，请先与上游沟通。
