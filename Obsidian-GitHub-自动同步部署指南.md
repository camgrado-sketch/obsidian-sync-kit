# Obsidian GitHub 自动同步部署指南

本文用于在一台新的 Windows 电脑上部署 Obsidian 知识库的 GitHub 自动同步。部署完成后，运行一个 PowerShell 脚本即可安全拉取远端更新。

## 1. 适用范围与安全边界

- 本文的“同步”只从 GitHub 拉取更新，不会执行 `push`、`merge`、`rebase`、`reset` 或强推。
- 同步脚本使用 `git pull --ff-only`，只有能够快进更新时才会拉取；远端与本地发生分叉时会报错停止。
- 如果存在本地未提交改动，脚本会先创建一个包含未跟踪文件的临时 Git stash；拉取完成后再恢复。恢复冲突时，stash 会保留，必须由知识库负责人决定如何处理，不能自动覆盖。
- 不要把 Token、密码或其他私密凭据写进仓库或脚本。

## 2. 前置条件

每位使用者需要：

1. Windows 10 或 Windows 11。
2. 安装 Git for Windows，并确保在 PowerShell 中执行 `git --version` 能显示版本号。
3. 安装 Obsidian（可选，但通常用于打开该知识库）。
4. 有目标 GitHub 仓库的读取权限；私有仓库还需要完成 GitHub 身份认证。
5. 一个本地知识库目录，例如：`C:\Users\<用户名>\Documents\obsidian-knowledge-base`。

建议每台电脑使用自己的 Windows 账户保存知识库，不要把仓库放在受其他账户或管理员账户所有的目录中。

## 3. 首次部署 Git 仓库

在 PowerShell 中执行，替换仓库地址与本地路径：

```powershell
git clone https://github.com/<组织或用户名>/<仓库名>.git "C:\Users\<用户名>\Documents\obsidian-knowledge-base"
```

进入目录后检查：

```powershell
Set-Location "C:\Users\<用户名>\Documents\obsidian-knowledge-base"
git remote get-url origin
git branch --show-current
git status --short
```

应确认 `origin` 指向预期仓库，当前分支为默认分支（通常为 `main`）。

### GitHub 认证

私有仓库首次访问时，Git 可能要求登录。推荐使用 GitHub CLI：

```powershell
gh auth login
```

或者按 Git 的提示在浏览器中完成 GitHub 登录。认证信息由系统或 Git 凭据管理器保存；不要把个人访问令牌复制到笔记、脚本或仓库配置中。

## 4. 安装自动同步脚本

将 `Sync-ObsidianKnowledgeBase.ps1` 放到一个稳定位置，例如：

```text
C:\Users\<用户名>\Documents\Sync-ObsidianKnowledgeBase.ps1
```

脚本的默认知识库路径为：

```text
C:\Users\76526\Documents\obsidian-knowledge-base
```

在其他电脑上，应将脚本内 `RepoPath` 的默认值改为该电脑的实际知识库路径，或在运行时显式传入路径：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\<用户名>\Documents\Sync-ObsidianKnowledgeBase.ps1" -RepoPath "C:\Users\<用户名>\Documents\obsidian-knowledge-base"
```

脚本会把日志写入：

```text
%LOCALAPPDATA%\ObsidianGitSync\sync.log
```

## 5. Windows 权限配置

运行脚本的 Windows 账户必须能够：

- 读取和写入本地知识库目录；
- 读取 `.git` 目录；
- 在 `%LOCALAPPDATA%\ObsidianGitSync\` 创建和写入 `sync.log`。

若出现“Access to the path ... sync.log is denied”，请在文件资源管理器中：

1. 打开 `%LOCALAPPDATA%`，找到 `ObsidianGitSync`。
2. 右键“属性”→“安全”→“编辑”。
3. 为**实际运行同步脚本的账户**授予“修改”权限（“完全控制”也可，但通常没有必要）。
4. 将权限应用到该文件夹、子文件夹和文件。

在受限自动化环境中，实际账户可能不是你的日常登录账户；应以运行日志或 `whoami` 的输出为准。例如：

```powershell
whoami
```

不要删除 `SYSTEM`、`Administrators` 或自己的既有权限条目。

### Git 的“dubious ownership”提示

若 Git 提示仓库所有者与当前账户不一致，先确认该目录确实可信。确认后，可为当前用户信任该单一仓库：

```powershell
git config --global --add safe.directory "C:/Users/<用户名>/Documents/obsidian-knowledge-base"
```

更稳妥的长期做法是：让知识库目录归实际使用者所有，避免跨 Windows 账户、管理员账户或共享目录创建仓库。

## 6. 日常同步

关闭可能正在大量写入配置的 Obsidian 窗口后，在 PowerShell 中运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\<用户名>\Documents\Sync-ObsidianKnowledgeBase.ps1"
```

脚本会：

1. 检查 Git 与本地仓库是否可用；
2. 检查是否已有另一项同步任务在运行；
3. 如有本地改动，创建带时间戳的安全 stash；
4. 执行 `git fetch --prune`；
5. 执行 `git pull --ff-only`；
6. 恢复本地改动，并在日志中记录结果。

查看日志：

```powershell
Get-Content "$env:LOCALAPPDATA\ObsidianGitSync\sync.log" -Tail 50
```

## 7. 出错时如何处理

| 现象 | 应做事项 | 不要做 |
| --- | --- | --- |
| 本地有未提交改动 | 让脚本完成 stash 与恢复；若恢复失败，保留 stash 并请负责人处理 | `reset --hard`、删除文件、手动清空 stash |
| `pull --ff-only` 失败或本地分叉 | 停止并比较本地与远端历史 | 自动 merge 或 rebase |
| stash 恢复冲突 | 保留当前工作区与 stash，先比较冲突文件 | 直接覆盖、丢弃或自动解决 |
| GitHub 认证/网络失败 | 检查网络、仓库权限与登录状态后重试 | 修改远端地址或强推 |
| `sync.log` 无写入权限 | 修复实际运行账户对日志目录的“修改”权限 | 把日志目录设为所有人可写 |

## 8. 可选：提交本地知识库改动并创建 PR

该脚本也支持 `CreatePR`，它会在默认分支上创建时间戳 `notes/` 分支、提交已有本地改动、推送并创建草稿 PR：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\<用户名>\Documents\Sync-ObsidianKnowledgeBase.ps1" -Action CreatePR
```

默认会排除 `.obsidian/graph.json`，避免个人图谱视图被提交。仅在明确需要共享该文件时，才加上 `-IncludeObsidianGraph`。

使用前应先确认改动范围；创建 PR 不等同于自动合并，仍须由知识库负责人审核和合并。

## 9. 部署验收清单

- [ ] `git --version` 正常。
- [ ] 能访问目标 GitHub 仓库。
- [ ] `origin` 指向正确仓库，当前为默认分支。
- [ ] 同步脚本的 `RepoPath` 正确。
- [ ] 实际运行账户拥有知识库和日志目录的写入权限。
- [ ] 执行同步脚本后，日志显示 `Already up to date` 或 `Sync complete`。
- [ ] 有本地改动时，确认脚本可以安全恢复；如发生冲突，stash 被保留且未丢失数据。
