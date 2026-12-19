# 收录软件包

| 来源 | 发布与维护方式 |
| --- | --- |
| 个人开发的软件 | 先发布带版本的源码归档或安装包，再添加包定义 |
| 尚未收录的开源软件 | 使用上游稳定发布的版本化 URL，记录 SHA-256，并配置适合其发布渠道的 livecheck |
| 未在 GitHub 发布的软件 | 使用供应商的 HTTPS 版本化下载地址，确认再分发条款，校验对应安装包 |
| 定制版本或补丁 | 在独立 Fork 中保留补丁及来源，发布可追溯的版本。若需要与原版共存，检查包名、可执行文件或应用路径的冲突 |

## Formula

将 `软件名.rb` 放入 `Formula/`。使用 Homebrew Formula DSL，填写用途、主页、源码 URL、SHA-256 和 SPDX 许可证标识，声明构建和运行依赖。实现 `install` 并添加 `test do` 测试一个可观察的功能。

## Cask

将 `软件名.rb` 放入 `Casks/`。使用 Homebrew Cask DSL 声明版本、下载地址、SHA-256、主页和安装项。不同架构的安装包应分别校验。验证 DMG 中实际的应用名称、系统兼容性以及卸载行为。有用户数据清理需求时，将对应路径声明在 `zap`。

验证提交后再通过 PR 合并。每日 livecheck 可覆盖新加入的包，自动更新 PR 目前针对 Clash Verge Rev。为其他包接入更新时，应确认其稳定版本规则、下载来源和校验方式。新增或更新包定义后，VirusTotal 工作流会按 `sha256` 自动查询对应下载文件，详见[部署与维护](maintenance.md#virustotal-检测)。

参考 [Formula Cookbook](https://docs.brew.sh/Formula-Cookbook) 和 [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook)。
