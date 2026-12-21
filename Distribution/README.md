# Token Receipt · Token 小票

A macOS menu bar app that prints AI usage and subscription receipts. Requires macOS 13 or later, Node.js 24.x, and Swift 5.9+ from Xcode or the Command Line Tools for source builds.

菜单栏里的 AI 用量与订阅小票机。需要 macOS 13 或更高版本和 Node.js 24.x。首次从源码安装还需要带有 Swift 5.9+ 的 Xcode 或命令行工具。

```sh
npm install --global https://github.com/gaoliang/token-receipt/releases/download/v0.0.2/token-receipt-0.0.2.tgz
token-receipt
```

npm installs the command without running lifecycle scripts. Run `token-receipt` to verify the signed release, build the source locally if needed, and install `~/Applications/Token Receipt.app`. To update from the command line, quit the app and repeat both commands. The installer keeps the existing release channel by default.

npm 仅安装命令，不会自动运行安装脚本。运行 `token-receipt` 后会验证发行签名，按需在本机编译源码，并安装到 `~/Applications/Token Receipt.app`。通过命令行更新时，先退出应用，再使用[最新发行版](https://github.com/gaoliang/token-receipt/releases/latest)的安装包执行以上两条命令。默认沿用现有渠道。

| Option | English | 中文 |
| --- | --- | --- |
| `--build` | Build from signed source | 从经过签名验证的源码编译 |
| `--binary` | Require a notarized universal build, when available | 仅接受已公证的通用版，部分版本仅提供源码 |
| `--no-open` | Leave the app closed after installation | 安装后不启动 |
| `--help` | Show command usage | 查看帮助 |

MIT
