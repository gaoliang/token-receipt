# 发行和升级

npm 包名为 `@gaoliangim/token-receipt`。[GitHub Releases](https://github.com/gaoliang/token-receipt/releases) 提供通用版、源码、签名清单和可由 npm 直接安装的 `token-receipt-<版本>.tgz`。从 0.0.2 开始，应用优先查询 npm 的 latest。仅在注册表返回 404 时才查询同一仓库的最新正式 Release。两条路径都验证相同的清单签名和所选归档的摘要。0.0.1 只查询 npm，可用新版 tgz 手动升级。开发版和演示模式禁用自动更新。

0.0.5 起默认每天检查，有可用版本时以菜单栏箭头、机身上方按钮、右键菜单与设置窗口提示。默认等待用户点击更新，用户可另行开启空闲时自动安装。原先关闭自动更新的用户继续关闭每日检查。待更新时重启，客户端会重新校验远程清单，再允许安装。

## 在本地验证

在 macOS 图形会话下使用 Swift 6 和 Node 24.x。

```sh
Scripts/build-local.sh
Scripts/package.sh
node Distribution/audit.cjs
RECEIPT_BUILD_TEST=1 node --test Distribution/test.cjs
Scripts/test-update-local.sh
Scripts/test-npm-update.sh
```

默认打包仅写入 `dist/dry-run/`。每次演练创建一次性的 Ed25519 密钥，私钥只留在打包进程内存中。安装器直接读取 npm 包内的文件，原生更新器的演练使用隔离的本地传输。正式客户端没有测试地址或替换公钥的参数。

| 文件 | 用途 |
| --- | --- |
| `fixture.json` | 本次演练的身份和公钥 |
| `manifest.json`、`manifest.json.sig` | 原始 UTF-8 清单与独立签名 |
| `TokenReceipt-*-source.zip` | 允许分发的源码、测试、资源、身份、许可和构建脚本 |
| `candidate.tgz`、`pack-report.json` | 含安装器、归档、公钥及签名的完整 npm 包和打包报告 |

有 npm 时使用 `npm pack --offline --ignore-scripts --json`。本地缺少 npm 时，仅 dry run 可用系统 tar 检查目录结构。发布脚本和校验器均拒绝这种候选包。演练结束后只保留本地产物，升级测试在临时应用目录里完成并清理。

## 正式发行前

1. 保留 [MIT 许可](../LICENSE)，核对新增资产的再分发许可。保持 [Release.json](../Release.json) 的仓库、npm 包名、bundle ID 和 Ed25519 公钥不变。版本使用三段十进制，构建号单调递增。ad-hoc 通用版保持 Team ID 为空。可选说明页只填公开 HTTPS 地址，发布前用真实导出图扫码验证，无法验证时留空。
2. 保护 main 分支和 `release-signing`、`public-github-release`、`npm-trusted-publishing` 三个环境。分别配置所需审批，签名环境独占 PEM 格式私钥 `RECEIPT_SIGNING_KEY`。任何私钥、登录会话或公证凭据均不应进入源码或构建归档。
3. 在干净检出核对版本及提交，先手动运行 [release.yml](../.github/workflows/release.yml) 的默认 dry run。`Scripts/package.sh --universal` 会先构建两种架构，再打包和签署包含两个 ZIP 摘要的清单。打包脚本不会创建 Release。
4. 获得授权后选择 `github`，审核标签、签名与候选包。GitHub 作业核对仓库可见性及标签提交，建立草稿，验证后公开并匿名回读。首次发布 npm 由维护者核对 scope 所有权、登录身份并通过双因素认证，使用该轮审核的同一份 tgz。
5. 后续发布可在 npm 配置 Trusted Publishing，绑定仓库、`release.yml` 和受保护环境。确认 runner 的 npm 至少为 11.5.1 后选择 `github-and-npm`。工作流使用 Node 24.11.1 和 OIDC，回读 latest、版本和完整性。若发布中断，先核实远端状态，避免重发或覆盖已使用版本。

通用版用 `lipo` 合并 arm64 和 x86_64，分别校验两种架构的签名。构建进程不接收 Ed25519 私钥。打包进程用它签署清单原始字节，清单包含 `universalSigning`、版本、身份、两个 ZIP 各自的长度与 SHA-256。GitHub Releases 和 npm 使用同一份归档和签名。首次安装仍需信任 npm 包及其来源。应用内更新沿用已安装应用固定的发布公钥。

ad-hoc 签名不提供 Apple 开发者身份或公证，系统策略可能阻止运行。保留的 `Scripts/package.sh --notarized` 仅供配置了 Team ID、`DEVELOPER_ID`、`NOTARY_PROFILE` 的独立发行身份使用，会向 Apple 提交应用。已固定 Team ID 的客户端拒绝 ad-hoc 包。切换信任身份需另行迁移。

## 自动选择安装方式

| 入口 | 安装结果 |
| --- | --- |
| 运行 `npx --yes @gaoliangim/token-receipt@latest` | 新安装、0.0.1、0.0.2 和带旧版迁移标记的安装，默认使用通用版。先退出正在运行的应用。 |
| 从 0.0.1 或 0.0.2 在应用内升级 | 旧客户端固定使用 `source`，最后编译一次，留下 `LegacySource.txt`。自动更新开启时，新进程接管后在空闲时尝试一次同版本通用版。若通用版不可用，保留已能运行的源码版。关闭自动更新时，下一次手动升级会优先选择通用版。 |
| 指定 `--build` | 从内置源码编译，使用 `source-pinned`，以后更新继续使用源码。可对带迁移标记的同版本显式执行一次。 |
| 指定 `--binary` | 明确切换为通用版，归档不可用时中止。 |

默认优先使用 ad-hoc 通用版。签名清单仅提供源码、更新时通用版确实不可用，或通用版无法启动且已安全回滚时，可自动编译签名源码。此时应用中会保留 `AutomaticSource.txt`，下一版本继续优先尝试通用版。用户主动指定的 `--build` 则保持源码更新。校验失败、目录冲突或回滚失败时停止安装，不触发编译。

## 安装和恢复

发行后，可在保留两个版本归档的工作目录执行以下检查。测试使用当前版本的更新客户端、上一版本的身份文件和真实的公共服务，核对远端签名、源码与通用版的完整内容以及已是最新版时的行为。若保留了上一版通用包及其签名清单，测试还会在临时目录中安装旧版并替换为新通用版，不启动应用。

```sh
RECEIPT_PUBLIC_PREVIOUS="$PWD/dist/v0.0.4/fixture.json" \
  RECEIPT_FIXTURES="$PWD/dist/v0.0.5" swift test --filter publicUpgrade
```

安装器支持 `--help`、`--build`、`--binary` 和 `--no-open`。两个渠道开关互斥。日常安装和升级无需指定渠道。终端安装要求 Node 24.x，应用运行和更新只使用 macOS 系统组件，源码渠道还需要 Swift 5.9+ 工具链。

两端先验证原始清单签名和固定发行身份，再校验资产长度、SHA-256 和归档路径。安装前核对目标身份，使用同目录锁、所有权标记和同卷原子交换。旧进程等新进程发回就绪字节，再检查 250 毫秒存活状态。10 秒超时、错误信号或启动即退出会触发回滚。目录或标记不匹配时保留备份供人工检查。`--no-open` 只校验安装，交接成功后的崩溃不在自动回滚范围内。

## 官网

[产品官网](https://receipt.gaoliang.me/) 的 HTML、样票、音效和样机交互都在 `Site/`。无构建依赖，预览时仅启动这个目录的静态 HTTP 服务。桌面和移动端分别检查语言切换、四种样票、不同机身、撕票和安装命令。

GitHub Pages 从 `gh-pages` 根目录发布，仅包含 `Site/` 的文件。合并官网修改后在最新的 main 上运行 `git subtree push --prefix Site origin gh-pages`。保留 `Site/CNAME` 与 `.nojekyll`，确认线上 TLS 证书和页面内容。应用和 npm 的官网入口来自 `Release.json` 的 `website` 字段，帮助和反馈指向 `help` 指定的 GitHub 项目。
