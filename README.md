# Token Receipt · Token 小票

A native macOS menu bar printer for Codex, Antigravity and Vercel Token Pass. See your connected plans on one receipt, check when each limit resets and tear off a PNG. Available in English and Simplified Chinese.

打开菜单栏笑脸，一张热敏小票看清各订阅还剩多少、何时重置、读数有多新。Codex 支持时，还能查看账户最近七天的 Token 用量。点小票复制图片，抓住纸角下拉撕票。

![首启引导和多订阅样票，由 Token Receipt 渲染](Showcase/FirstRun.png)

## Install · 安装

macOS 13+ · Node.js 24.x · Apple silicon & Intel

```sh
npx --yes --registry=https://registry.npmjs.org/ @gaoliangim/token-receipt@latest
```

The npm package includes the universal app, source, installer and signed manifest. The installer verifies both archives locally, installs to `~/Applications/Token Receipt.app` and opens the app. The prebuilt app is ad-hoc signed and has no Apple notarization. If the verified app cannot start, the installer can fall back to the bundled source. Compiling requires Swift 5.9+ and the macOS Command Line Tools. Pass `--build` to always compile.

默认安装预编译通用版，无需 Xcode 或 sudo。安装器会核验包内签名和两份归档，无需另行下载。通用版采用 ad-hoc 签名，未经 Apple 公证，部分 Mac 的安全策略可能阻止启动。已验证的通用版无法启动时，安装器会尝试从随包源码编译。编译需要带 Swift 5.9+ 的命令行工具。想一直使用源码版，可在命令末尾加 `--build`。

Press **Connect** or click a provider on the welcome receipt. Add more via **Settings → Plans**. Select an individual balance for its full breakdown, or **All subscriptions** to return. You can disable daily updates in Settings. In-app upgrades from 0.0.1 and 0.0.2 compile once more.

**首次启动**会印一张引导票。按箭头所指的橙色「接入」键，或直接点纸上的来源。点齿轮 →「订阅与套餐」继续添加。连上第一项即可查看额度，点菜单里的余额展开所有窗口，点「全部订阅合票」返回。清空来源会回到引导。普通启动不加载演示数据。

「语言」支持跟随系统、简体中文或 English。默认每日自动检查更新，可在菜单中关闭或手动检查。0.0.1 和 0.0.2 从应用内升级需再编译一次，后续迁移自动完成。

| Plans · 订阅 | Connect · 接入方式 | Receipt · 票面 |
| --- | --- | --- |
| Codex | Sign in to the Codex app or CLI · 优先识别桌面 App | Limits, resets, optional credits and daily usage · 额度、重置时间、点数和可选账户日统计 |
| Antigravity | Choose Plans → Antigravity to set up `agy` 1.5.22+ · 菜单内引导安装、登录，手动刷新 | Allowances by model group · 按模型组分列额度 |
| Vercel Token Pass | Enter an AI Gateway key or launch with `AI_GATEWAY_API_KEY` · 安全输入框支持 ⌘V 粘贴 | Pass allowance and optional 5h window · 月度余额与适用的五小时窗口 |

### Trip meter · 订阅打表

接入订阅后按机身右侧黄牌，点琥珀屏展开抽屉，填入任务名，点「结束打票」。行程票按订阅列出开始和结束时同一窗口的剩余额度。Codex 两次都提供当日统计时，还会显示账户 Token 增量。同期其他活动也可能计入，数据可能延迟。撕下行程票或按橙键返回原票。

Press the yellow flag to start. Click the amber display to name the trip, then **Finish and print**. Each plan shows its opening and closing allowances. A Codex token delta appears when comparable daily totals are available. Readings may lag and include concurrent activity. Tear the ticket or press the orange key to return.

**Privacy · 隐私**  The app does not read browser cookies or conversation logs. A manually entered Gateway key lasts for the current connection only. JSON imports stay local and are marked as snapshots. You can import [CodexBar usage reports](Docs/Plans.md#导入快照) for Codex and Antigravity. Exported images can include balances and account activity. Review them before sharing.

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
