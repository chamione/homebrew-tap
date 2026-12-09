# 部署与维护

## 首次发布

在 GitHub 上创建一个空的 `homebrew-tap` 仓库，默认分支使用 `main`。公开仓库可直接通过 `brew tap 用户名/tap` 添加。私有仓库需要 Mac 上的 Git 凭据及显式远程地址，例如 `brew tap 用户名/tap git@github.com:用户名/homebrew-tap.git`。

在 Windows PowerShell 中运行以下命令。将用户名替换成实际仓库所有者，并使用有推送权限的 GitHub 凭据。

```powershell
Set-Location 'E:\homebrew-tap'
$owner = 'YOUR_GITHUB_USERNAME'
git remote add origin "https://github.com/$owner/homebrew-tap.git"
git push -u origin main
```

## GitHub Actions 权限

1. 在仓库的 **Settings → Actions → General** 启用 Actions。使用内置令牌时，开启 **Allow GitHub Actions to create and approve pull requests**。工作流会申请 `contents: write` 和 `pull-requests: write`，其他工作流使用只读权限。
2. 可选配置 `TAP_UPDATE_TOKEN`。如果希望机器人 PR 的验证自动运行，或仓库策略禁止内置令牌创建 PR，可在 **Settings → Secrets and variables → Actions** 添加仅授权本仓库的 fine-grained PAT，权限设为 **Contents: Read and write** 和 **Pull requests: Read and write**。使用内置令牌创建的 PR 可能需要在 PR 页面点 **Approve and run workflows**。[GitHub 的触发规则](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)
3. 推送后在 **Actions** 页面手动运行 **Livecheck** 和 **Propose Clash Verge Rev update**，并查看两种架构的 **Validate packages** 结果。可在 `main` 的分支规则中将两个验证任务设为必需检查。

Livecheck 每天北京时间 09:19 运行，更新任务每天北京时间 09:47 运行，GitHub 可能延后启动。无更新时任务直接结束。新版本沿用版本专属分支，同一版本已有 PR 时会跳过，关闭过的 PR 可以由维护者重新打开。若上游更改命名规则、缺少 DMG 或摘要、或者校验不符，任务会失败并保留当前版本。查看日志并核对上游，再修改 Cask 或更新脚本。

## 本地验证

任意带有 Ruby 与 curl 的环境都可检查语法并验证当前 Cask 对应的两份安装包。

```bash
ruby -c Casks/clash-verge-rev.rb
ruby -c scripts/update-clash-verge-rev.rb
ruby scripts/update-clash-verge-rev.rb --verify
```

在 macOS 上，将要检查的提交克隆到本地后，在仓库根目录运行以下命令。Homebrew 从该目录的 Git 提交克隆本地测试 Tap。

```bash
brew tap tap-ci/packages "$PWD"
brew trust --tap tap-ci/packages
bash scripts/validate.sh tap-ci/packages
brew livecheck --tap tap-ci/packages
brew untrust --tap tap-ci/packages
brew untap tap-ci/packages
```

在干净的 macOS 测试环境中，可以给验证脚本传入 `--install`，执行安装和卸载测试。手动更新运行 `ruby scripts/update-clash-verge-rev.rb`，核对 `git diff` 后提交 PR。

两个安装包的字节校验使用 GitHub Releases API 提供的 SHA-256。审查更新时同时阅读上游发布说明并查看两架构的验证结果。发布后如需撤回配方更新，可通过 PR revert 对应提交。
