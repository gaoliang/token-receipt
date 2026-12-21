# 订阅额度与数据来源

小票解决两个问题。现在是哪一个窗口最紧张？它会在本地时间几点恢复？所有进度条都表示**剩余**比例。正文会列出其他窗口，方便同时看到短期限额和整周、整月的约束。

## 同时查看多个订阅

在「订阅与套餐」中依次勾选来源。Antigravity 通过子菜单中的「读取额度」连接。主菜单列出各家的余额或读取状态，点一行即可查看该订阅的小票。再次点击已勾选的 Codex 或 Vercel 可移除它，Antigravity 在其子菜单中移除。选择「模拟账本」会断开全部订阅。

每个提供方同时保留一个连接。换密钥、试用样例或导入同一提供方的快照都会替换该连接。其他提供方的请求、缓存和提醒基线互相独立。后台订阅触发低额度提醒时，菜单会标记来源，下次打开面板时提示，不会替你切换正在查看的小票。重启时恢复真实订阅的标识和显示顺序，样例、快照、余额和手输密钥不写入偏好。Vercel 的安全输入框支持 ⌘A 全选和 ⌘V 粘贴，重启后可点「更换 Vercel 密钥」重新输入。

## 接入

| 来源 | 读取方式 | 指标与边界 |
| --- | --- | --- |
| [Codex](https://developers.openai.com/codex/app-server/) | 优先发现桌面 App 内置的 Codex，也支持单独安装的客户端。启动 `codex app-server`，通过标准输入输出初始化，再请求 `account/rateLimits/read`。不创建会话或模型请求。 | 优先选择 `rateLimitsByLimitId.codex`，回退到 `rateLimits`。显示服务端给出的周期长度、已用百分比、重置时间、个人额度和点数。受限状态优先于百分比。 |
| [Antigravity](https://antigravity.google/docs/cli/commands/usage/) | 通过官方 `agy usage --json` 读取。菜单引导安装 1.5.22 以上版本。如桌面版登录可用，无需再次登录。 | 按模型组保留窗口，区分 [剩余比例和计数](https://antigravity.google/docs/cli/statusline/)。禁用项不参与比较。没有重置时间时不生成倒计时。 |
| [Vercel Token Pass](https://vercel.com/docs/ai-gateway/sdks-and-apis/rest-api#check-credit-balance) | 只向 AI Gateway 发送 `GET /v1/credits`。拒绝重定向，仅使用会话输入或启动环境提供的密钥。 | 只读 `token_pass`。月余额与可选的五小时余额共同限制可用量，取已知余额中的小值并标注对应窗口。普通余额 `balance` 和累计消费 `total_used` 均不计入。详见 [Token Pass 计费](https://vercel.com/docs/ai-gateway/token-pass/billing)。 |

使用已登录的 CLI 前，应确保可执行文件来自可信安装。应用检查 Homebrew、用户级安装目录和 macOS 应用内的常用 CLI 位置。Codex 和 Vercel 默认每 5 分钟轮询一次，可调至 10、15、30 或 60 分钟。Antigravity 仅手动刷新。非标准安装可通过 `CODEX_CLI_PATH` 或 `AGY_CLI_PATH` 指定可信可执行文件的绝对路径。命令行和网关请求限时 15 秒，单次响应上限 1 MiB。诊断只输出提供方、来源和窗口数或通用错误。

```sh
swift run TokenReceipt --check-plan codex
swift run TokenReceipt --check-plan antigravity
swift run TokenReceipt --check-plan vercel
```

以上命令读取真实额度。使用 `--demo --check-plan codex` 等命令可离线检查样例解码。

## 导入快照

在「订阅与套餐 → 导入额度 JSON」中选择提供方，打开对应的**额度响应**。不要选择登录文件。快照不自动刷新，也不会触发提醒。带有历史重置日期的快照也能打印，票头优先显示来源的更新时间，缺少该字段时显示导入时间。

如果已经在使用 [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/cli.md)，可以导入 `codexbar usage --format json` 输出的 Codex 和 Antigravity 记录。支持单条记录或多来源数组。同一来源有多个账户时，请先单独导出一个账户。导入仅保留所选来源的主、次和第三个额度窗口及更新时间。导出文件本身可能包含邮箱等个人信息，请妥善保管。

## 桌面客户端与登录

- [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/codex.md) 支持多种认证方式，包括客户端 RPC。[QuotaBar](https://github.com/QuotaBar/QuotaBar/blob/main/Sources/QuotaCore/Providers/CodexClaudeProviders.swift) 直接读取 OAuth 信息。这里让 Codex 自行管理登录。应用按 bundle ID 定位官方桌面客户端，从内置程序查询当前账号的限制。不会读取用户的认证文件或会话日志。
- [Google 的统一登录说明](https://antigravity.google/docs/install/?tab=cli)介绍了桌面端与 CLI 的登录复用。按照 [Google 维护者的建议](https://github.com/google-antigravity/antigravity-cli/issues/2053)，只在用户主动连接或刷新时请求额度，不调用内部语言服务器，不读取登录凭据。应用内安装按钮在用户确认后运行 [Homebrew 官方 cask](https://formulae.brew.sh/cask/antigravity-cli)。需要时选择登录，浏览器验证由 Google 工具完成。

## 数据契约

- `Scope` 将来源、当前连接的匿名标识和数据类型隔离。每次切换都生成新连接并取消旧任务。只记住可复用的提供方名称。未持久化账户标识、额度响应或手动输入的密钥。
- `UsageWindow` 单独保存起止、重置、已用、上限、剩余和比例。带单位的金额使用 Decimal。没有分母时不画百分比。仅同一 Pass 的同单位余额直接比较，其他窗口按已知比例排序。工具栏提示当前读数，票面按来源分列。
- `PlanProvider` 声明 `.plans` 能力。它没有足够信息重算某段时间的消费，也不能从重置前后的余额推断一趟行程的花费。日月花费、历史图表和打表在模拟账本中独立提供。
- 低额度提醒默认为关闭。选择阈值后，只在同一窗口从阈值上方下降到阈值或以下时提醒。首次连接、重置、切换账户后先建立基线。
- 连接与展示独立。图像包含套餐、模型组名称、时间和额度。导入文件的组名可能来自第三方，请在分享前核对。默认撕票会复制到系统剪贴板并保存到下载目录。

## 扩展与第三方工具

[CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/cli.md) 提供多来源 CLI 和结构化用量输出，适合跨工具交换额度快照。[ccusage](https://github.com/ryoppippi/ccusage) 从本地日志生成时间和会话维度的用量、费用报表，适合补充历史统计。这两个项目覆盖的指标与服务端订阅余额有所不同。首批接入直接使用官方 CLI 或额度端点，不嵌入第三方登录流程，也没有引入额外运行时依赖。

增加来源时，在 [Subscription.swift](../Sources/ReceiptCore/Subscription.swift) 声明标识与窗口含义，在 [PlanDecoders.swift](../Sources/ReceiptCore/PlanDecoders.swift) 实现解析，并在 [PlanTransport.swift](../Sources/TokenReceipt/Plans/PlanTransport.swift) 提供只读传输。添加不含个人信息的[样例](../Sources/ReceiptCore/PlanExamples.swift)和[契约测试](../Tests/ReceiptCoreTests/PlanTests.swift)。新网络地址还需更新归档审计。
