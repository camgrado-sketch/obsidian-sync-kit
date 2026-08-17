[CmdletBinding()]
param(
    [ValidateSet('Sync', 'CreatePR')]
    [string]$Action = 'Sync',
    [string]$RepoPath = 'C:\Users\76526\Documents\obsidian-knowledge-base',
    [string]$CommitMessage = 'docs: update knowledge base notes',
    [string]$PullRequestTitle = 'docs: update knowledge base notes',
    [string]$PullRequestBody = 'Updates from the local Obsidian knowledge base.',
    [switch]$IncludeObsidianGraph
)

$ErrorActionPreference = 'Stop'
$repo = [System.IO.Path]::GetFullPath($RepoPath)
$logDirectory = Join-Path $env:LOCALAPPDATA 'ObsidianGitSync'
$logFile = Join-Path $logDirectory 'sync.log'
$mutex = New-Object System.Threading.Mutex($false, 'ObsidianKnowledgeBaseGitSync')
$hasMutex = $false

function Write-Log {
    param([string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Message
    Write-Host $line
    Add-Content -LiteralPath $logFile -Value $line -Encoding utf8
}

function Invoke-Git {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
    & git '-c' "safe.directory=$repo" '-C' $repo @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Git command failed (exit code $LASTEXITCODE): git $($Arguments -join ' ')" }
}

function Get-DefaultBranch {
    $remoteHead = (& git '-c' "safe.directory=$repo" '-C' $repo symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>$null).Trim()
    if ($LASTEXITCODE -eq 0 -and $remoteHead -match '^origin/(.+)$') { return $Matches[1] }
    return 'main'
}

function Get-GitHubRepoSlug {
    $origin = (Invoke-Git config --get remote.origin.url).Trim()
    if ($origin -match 'github\.com[/:]([^/]+)/(.+?)(?:\.git)?$') {
        return "$($Matches[1])/$($Matches[2])"
    }
    throw "The origin remote is not a GitHub repository: $origin"
}

function Sync-Repository {
    $changes = & git '-c' "safe.directory=$repo" '-C' $repo status --porcelain
    if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect repository status.' }
    $stashed = $false
    if ($changes) {
        $stashName = 'codex-sync-safety-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Write-Log 'Local changes found; temporarily saving them before sync.' 'WARN'
        Invoke-Git stash push --include-untracked -m $stashName
        $stashed = $true
    }

    try {
        Write-Log "Checking for updates in $repo"
        Invoke-Git fetch --prune
        $before = (& git '-c' "safe.directory=$repo" '-C' $repo rev-parse --short HEAD).Trim()
        Invoke-Git pull --ff-only
        $after = (& git '-c' "safe.directory=$repo" '-C' $repo rev-parse --short HEAD).Trim()
        if ($before -eq $after) { Write-Log "Already up to date ($after)." }
        else { Write-Log "Sync complete: $before -> $after." }
    }
    finally {
        if ($stashed) {
            Write-Log 'Restoring local changes.'
            & git '-c' "safe.directory=$repo" '-C' $repo stash pop
            if ($LASTEXITCODE -ne 0) {
                throw 'Remote updates were pulled, but restoring local changes reported a conflict. Your changes remain in Git stash.'
            }
        }
    }
}

function Create-PullRequest {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw 'GitHub CLI (gh) is not installed or is not available in PATH.'
    }
    $status = & git '-c' "safe.directory=$repo" '-C' $repo status --porcelain
    if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect repository status.' }
    if (-not $status) {
        Write-Log 'No local changes to include in a pull request.' 'WARN'
        exit 2
    }

    $baseBranch = Get-DefaultBranch
    $githubRepo = Get-GitHubRepoSlug
    $branch = (& git '-c' "safe.directory=$repo" '-C' $repo branch --show-current).Trim()
    if ($branch -eq $baseBranch) {
        $branch = 'notes/' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Invoke-Git switch -c $branch
        Write-Log "Created branch $branch"
    }

    # Pass Git flags as a single array. Otherwise PowerShell can interpret
    # Git's `-A` flag as an abbreviated parameter of Invoke-Git.
    if ($IncludeObsidianGraph) { Invoke-Git -Arguments @('add', '-A') }
    else { Invoke-Git -Arguments @('add', '-A', '--', '.', ':(exclude).obsidian/graph.json') }

    & git '-c' "safe.directory=$repo" '-C' $repo diff --cached --quiet
    if ($LASTEXITCODE -eq 0) {
        Write-Log 'No changes were staged. The only change may be .obsidian/graph.json, which is excluded by default.' 'WARN'
        exit 2
    }
    if ($LASTEXITCODE -ne 1) { throw 'Unable to inspect staged changes.' }

    Invoke-Git commit -m $CommitMessage
    Invoke-Git push -u origin $branch

    # `gh pr view` returns a non-zero exit code when no PR exists yet. That is
    # expected here, so prevent ErrorActionPreference from stopping execution
    # before `gh pr create` can run.
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $existingUrl = (& gh pr view $branch --repo $githubRepo --json url --jq .url 2>$null).Trim()
        $prViewExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($prViewExitCode -eq 0 -and $existingUrl) {
        Write-Log "Branch pushed; existing pull request: $existingUrl"
        return
    }

    $url = (& gh pr create --repo $githubRepo --draft --base $baseBranch --head $branch --title $PullRequestTitle --body $PullRequestBody).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'GitHub pull request creation failed.' }
    Write-Log "Draft pull request created: $url"
}

try {
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    $hasMutex = $mutex.WaitOne(0)
    if (-not $hasMutex) { Write-Log 'Another knowledge-base operation is already running; this run was skipped.' 'WARN'; exit 0 }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git is not installed or is not available in PATH.' }
    if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) { throw "Not a Git repository: $repo" }

    if ($Action -eq 'Sync') { Sync-Repository } else { Create-PullRequest }
    exit 0
}
catch {
    Write-Log $_.Exception.Message 'ERROR'
    exit 1
}
finally {
    if ($hasMutex) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
