# 订阅额度与数据来源

小票解决两个问题。现在是哪一个窗口最紧张？它会在本地时间几点恢复？订阅区进度条表示**剩余**比例。本机用量栏的可选占比表示本组已记录 Token 占总量的比例。正文会列出其他窗口，方便同时看到短期限额和整周、整月的约束。

## 同时查看多个订阅

首次启动或移除最后一个来源时，普通模式显示[接入引导](../Showcase/FirstRun.png)。点纸上的来源即可接入，也可点箭头所指的「接入」键或按回车打开「小票设置 → 数据与图表」。此时只检测应用和命令的位置，不自动查询任何账户。引导票不可复制或撕下。

接入第一项后，点齿轮，在「数据与图表」的「订阅额度」下继续添加。合票按固定顺序列出各家额度、重置时间和读取时间。已受限来源优先出现在菜单栏，其他情况下优先显示当前来源。右键打开快捷菜单，点余额查看该订阅的全部窗口，点「汇总小票」返回。已接入的订阅可直接点「刷新」，点旁边的「… → 断开接入」移除。模拟数据只在显式演示、测试和校样中出现。

Antigravity 已有官方 agy 时点「接入」。缺少工具时选择「安装并接入」或「安装指南」。如需要验证，点「用 Google 登录」，完成浏览器验证后自动读取一次。接入后保留连接，重启时需要手动刷新。按模型组分段显示。每组的每周、5 小时等有效窗口各有一条剩余进度和重置时间。额度为零显示空条和红色百分比，未提供比例时显示虚线。已停用的窗口不打印。某个窗口到期后，其他有效窗口仍可查看。点刷新键重新读取，包括手动更新的 Antigravity。

单个来源失败时，点对应的行重新读取或补充登录信息。连接暂时不可用时，同一来源仍有效的旧读数会标明上次读取时间。过期、凭据失效或更换连接会清除旧读数。没有任何有效读数时，纸面只提供恢复操作。

每个提供方同时保留一个连接。换密钥或导入同一提供方的快照都会替换该连接。其他提供方的请求、缓存和提醒基线互相独立。后台订阅触发低额度提醒时，菜单会标记来源，下次打开面板时提示，不会替你切换正在查看的小票。重启时恢复真实订阅和上次关注的来源，样例、快照、余额和手输密钥不写入偏好。Vercel 的安全输入框支持 ⌘A 全选和 ⌘V 粘贴，重启后可点「输入密钥」重新输入。

## 订阅打表

接入任一真实订阅后，点机身右侧黄牌或菜单里的「开始打表」。点琥珀屏填写任务名，按「结束打票」结单。收起面板会保留计时。结束后可补打或撕票。只有会话统计、导入快照或样例时不能打表。

- 起止操作会主动读取已连接的订阅，包括手动读取的 Antigravity。每秒跳动的计时器不会发起请求。行程期间锁定来源，读数失败不使用旧缓存替代。
- Codex 和 Token Pass 按开表时最紧张的窗口对照。Antigravity 逐一记录开表时的有效窗口，用模型组名称和周期对齐起止读数。额度重置、窗口变化或读数缺失时给出提示。不同订阅的美元、点数、百分比互不相加。
- Codex 两次都返回与本地行程日期一致的同一天统计，且计数未回退时，显示账户 Token 增量。读数可能延迟或包含同期其他活动，无法据此判断某项工作的实际费用。
- 未结束的行程仅在本机保存任务名和起止时间，不保存额度或密钥。重启后可继续计时，原起始读数不再可用。

## 接入

