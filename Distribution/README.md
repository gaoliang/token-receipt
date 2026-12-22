# Token Receipt · Token 小票

A macOS menu bar app that prints AI usage and subscription receipts. The default installer includes the universal app for Apple silicon and Intel Macs. It requires macOS 13 or later and Node.js 24.x.

菜单栏里的 AI 用量与订阅小票机。默认安装内置的通用版，支持 Apple 芯片和 Intel Mac。需要 macOS 13 或更高版本和 Node.js 24.x。

```sh
npx --yes --registry=https://registry.npmjs.org/ @gaoliangim/token-receipt@latest
```

The installer verifies the Ed25519 signature on the release manifest and checks both bundled archives. It installs the universal app in `~/Applications/Token Receipt.app` without downloading any more files. The app uses an ad-hoc signature and has no Apple notarization.

安装器在本地验证清单的 Ed25519 签名和两份内置归档，再将通用版安装到 `~/Applications/Token Receipt.app`，无需额外下载。通用版使用临时签名，未经 Apple 公证。

If the verified executable is incompatible or the installer restores the previous app after a failed launch, it can compile the bundled source automatically. Source builds require Swift 5.9+ from Xcode or the Command Line Tools. If the same version is already working from source, it stays installed. The next release tries the universal app again. Signature and permission errors stop installation.

若已验证的程序与系统不兼容，或启动失败后安装器成功回滚，会自动尝试编译内置源码。编译需要带有 Swift 5.9+ 的 Xcode 或命令行工具。若已有可用的同版本源码应用，安装器会保留它。下次升级时会再次尝试通用版。签名或权限检查失败时会停止安装。

### 第一次使用与更新 · First receipt and updates

点菜单栏笑脸，按「接入」选择订阅。在「Agent 与模型」独立开启 Codex 或 dsh 的今日会话统计。点击小票复制，下拉撕票。再次打开可用 Spotlight 搜索 Token Receipt。点机身上的问号进入 GitHub。

应用默认每天检查更新。看到橙色下载箭头时，点开小票，点机身上方的更新按钮安装并重启。可在「小票设置 → 通用」手动检查或开启空闲自动安装。

Choose **Connect** to add plans. Turn on Codex or dsh under **Agents & Models** for local totals. Click the receipt to copy or pull down to tear. An orange menu bar arrow indicates an update. Open the receipt and click **Update & restart**, or go to **Settings → General**.

To upgrade from the terminal, quit the app and rerun the npx command. This also migrates 0.0.1 and 0.0.2 installations. For a persistent command, run `npm install --global @gaoliangim/token-receipt` and then `token-receipt`.

使用终端升级时请先退出应用，再执行上面的 npx 命令。0.0.1 和 0.0.2 用户也可直接升级。需要全局命令时可用 `npm install --global @gaoliangim/token-receipt`，再运行 `token-receipt`。

| Option | English | 中文 |
| --- | --- | --- |
| `--build` | Build locally and keep using source builds | 从内置源码编译，后续更新继续使用源码 |
| `--no-open` | Leave the app closed after installation | 安装后不启动 |
| `--help` | Show command usage | 查看帮助 |

[官网](https://receipt.gaoliang.me/) · [GitHub · 使用说明](https://github.com/gaoliang/token-receipt) · [反馈 / Issues](https://github.com/gaoliang/token-receipt/issues)

MIT
