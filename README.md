# Homebrew-Tap

个人维护的 Homebrew 软件仓库，集中管理 macOS 命令行工具和图形应用。可收录个人工具、官方 Homebrew 尚未收录的软件，以及来自独立分支或补丁发布的自定义版本。Tap 保存安装定义，Homebrew 直接从定义中的发布地址下载软件。

## 已收录软件

| 软件 | 类型 | 平台 | 用途 |
| --- | --- | --- | --- |
| [Clash Verge Rev](https://clash-verge-rev.github.io/) | Cask | macOS，Apple Silicon / Intel | 基于 Mihomo 的图形代理客户端，支持订阅管理和规则路由 |

Cask 安装 `Clash Verge.app` 到 `/Applications`，并按架构选择上游的 `aarch64` 或 `x64` DMG。当前版本、下载地址和 SHA-256 见 [Cask 定义](Casks/clash-verge-rev.rb)，可在 [Clash Verge Rev 上游发布页](https://github.com/clash-verge-rev/clash-verge-rev/releases)查看对应版本的说明。启动后可在应用内导入自己的订阅或配置。

## 安装、升级和卸载

在已经安装 [Homebrew](https://brew.sh/) 的 Mac 上，把 `YOUR_GITHUB_USERNAME` 换成发布此仓库的 GitHub 用户名。

```bash
owner=YOUR_GITHUB_USERNAME
brew tap "$owner/tap"
brew install --cask "$owner/tap/clash-verge-rev"
brew info --cask "$owner/tap/clash-verge-rev"
```

GitHub 仓库应命名为 `homebrew-tap`，因此 [Homebrew 的 Tap 名称](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap)为 `用户名/tap`。Homebrew 官方仓库也有同名 Cask，使用完整名称可明确选择本 Tap。若已通过官方 Cask 安装同一个应用，先备份配置并用 `brew uninstall --cask clash-verge-rev` 卸载旧安装，再安装本 Tap 的版本。

```bash
brew update
brew upgrade --cask --greedy "$owner/tap/clash-verge-rev"
brew uninstall --cask "$owner/tap/clash-verge-rev"
```

Clash Verge Rev 支持应用内更新，`--greedy` 会让 Homebrew 在指定升级时纳入这种 Cask。如果还要清除订阅、设置和缓存，请先备份数据，然后用 `brew uninstall --cask --zap "$owner/tap/clash-verge-rev"` 代替普通卸载。移除此 Tap 可运行 `brew untap "$owner/tap"`。

## 软件包与自动化

- `Formula/` 用于命令行工具和源代码构建，目前为空。`Casks/` 用于 macOS 图形应用。
- `scripts/` 提供本地审计、上游校验和更新 PR 入口。收录方法见[软件包维护](docs/packages.md)。
- [Validate packages](.github/workflows/test.yml) 在提交到 `main`、PR 和手动触发时，使用 Apple Silicon 和 Intel macOS 分别执行语法检查、Homebrew 在线审计和安装、卸载测试。
- [VirusTotal](.github/workflows/virustotal.yml) 在 PR 和手动触发时，用 VirusTotal 查询 Cask 和 Formula 指向的安装包或源码归档。已有报告按 SHA-256 直接读取；没有报告时先下载并核对 SHA-256，再上传扫描。发现恶意检测时任务失败，结果汇总在 Actions 运行摘要中。
- [Livecheck](.github/workflows/livecheck.yml) 每日检查 Tap 的上游版本，也可手动运行。
- [Retry cancelled runs](.github/workflows/retry-cancelled.yml) 在计划运行的 Livecheck 或推送到 `main` 的 Validate packages 因 macOS runner 排队超时被 GitHub 取消时，2 小时内自动重试，仍无法分配到 runner 时才报错。
- [Propose Clash Verge Rev update](.github/workflows/update.yml) 每日从默认分支查找新版，重新下载并校验两种架构的 DMG，只提交 Cask 版本和校验值的更改。维护者审查 PR 和 CI 后手动合并。

发布、权限和验证步骤见[部署与维护](docs/maintenance.md)。Cask 安装规则参考 [Homebrew 官方 Cask](https://github.com/Homebrew/homebrew-cask/blob/master/Casks/c/clash-verge-rev.rb)，授权见 [LICENSE](LICENSE)。
