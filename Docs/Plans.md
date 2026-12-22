# 订阅额度与数据来源

小票解决两个问题。现在是哪一个窗口最紧张？它会在本地时间几点恢复？所有进度条都表示**剩余**比例。正文会列出其他窗口，方便同时看到短期限额和整周、整月的约束。

## 同时查看多个订阅

首次启动或移除最后一个来源时，普通模式显示[接入引导](../Showcase/FirstRun.png)。点纸上的来源即可接入，也可点箭头所指的「接入」键或按回车打开来源列表。此时只检测应用和命令的位置，不自动查询任何账户。引导票不可复制或撕下。

接入第一项后，在齿轮 →「订阅与套餐」里继续添加。合票按固定顺序列出各家额度、重置时间和读取时间。已受限来源优先出现在菜单栏，其他情况下优先显示当前来源。点菜单里的余额查看该订阅的全部窗口，点「全部订阅合票」返回。再次点击已勾选的 Codex 或 Vercel 可移除它，Antigravity 在其子菜单中移除。模拟数据只在显式演示、测试和校样中出现。

单个来源失败时，点对应的行重新读取或补充登录信息。连接暂时不可用时，同一来源仍有效的旧读数会标明上次读取时间。过期、凭据失效或更换连接会清除旧读数。没有任何有效读数时，纸面只提供恢复操作。

每个提供方同时保留一个连接。换密钥或导入同一提供方的快照都会替换该连接。其他提供方的请求、缓存和提醒基线互相独立。后台订阅触发低额度提醒时，菜单会标记来源，下次打开面板时提示，不会替你切换正在查看的小票。重启时恢复真实订阅和上次关注的来源，样例、快照、余额和手输密钥不写入偏好。Vercel 的安全输入框支持 ⌘A 全选和 ⌘V 粘贴，重启后可点「更换 Vercel 密钥」重新输入。

## 订阅打表

接入任一真实来源后，点机身右侧黄牌或菜单里的「开始打表」。点琥珀屏填写任务名，按「结束打票」结单。收起面板会保留计时。结束后可补打或撕票。只有导入快照或样例时不能打表。

- 起止操作会主动读取已连接的订阅，包括手动读取的 Antigravity。每秒跳动的计时器不会发起请求。行程期间锁定来源，读数失败不使用旧缓存替代。
- 每家以开始时最紧张的额度窗口为准，在结束时对齐相同窗口。额度重置、窗口变化或读数缺失时给出提示。不同订阅的美元、点数、百分比互不相加。
- Codex 两次都返回与本地行程日期一致的同一天统计，且计数未回退时，显示账户 Token 增量。读数可能延迟或包含同期其他活动，无法据此判断某项工作的实际费用。
- 未结束的行程仅在本机保存任务名和起止时间，不保存额度或密钥。重启后可继续计时，原起始读数不再可用。

## 接入

