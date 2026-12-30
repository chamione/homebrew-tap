# 部署与维护

## 首次发布

在 GitHub 上创建一个空的 `homebrew-tap` 仓库，默认分支使用 `main`。公开仓库可直接通过 `brew tap 用户名/tap` 添加。私有仓库需要 Mac 上的 Git 凭据及显式远程地址，例如 `brew tap 用户名/tap git@github.com:用户名/homebrew-tap.git`。

在 Windows PowerShell 中运行以下命令。将用户名替换成实际仓库所有者，并使用有推送权限的 GitHub 凭据。

```powershell
Set-Location 'F:\1_Project\homebrew'
$owner = 'YOUR_GITHUB_USERNAME'
git remote add origin "https://github.com/$owner/homebrew-tap.git"
git push -u origin main
```

## GitHub Actions 权限

1. 在仓库的 **Settings → Actions → General** 启用 Actions。使用内置令牌时，开启 **Allow GitHub Actions to create and approve pull requests**。工作流会申请 `contents: write` 和 `pull-requests: write`，其他工作流使用只读权限。
2. 可选配置 `TAP_UPDATE_TOKEN`。如果希望机器人 PR 的验证自动运行，或仓库策略禁止内置令牌创建 PR，可在 **Settings → Secrets and variables → Actions** 添加仅授权本仓库的 fine-grained PAT，权限设为 **Contents: Read and write** 和 **Pull requests: Read and write**。使用内置令牌创建的 PR 可能需要在 PR 页面点 **Approve and run workflows**。[GitHub 的触发规则](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)
3. 推送后在 **Actions** 页面手动运行 **Livecheck** 和 **Propose Clash Verge Rev update**，并查看两种架构的 **Validate packages** 结果。可在 `main` 的分支规则中将两个验证任务设为必需检查。
4. 在 [VirusTotal](https://www.virustotal.com/gui/my-apikey) 注册免费账号并复制 API key，在 **Settings → Secrets and variables → Actions** 添加仓库 Secret `VIRUSTOTAL_API_KEY`。免费公共 API 每天有查询和上传配额，足够本仓库每日和每次 PR 的检查。没有配置此 Secret 时，VirusTotal 任务会给出明确提示并失败；不要求它通过时可暂不把该任务设为必需检查。

Livecheck 每天北京时间 09:19 运行，更新任务每天北京时间 09:47 运行，GitHub 可能延后启动。无更新时任务直接结束。新版本沿用版本专属分支，同一版本已有 PR 时会跳过，关闭过的 PR 可以由维护者重新打开。若上游更改命名规则、缺少 DMG 或摘要、或者校验不符，任务会失败并保留当前版本。查看日志并核对上游，再修改 Cask 或更新脚本。

GitHub 托管的 macOS arm64 runner 在高峰期可能排队较久，排队约 15 分钟仍未分配到机器时，GitHub 会直接取消任务（job 结论为 `cancelled`，没有任何步骤记录，注解为 `The job was not acquired by Runner of type hosted even after multiple attempts`）。这个等待时间无法在工作流里修改，`timeout-minutes` 也不影响排队。因此 [Retry cancelled runs](.github/workflows/retry-cancelled.yml) 会在计划运行的 Livecheck 或推送到 `main` 的 Validate packages 失败后检查是否属于这种情况：只有所有未成功、未跳过的 job 都从未分配到 runner（`runner_id` 为 0）时才重试，在 Linux runner 上按逐步加长的间隔重新触发原工作流（以 `workflow_dispatch` 运行，标题为 `原工作流名 (retry of 原运行 ID)`），直到某次成功、失败于真实步骤，或从开始重试起累计 2 小时后报错结束。重试运行不会再次触发重试流程；已经分配到 runner 后才失败的运行（例如真实校验失败）不会被重试；PR 触发的验证不会被自动重试。该工作流使用内置 `GITHUB_TOKEN` 的 `actions: write` 权限，不需要额外 Secret。

## VirusTotal 检测

`scripts/check-virustotal.rb` 读取 `Casks/` 和 `Formula/` 中的包定义，从 `url` 和 `sha256` 得到每个架构对应的下载地址与摘要，然后：

1. 用 SHA-256 查询 `GET /files/{sha256}`。如果 VirusTotal 已有该文件的报告，直接读取 `last_analysis_stats` 和 `last_analysis_results`，不下载也不上传。
2. 如果没有报告（404），按 `url` 下载文件并核对 SHA-256，与 Cask 定义不一致时直接失败。核对通过后上传到 `POST /files`；超过 32 MB 的文件（当前两个 DMG 都超过）先通过 `GET /files/upload_url` 获取一次性上传地址，再上传。
3. 上传后轮询 `GET /analyses/{id}` 直到状态为 `completed`，默认最多等待 20 分钟，遇到 429/5xx 会按 `Retry-After` 或退避重试。

判定规则：`malicious` 数量大于 `VIRUSTOTAL_MAX_MALICIOUS`（默认 `0`）时任务失败，并在日志中输出 `::error` 注释；`suspicious` 只输出 `::warning` 警告，不使任务失败。每次运行的统计表、SHA-256 报告链接和逐引擎检测明细会写入 Actions 的 Job Summary。

注意：

- 上传和查询的内容会进入 VirusTotal 的公开数据集，任何人都能通过 SHA-256 查看报告。这里只提交公开的发布包，不要用于私有或含敏感信息的文件。
- 免费公共 API 无法下载文件，也不支持私有扫描。若上游文件从未被任何人提交过，首次检查会消耗上传配额；之后版本如果已被其他用户提交，则只消耗查询配额。
- 工作流只在 PR 来自本仓库分支时运行，Fork 的 PR 拿不到 Secret，会被跳过；维护者可在 Actions 页面手动运行 **VirusTotal**。
- 上游发布的安装包偶尔可能被个别引擎误报，导致 `malicious` 大于 0。此时先打开报告链接核对具体引擎和结果；确认是误报后，可在工作流中临时为 `ruby scripts/check-virustotal.rb` 设置 `VIRUSTOTAL_MAX_MALICIOUS` 或手动放行，但不要把阈值长期调高。
- 每个架构的 DMG 都会单独查询；工作流设置了 `contents: read`，只读仓库，不会修改 PR。

本地运行需要 Ruby（使用标准库）和 `curl`：

```bash
ruby -c scripts/check-virustotal.rb
VIRUSTOTAL_API_KEY=... ruby scripts/check-virustotal.rb Casks/clash-verge-rev.rb
```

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