| 来源 | 读取方式 | 指标与边界 |
| --- | --- | --- |
| [ChatGPT（通过 Codex）](https://developers.openai.com/codex/app-server/) | 优先发现桌面 App 内置的 Codex，也支持单独安装的客户端。启动 `codex app-server`，通过标准输入输出初始化，再请求 `account/rateLimits/read`。额度成功后尝试 `account/usage/read`。不创建会话或模型请求。 | 优先选择 `rateLimitsByLimitId.codex`，回退到 `rateLimits`。显示服务端给出的周期长度、已用百分比、重置时间、个人额度和点数。受限状态优先于百分比。 |
| [Antigravity](https://antigravity.google/docs/cli/commands/usage/) | 通过官方 `agy usage --json` 读取。在小票设置中引导安装 1.5.22 以上版本。如桌面版登录可用，无需再次登录。 | 按模型组保留窗口，区分 [剩余比例和计数](https://antigravity.google/docs/cli/statusline/)。禁用项不参与比较。没有重置时间时不生成倒计时。 |
| [Vercel Token Pass](https://vercel.com/docs/ai-gateway/sdks-and-apis/rest-api#check-credit-balance) | 只向 AI Gateway 发送 `GET /v1/credits`。拒绝重定向，仅使用会话输入或启动环境提供的密钥。 | 只读 `token_pass`。月余额与可选的五小时余额共同限制可用量，取已知余额中的小值并标注对应窗口。当窗口的起止时间均明确为空且已用金额为零时，提示「首次使用后开始计时」。缺失字段不用于推算重置时间。普通余额 `balance` 和累计消费 `total_used` 均不计入。详见 [Token Pass 计费](https://vercel.com/docs/ai-gateway/token-pass/billing)。 |

使用已登录的 CLI 前，应确保可执行文件来自可信安装。应用检查 Homebrew、用户级安装目录、常见 Node 版本管理器目录（nvm、fnm、volta、mise、asdf、pnpm、npm-global）和 macOS 应用内的常用 CLI 位置。Codex 和 Vercel 默认每 5 分钟轮询一次，可调至 10、15、30 或 60 分钟。Antigravity 仅在手动操作时读取，包括开始打表和结束打票。非标准安装可通过 `CODEX_CLI_PATH` 或 `AGY_CLI_PATH` 指定可信可执行文件的绝对路径。命令行和网关请求限时 15 秒，单次响应上限 1 MiB。诊断只输出提供方、来源、窗口数、可选的有记录天数或通用错误。

### Codex 账户日统计

勾选「订阅额度 → ChatGPT → 账户近 7 日」后，汇总小票上的七天图以 `dailyUsageBuckets` 最新返回的账户日期为终点，使用服务端原始日期。悬停查看当日完整 Token 数。缺失日期印横线，明确为零才印 0。历史接口不可用、格式不合法或额度返回后 2 秒仍无响应时，保留已取得的额度。未取得日统计时自动隐藏该图和开关，保留偏好。总请求时限仍为 15 秒。

该统计可能跨设备。它不与网关或本机用量相加，无法证明某个模型的实际费用。账户统计与本机数据有重叠，按账户日期与本机日期分别展示。

### Agent 与模型

首次接入订阅只查账户额度。「Agent 与模型」中的两个开关默认关闭，打开后才读取所选工具的会话。可独立开关「在小票上显示额度」「显示 Agent 小计」「按模型展开」。隐藏栏目保留连接及图表偏好。没有可见读数时只给提示，不会自动印出用户隐藏的余额。

- **订阅额度** 按订阅独立开关剩余进度条，关闭后仍列余额、窗口和重置时间。Codex 账户七日图默认关闭，始终放在订阅区。
- **Agent 用量** 显示今日合计及各工具小计。各个工具有时间记录时可单独打开该工具的小时图。有两个或更多工具报告数据才提供占比。
- **按模型展开** 记录提供模型时才可开启。按 Agent 或模型查看时，相同工具和模型跨网关合并，列出涉及的服务商。按服务商查看时重新分开。每项的小时图与上方按工具的小时图独立。只有一组内存在多个明细时才显示组内占比选项，分母是该组的用量。未标明模型的记录以未知项保留。

Agent 小计和模型明细使用同一批记录。按 Agent 分组时，模型直接缩进到工具下方，单一模型不再重复小计或相同的小时图。按本机时区划分日期，归入用量记录写入的小时，悬停可看完整数值。最多列出用量最高的四组，每组最多三条明细，其他项折成小计。

| 本机来源 | 默认会话目录 | 统计规则 |
| --- | --- | --- |
| [Codex](https://vercel.com/docs/ai-gateway/coding-agents/openai-codex) | `~/.codex/sessions`，支持 `CODEX_HOME` | 从 rollout 的 `session_meta` 和 `turn_context` 取服务商与模型。仅统计 `token_count`，优先累计差值，首次只取本次增量，跳过未变的累计值。相同时间和计数的迁移副本仅计一次。 |
| [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/llm/token-meter/src/turn-usage.ts) | `~/.dsh/sessions`，支持 `DSH_HOME` | 同一会话只读最新代的 session 日志。按 assistant 消息与尝试事件的 usage 统计，优先最终读数，缺失时取流中最后一次 usage。模型与服务商来自 `message.source`。 |

环境变量需在应用启动时可见。也可在「Agent 与模型」中每个工具的「… → 选择会话目录」手动指定各自的 sessions 文件夹。支持 JSONL，压缩日志（`.zst`、`.zstd`）需要本机 zstd 或支持 Zstandard 的 Node.js。可使用默认安装路径中的 DeepSeek Harness 桌面版自带的 Node.js。不会调用模型或自动安装依赖。目录缺失、今天无记录、解压依赖缺失和部分记录无法统计分别提示。普通日志流式读取到扫描开始时的文件末尾，后续刷新对持续追加且换行完整的文件只读新增部分。单个压缩日志解压上限为 512 MiB，单行上限为 8 MiB，超限时提示不完整。

举例，Codex 记录 70K，dsh 记录 30K，二者服务商分别是 `vercel` 和 `vercel-ai-gateway`。按 Agent 分两行，按服务商看到 Vercel AI Gateway 100K。Token Pass 的团队额度只在订阅区出现一次。[网关路由](https://vercel.com/docs/ai-gateway/token-pass/models-and-routing)可能走不同的计费路径。即使用户接入了 Token Pass，也不据此分摊扣费或认定本机请求的付款方。自定义服务商 ID 保留原名，缺失字段标为未知。

开启后在后台读取所选目录中当天修改的日志，包括可能跨日的会话。文件可能含对话正文，仅读取统计需要的字段，应用不保存或上传对话。内存缓存仅用于本机统计，移除来源时清除。偏好设置保留选择和自定义目录。导出的图片可能包含模型和服务商名称。

```sh
swift run TokenReceipt --check-plan codex
swift run TokenReceipt --check-plan antigravity
swift run TokenReceipt --check-plan vercel
```

以上命令读取真实额度。使用 `--demo --check-plan codex` 等命令可离线检查样例解码。

## 导入快照

在「订阅额度」下点对应订阅的「… → 导入额度 JSON」，打开对应的**额度响应**。不要选择登录文件。快照不自动刷新，也不会触发提醒。带有历史重置日期的快照也能打印，票头优先显示来源的更新时间，缺少该字段时显示导入时间。

如果已经在使用 [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/cli.md)，可以导入 `codexbar usage --format json` 输出的 Codex 和 Antigravity 记录。支持单条记录或多来源数组。同一来源有多个账户时，请先单独导出一个账户。导入仅保留所选来源的主、次和第三个额度窗口及更新时间。导出文件本身可能包含邮箱等个人信息，请妥善保管。

## 桌面客户端与登录

- [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/codex.md) 支持多种认证方式，包括客户端 RPC。[QuotaBar](https://github.com/QuotaBar/QuotaBar/blob/main/Sources/QuotaCore/Providers/CodexClaudeProviders.swift) 直接读取 OAuth 信息。这里让 Codex 自行管理登录。应用按 bundle ID 定位官方桌面客户端，从内置程序查询当前账号的限制。查询账户时不读取认证文件或会话日志。仅在「Agent 与模型」里单独开启后读取对应会话目录。
- [Google 的统一登录说明](https://antigravity.google/docs/install/?tab=cli)介绍了桌面端与 CLI 的登录复用。按照 [Google 维护者的建议](https://github.com/google-antigravity/antigravity-cli/issues/2053)，只在用户主动连接或刷新时请求额度，不调用内部语言服务器，不读取登录凭据。应用内安装按钮在用户确认后运行 [Homebrew 官方 cask](https://formulae.brew.sh/cask/antigravity-cli)。需要时选择登录，浏览器验证由 Google 工具完成。

## 蓝牙热敏打印（X6 / X6h / Cat 系列）

应用支持通过原生 CoreBluetooth 直连 X6 / X6h / Cat 系列 58mm 热敏打印机（384 点宽、48 字节/行、203 dpi），不依赖任何第三方 Swift 包或命令行桥接。

- **按需初始化**：只有在右键菜单或「小票设置 → 外观与打印 → 热敏打印机 (X6)」点击搜索、打印或测试走纸时才会初始化蓝牙。普通启动、演示与渲染模式不会触发蓝牙权限弹窗。
- **纯油墨输出**：直接从票面绘制时的纯油墨图层裁剪两侧留白、缩放到 384px 宽度并做混合 Atkinson 抖动，确保文字、条码和二维码锐利，不印出虚拟纸纹和阴影。
- **浓度与流控**：支持淡（`speed=12, energy=16000`）、标准（`speed=20, energy=26000`）、浓（`speed=30, energy=40000`）三档预设；实时响应 `AE02` 缓存满/就绪流控通知并在打印结束后等待 5 秒再断开连接，防止尾端内容被截断。
- **打印中交互**：右上角非抢焦浮动进度条支持暂停/继续与取消；打印期间自动延后应用更新检查与安装，防止中断出纸。

## 数据契约

- `Scope` 将来源、当前连接的匿名标识和数据类型隔离。替换连接会取消旧任务，切换视图会保留其他连接。只记住可复用的提供方名称。未持久化账户标识、额度响应或手动输入的密钥。
- `UsageWindow` 单独保存起止、重置、已用、上限、剩余和比例。带单位的金额使用 Decimal。没有分母时不画百分比。仅同一 Pass 的同单位余额直接比较，其他窗口按已知比例排序。工具栏提示当前读数，票面按来源分列。
- `PlanProvider` 声明 `.plans` 能力。它没有足够信息重算某段时间的消费，也不能从重置前后的余额推断一趟行程的花费。真实打表只对照起止读数。日月花费、金额图表与模拟计价只在演示账本中提供。
- 低额度提醒默认为关闭。选择阈值后，只在同一窗口从阈值上方下降到阈值或以下时提醒。首次连接、重置、切换账户后先建立基线。
- 连接与展示独立。图像可能包含套餐、模型组名称、时间、额度和账户用量。导入文件的组名可能来自第三方，请在分享前核对。默认撕票会复制到系统剪贴板并保存到下载目录。

## 扩展与第三方工具

[CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/cli.md) 提供多来源 CLI 和结构化用量输出，适合跨工具交换额度快照。[ccusage](https://github.com/ryoppippi/ccusage) 从本地日志生成时间和会话维度的用量、费用报表，适合补充历史统计。这两个项目覆盖的指标与服务端订阅余额有所不同。首批接入直接使用官方 CLI 或额度端点，不嵌入第三方登录流程，也没有引入额外运行时依赖。

增加来源时，在 [Subscription.swift](../Sources/ReceiptCore/Subscription.swift) 声明标识与窗口含义，在 [PlanDecoders.swift](../Sources/ReceiptCore/PlanDecoders.swift) 实现解析，并在 [PlanTransport.swift](../Sources/TokenReceipt/Plans/PlanTransport.swift) 提供只读传输。添加不含个人信息的[样例](../Sources/ReceiptCore/PlanExamples.swift)和[契约测试](../Tests/ReceiptCoreTests/PlanTests.swift)。新网络地址还需更新归档审计。