| 来源 | 读取方式 | 指标与边界 |
| --- | --- | --- |
| [Codex](https://developers.openai.com/codex/app-server/) | 优先发现桌面 App 内置的 Codex，也支持单独安装的客户端。启动 `codex app-server`，通过标准输入输出初始化，再请求 `account/rateLimits/read`。额度成功后尝试 `account/usage/read`。不创建会话或模型请求。 | 优先选择 `rateLimitsByLimitId.codex`，回退到 `rateLimits`。显示服务端给出的周期长度、已用百分比、重置时间、个人额度和点数。受限状态优先于百分比。 |
| [Antigravity](https://antigravity.google/docs/cli/commands/usage/) | 通过官方 `agy usage --json` 读取。菜单引导安装 1.5.22 以上版本。如桌面版登录可用，无需再次登录。 | 按模型组保留窗口，区分 [剩余比例和计数](https://antigravity.google/docs/cli/statusline/)。禁用项不参与比较。没有重置时间时不生成倒计时。 |
| [Vercel Token Pass](https://vercel.com/docs/ai-gateway/sdks-and-apis/rest-api#check-credit-balance) | 只向 AI Gateway 发送 `GET /v1/credits`。拒绝重定向，仅使用会话输入或启动环境提供的密钥。 | 只读 `token_pass`。月余额与可选的五小时余额共同限制可用量，取已知余额中的小值并标注对应窗口。普通余额 `balance` 和累计消费 `total_used` 均不计入。详见 [Token Pass 计费](https://vercel.com/docs/ai-gateway/token-pass/billing)。 |

使用已登录的 CLI 前，应确保可执行文件来自可信安装。应用检查 Homebrew、用户级安装目录和 macOS 应用内的常用 CLI 位置。Codex 和 Vercel 默认每 5 分钟轮询一次，可调至 10、15、30 或 60 分钟。Antigravity 仅在手动操作时读取，包括开始打表和结束打票。非标准安装可通过 `CODEX_CLI_PATH` 或 `AGY_CLI_PATH` 指定可信可执行文件的绝对路径。命令行和网关请求限时 15 秒，单次响应上限 1 MiB。诊断只输出提供方、来源、窗口数、可选的有记录天数或通用错误。

### Codex 账户日统计

合票上的七天图以 `dailyUsageBuckets` 最新返回的账户日期为终点，使用服务端原始日期。悬停查看当日完整 Token 数。缺失日期印横线，明确为零才印 0。历史接口不可用、格式不合法或额度返回后 2 秒仍无响应时，保留已取得的额度并省略图表。总请求时限仍为 15 秒。

该统计可能跨设备。它不与网关或本机用量相加，无法证明某个模型的实际费用。当前版本不读取本机会话日志，不推算按小时消费。规划中的本机明细与任务票见[产品方案](UsageHistory.md)。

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

- `Scope` 将来源、当前连接的匿名标识和数据类型隔离。替换连接会取消旧任务，切换视图会保留其他连接。只记住可复用的提供方名称。未持久化账户标识、额度响应或手动输入的密钥。
- `UsageWindow` 单独保存起止、重置、已用、上限、剩余和比例。带单位的金额使用 Decimal。没有分母时不画百分比。仅同一 Pass 的同单位余额直接比较，其他窗口按已知比例排序。工具栏提示当前读数，票面按来源分列。
- `PlanProvider` 声明 `.plans` 能力。它没有足够信息重算某段时间的消费，也不能从重置前后的余额推断一趟行程的花费。真实打表只对照起止读数。日月花费、金额图表与模拟计价只在演示账本中提供。
- 低额度提醒默认为关闭。选择阈值后，只在同一窗口从阈值上方下降到阈值或以下时提醒。首次连接、重置、切换账户后先建立基线。
- 连接与展示独立。图像可能包含套餐、模型组名称、时间、额度和账户用量。导入文件的组名可能来自第三方，请在分享前核对。默认撕票会复制到系统剪贴板并保存到下载目录。

## 扩展与第三方工具

[CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/cli.md) 提供多来源 CLI 和结构化用量输出，适合跨工具交换额度快照。[ccusage](https://github.com/ryoppippi/ccusage) 从本地日志生成时间和会话维度的用量、费用报表，适合补充历史统计。这两个项目覆盖的指标与服务端订阅余额有所不同。首批接入直接使用官方 CLI 或额度端点，不嵌入第三方登录流程，也没有引入额外运行时依赖。

增加来源时，在 [Subscription.swift](../Sources/ReceiptCore/Subscription.swift) 声明标识与窗口含义，在 [PlanDecoders.swift](../Sources/ReceiptCore/PlanDecoders.swift) 实现解析，并在 [PlanTransport.swift](../Sources/TokenReceipt/Plans/PlanTransport.swift) 提供只读传输。添加不含个人信息的[样例](../Sources/ReceiptCore/PlanExamples.swift)和[契约测试](../Tests/ReceiptCoreTests/PlanTests.swift)。新网络地址还需更新归档审计。
