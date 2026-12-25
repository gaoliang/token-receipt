# Token 小票 · Token Receipt

A native macOS menu bar printer for ChatGPT, Antigravity and Vercel Token Pass. Track remaining allowances and optionally break down local Codex and DeepSeek Harness (dsh) usage by agent, model or gateway. Available in English and Simplified Chinese.

打开菜单栏笑脸，一张热敏小票看清各订阅还剩多少、何时重置、读数有多新。勾选 Codex 和 dsh，查看今天这台 Mac 上各工具、模型和服务商的 Token 记录。点小票复制图片，抓住纸角下拉撕票。

[产品官网 · Website](https://receipt.gaoliang.me/) · [安装](#install) · [第一次使用](#first-receipt) · [更新](#update) · [使用手册](Docs/Plans.md) · [版本记录](https://github.com/gaoliang/token-receipt/releases) · [反馈 / Issues](https://github.com/gaoliang/token-receipt/issues/new)

<a id="install"></a>
## 安装 · Install

**macOS 13 或更高版本**，支持 Apple Silicon 和 Intel。安装时需要 [Node.js 20+](https://nodejs.org/en/download)。打开「终端」运行 `node -v`，确认显示 `v20` 或更高版本的版本号，再粘贴这一行。

```sh
npx --yes --registry=https://registry.npmjs.org/ @gaoliangim/token-receipt@latest
```

安装器会校验发布签名及包内归档，将应用放到 `~/Applications/Token Receipt.app`，然后自动打开。默认安装预编译通用版，无需 Xcode 或 sudo。日常使用不需要保持终端打开。

**找不到应用？** Token 小票常驻菜单栏，点屏幕右上角的小票笑脸。图标被刘海或其他菜单项挡住时，用 Spotlight 搜索 `Token Receipt` 打开面板，也可运行 `open "$HOME/Applications/Token Receipt.app"`。

<details>
<summary>安装方式、源码编译和签名说明</summary>

npm 包包含通用版、源码和独立的 Ed25519 签名清单。通用版使用 ad-hoc 签名，未经 Apple 公证，部分系统策略可能阻止运行。已验证的通用版无法启动并成功回滚时，安装器会尝试编译包内源码。签名校验失败会停止安装。要始终使用源码版，可在安装命令末尾加 `--build`，需要带 Swift 5.9+ 的命令行工具。详见[安装与恢复](Docs/Release.md#安装和恢复)。

</details>

**English** · On macOS 13+ with Node.js 20+, run the command above. The installer verifies the signed manifest and the bundled archives, installs the Universal app into `~/Applications` and launches it. The app is ad-hoc signed and has no Apple notarization. Local builds require Swift 5.9+ and the macOS Command Line Tools.

<a id="first-receipt"></a>
## 第一次使用 · Your first receipt

1. 点引导票上的来源，或按橙色 **接入** 键打开「数据与图表」。可以只接入一个来源，也能勾选多个。普通启动不会加载演示数据。
2. **看剩余额度**，在「订阅额度」里点接入。ChatGPT 复用 Codex 登录，Antigravity 按提示安装或登录官方 agy，Vercel Token Pass 粘贴 AI Gateway 密钥。
3. **看今日用量**，在「Agent 与模型」单独开启 Codex 或 dsh。要看每个模型用了多少，打开「按模型展开」。只想看本机会话时，可以跳过订阅。
4. 点「完成」看汇总小票。点齿轮或按 `⌘,` 回到设置。右键点小票或菜单栏图标可切换单项余额与汇总视图。

点小票或按 `⌘C` 复制图片。抓住纸角往下拉，松手撕票，默认复制并保存到「下载」。可在「外观与打印」修改撕票动作。按 `Esc` 收起，`⌘Q` 退出。

Press **Connect** to select plans. Opt into Codex or dsh under **Agents & Models** to print today's local totals and model details. Use the gear or `⌘,` for settings. Click to copy, pull down to tear. Right-click to switch between Overview and individual plans.

| 订阅额度和账户近七日趋势 | Agent、模型、网关与今日分时 |
| --- | --- |
| [![ChatGPT Pro、Antigravity 和 Vercel Token Pass 示例](Site/assets/week-zh.webp)](Site/assets/week-zh.webp) | [![Codex 和 dsh 的模型用量示例](Site/assets/rich-zh.webp)](Site/assets/rich-zh.webp) |

以上均为演示数据。左边显示账户余额和可用的账户统计，右边是这台 Mac 上的用量。两张票的数字不应相加。[查看首次接入引导](Showcase/FirstRun.png)。

<a id="update"></a>
## 更新 · Updates

**从 0.0.4 升级**，点齿轮菜单中的「检查更新」，等检查完再选「安装 v0.0.5」。若应用已自动升级，可在「通用」里确认版本。

**从 0.0.5 起**，默认每天检查一次，有新版时菜单栏显示橙色下载箭头。点开小票，再点机身上方的 **更新到新版本并重启** 按钮。右键菜单和设置窗口顶部也可更新。打表期间请先结束本趟。

- 在「小票设置 → 通用 → 版本与更新」可手动检查、关闭每日检查，或开启「空闲时自动安装并重启」。自动安装会等待小票、设置等窗口关闭。
- 用终端更新时，先退出应用，再运行上面的安装命令。0.0.1、0.0.2 用户也可以这样升级。
- 需要帮助时点机身的 **？** 回到本项目。在「通用 → 说明与反馈」可直接打开[版本记录](https://github.com/gaoliang/token-receipt/releases)或[提交问题](https://github.com/gaoliang/token-receipt/issues/new)。请附 macOS 和应用版本、复现步骤及预期结果，隐去密钥和个人信息。

From 0.0.5, daily checks show an orange download arrow in the menu bar. Open the receipt and click **Update & restart**, or check manually in **Settings → General**. Automatic installation when idle is optional. To upgrade from Terminal, quit the app and rerun the install command.

## 怎么看这张票 · Reading the receipt

「数据与图表」把接入、显示和图表放在一起。小票用两条反白标题区分**订阅额度**和 **Agent 与模型**。前者看还剩多少，后者看这台 Mac 今天用了多少 Token。只列出当前数据支持的图表。

| 栏目 | 默认展示 | 可选图表 |
| --- | --- | --- |
| 订阅额度 | 各项余额、重置时间、剩余进度。Antigravity 按模型组分别显示 | 各订阅的进度条可独立关闭。Codex 账户有日统计时可开启七日图 |
| Agent 用量 | 开启 Codex 或 dsh 的会话统计后显示今日合计和各工具小计 | 分别开启 Codex、dsh 的小时图。多个工具有读数时可看占比 |
| 按模型展开 | 默认关闭。默认按 Agent 分组，模型缩进显示在工具下面 | 按 Agent、模型或网关分组，查看组内占比和每项的小时图 |

账户和会话数据可能重叠，分别显示。模型明细与 Agent 小计来自同一批会话。网关名称无法确认具体请求是否消耗了 Token Pass。隐藏栏目保留接入，断开订阅或关闭工具开关才会停止读取。

[小票设置](Showcase/Settings.png) · [订阅与会话合票](Showcase/Combined.png) · [同一张小票按 Agent 和网关查看](Showcase/Grouping.png) · [数据来源、压缩日志与统计边界](Docs/Plans.md#agent-与模型)

| Plans · 订阅 | Connect · 接入方式 | Receipt · 票面 |
| --- | --- | --- |
| ChatGPT | Sign in to the Codex app or CLI · 优先识别桌面 App | Limits, resets, optional credits and daily usage · 额度、重置时间、点数和可选账户日统计 |
| Antigravity | Connect with `agy` 1.5.22+ · 点「接入」读一次额度，未安装时按提示安装，需要验证时用 Google 登录，之后手动刷新 | One bar per active window in each model group · 按模型组分列，每个有效窗口单独显示进度与重置时间 |
| Vercel Token Pass | Enter an AI Gateway key or launch with `AI_GATEWAY_API_KEY` · 安全输入框支持 ⌘V 粘贴 | Pass allowance and optional 5h window · 月度余额与适用的五小时窗口 |

### Trip meter · 订阅打表

接入订阅后按机身右侧黄牌，点琥珀屏展开抽屉，填入任务名，点「结束打票」。行程票按订阅列出开始和结束时同一窗口的剩余额度。Antigravity 按模型组和周期分别对照。Codex 两次都提供当日统计时，还会显示账户 Token 增量。同期其他活动也可能计入，数据可能延迟。撕下行程票或按橙键返回原票。

Press the yellow flag to start. Click the amber display to name the trip, then **Finish and print**. Each plan shows its opening and closing allowances. A Codex token delta appears when comparable daily totals are available. Readings may lag and include concurrent activity. Tear the ticket or press the orange key to return.

### Thermal printer · 原生蓝牙热敏打印（X6 / X6h / Cat）

通过 macOS 原生 CoreBluetooth 直连 X6、X6h 及兼容的 58mm Cat 系列热敏打印机（384 点宽，203 dpi，服务 `AE30`/`AF30`）。右键菜单或「小票设置 → 外观与打印 → 热敏打印机 (X6)」可搜索设备、选择淡 / 标准 / 浓三档浓度、开启「撕票时同时用 X6 打印」或测试走纸。打印直接使用纯油墨 384px 栅格与混合 Atkinson 抖动，不含虚拟纸纹与阴影。蓝牙仅在显式操作时按需初始化，启动与演示模式不会弹窗请求权限。

Connect directly via native CoreBluetooth to X6, X6h, and compatible 58mm Cat thermal printers (384 dots, 203 dpi, `AE30`/`AF30`). Use the menu or **Settings → Printing → Thermal Printer (X6)** to pick a printer, choose Light/Normal/Dark density, enable print-on-tear, or test paper feed. Receipts are rasterized from pure ink using hybrid Atkinson dithering without paper grain or shadows. CoreBluetooth is initialized lazily only when requested.

**Privacy · 隐私**  Plan connections never open session logs. Enabling a local agent reads its session files on this Mac to extract usage metadata. No prompts or responses are saved or uploaded. The app does not read browser cookies. A manually entered Gateway key lasts for the current connection only. JSON imports stay local and are marked as snapshots. You can import [CodexBar usage reports](Docs/Plans.md#导入快照) for Codex and Antigravity. Exported images can include balances and account activity. Review them before sharing.

不同订阅独立刷新、缓存和显示额度。点纸上的失败行可单独恢复该项。Codex 和 Vercel 支持低额度提醒，仅适用于有明确比例的窗口。未提供的数据用横线表示。查看[数据来源与字段说明](Docs/Plans.md)、[产品方案](Docs/UsageHistory.md)、[本机验收记录](Docs/Acceptance.md)和[发行流程](Docs/Release.md)。

## Try it locally · 本地试打

```sh
swift run TokenReceipt --show
swift run TokenReceipt --demo --show
swift run TokenReceipt --demo --plan codex --language en --show
swift run TokenReceipt --demo --plan antigravity --language zh-Hans --show
swift run TokenReceipt --demo --plan vercel --show
```

Click the receipt or press ⌘C to copy. Pull down and release to tear. The default action copies the PNG and saves it to Downloads. Change the action in Settings. The video below uses the demo ledger to illustrate simulated fares and spending graphs.

[观看 16 秒计价演示](Showcase/Token-Receipt.mp4) · [日常票与计价器总览](Showcase/Token-Receipt.png)

### 模拟账本（仅显式演示）

演示使用独立偏好，启动方式为 `--demo` 或 `--scenario`。[三张独立样票](Showcase/Plans.png)展示了单个订阅的详细窗口。

- 点菜单栏笑脸展开或收起。右键或齿轮打开同一份菜单。橙键补打，刷新键重新读账。
- 点纸面或按 ⌘C 复制图片。抓住纸角左右摇晃，向下拉过 30 pt 后松开即可撕票。默认会把 PNG 复制到剪贴板并存入下载文件夹，可在「撕票后」修改。
- 在「模拟场景」里选「演示一趟」并按机身右侧黄牌。点琥珀屏展开计价器，填入任务名，收起抽屉后从菜单快进 42 分 18 秒。点「结束打票」得到一张 $3.27 的行程票。撕下后回到日常票。
- Esc 收起面板，空格或回车按下橙键，⌘, 打开菜单，⌘Q 退出。关闭面板仍保留行程。打表按同期入账总额做差，包含同期其他任务。

标准演示跟随真实时钟，账单采用 Asia/Shanghai 时区。可用 `--scenario` 指定 `standard`、`threshold`、`midnight`、`no-quota`、`offline` 或 `failure`。指定 `--at` 冻结模拟时钟，`--seed` 固定纸纹。动画始终按实际时间播放。

## 本机构建

```sh
Scripts/build-local.sh
open ".build/local/Token Receipt Dev.app"
```

可选的 `Scripts/install-local.sh` 会在用户的 Applications 目录中创建独立开发版，遇到同名文件就退出。开发版使用单独的标识和偏好域。

## 回归和重新渲染

```sh
Scripts/check.sh                  # 格式、编译、Swift 和 Node 测试
Scripts/check.sh --ui             # 还会打开临时面板，检查 Metal / CPU 和导出
Scripts/test-update-local.sh      # 安装器与归档验证
Scripts/test-npm-update.sh        # 临时 HOME 中实测 npm、应用内更新、交接失败回滚
```

单元测试使用 Swift 6 和 Swift Testing。界面测试需要登录图形会话。测试使用独立剪贴板和临时输出目录。日常手动操作会使用系统剪贴板和下载文件夹。用以下命令重新生成总览和视频，单张样票和中间帧只写入构建目录。

```sh
swift run TokenReceipt --demo --scenario standard \
  --at '2026-12-22T17:02:18+08:00' --seed 42 \
  --render-dir .build/proof --media-dir Showcase
```

省略 `--media-dir` 只生成校样。视觉回归的二维码只包含演示串，开发版日常票没有二维码。音频由代码合成。

## 源码导览

| 目录 | 职责 |
| --- | --- |
| [Localizations](Sources/Localizations) | 语言偏好、系统语言解析与本地化选择 |
| [Plans](Sources/TokenReceipt/Plans) | 官方 CLI、网关、订阅菜单、连接生命周期与额度票排版 |
| [ReceiptCore](Sources/ReceiptCore) | 订阅适配、模拟账本、读数合并、十进制结算、提醒、票面坐标、运动与音频 |
| [Thermal](Sources/Thermal) | 小型 C 数值内核，负责热敏显色、纸面顶点、CPU 光栅化和上齿裁切 |
| [App](Sources/TokenReceipt/App) | AppKit 状态项、面板、菜单、打表恢复和更新调度 |
| [Printer](Sources/TokenReceipt/Printer) | 机身绘制、输入、动画时钟、辅助功能和提示 |
| [Paper](Sources/TokenReceipt/Paper) | 排版、三倍印刷母版、Metal 和 CPU 渲染、PNG 导出与落点定位 |
| [Diagnostics](Sources/TokenReceipt/Diagnostics) | 可复现校样、演示片和真实面板的事件回放 |
| [ReleaseKit](Sources/ReleaseKit) 和 [Distribution](Distribution) | 发行清单验证、归档检查、安装交接和无第三方依赖的命令行安装器 |

运行时使用系统框架。机身、排版、图标、印章、油墨、撕口和动画由代码绘制。空白纸纹由 ImageGen 生成并保存在 [Stock.png](Sources/TokenReceipt/Assets/Stock.png)。

[MIT License](LICENSE)

## 图标 · Icons

订阅、工具与模型标志使用 [Lobe Icons](https://github.com/lobehub/lobe-icons) 的单色路径（`@lobehub/icons-static-svg` 1.107.0，© 2023 LobeHub，[MIT](LICENSE)）。标志仅用于识别数据来源。dsh 使用 DeepSeek 标志，无法识别的模型只显示名称。应用离线渲染，不从第三方下载图标。
