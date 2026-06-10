#Requires -Version 5.1
<#
  Unified Odysseus Windows launcher.

  Preferred usage:
    .\odysseus run -Launch native -Host 127.0.0.1 -Port 7000
    .\odysseus # Same as above (uses defaults)
    .\odysseus update -Launch docker
    .\odysseus add-to-path
    .\odysseus remove-from-path
    .\odysseus add-autostart
    .\odysseus remove-autostart

  Backward-compatible aliases are accepted via legacy flags.
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet("run", "update", "add-to-path", "remove-from-path", "add-autostart", "remove-autostart", "help")]
    [string]$Command = "run",

    [Parameter(Position = 1)]
    [ValidateSet("run", "update", "add-to-path", "remove-from-path", "add-autostart", "remove-autostart", "help")]
    [string]$SubCommand,

    [ValidateSet("native", "docker", "docker-nvidia", "docker-amd")]
    [string]$Launch = "native",

    [int]$Port = 7000,

    [Alias("Host")]
    [ValidatePattern('^(localhost|(?=.{1,253}$)([A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*|(?:\d{1,3}\.){3}\d{1,3})$')]
    [string]$BindHost = "127.0.0.1",

    # Legacy compatibility flags
    [switch]$Update,
    [switch]$AddToPath,
    [switch]$RemoveFromPath,
    [switch]$AddAutostart,
    [switch]$RemoveAutostart,
    [switch]$Help
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

function Write-Step($msg) {
    Write-Host ""
    Write-Host ("==> " + $msg) -ForegroundColor Cyan
}

function Fail($msg) {
    Write-Host ""
    Write-Host ("ERROR: " + $msg) -ForegroundColor Red
    exit 1
}

function Show-CommandHelp {
    param (
        [string]$Name,
        [string]$Description,
        [string[]]$Options,
        [string[]]$Examples
    )

@"
Odysseus Windows launcher

Usage:
  .\odysseus $Name [options]

Description:
  $Description

Options:
$($Options -join "`n")

Examples:
$($Examples -join "`n")
"@ | Write-Host
}

function Show-NoOptionsHelp($Name, $Description) {
    Show-CommandHelp -Name $Name `
        -Description $Description `
        -Options @(
            "(none)"
        ) `
        -Examples @(
            ".\odysseus $Name"
        )
}

function Show-Help($SubCommand) {
    switch ($SubCommand) {

        "run" {
            Show-CommandHelp -Name "run" `
                -Description "Create/refresh environment and run the app" `
                -Options @(
                    "-Launch native|docker|docker-nvidia|docker-amd   Default: native",
                    "-Host <host>                                     Default: 127.0.0.1",
                    "-Port <port>                                     Default: 7000",
                    "-OpenBrowser                                     Open browser window"
                ) `
                -Examples @(
                    ".\odysseus run",
                    ".\odysseus run -Launch docker -Port 8080"
                )
        }

        "update" {
            Show-NoOptionsHelp -Name "update" `
                -Description "Pull latest changes and refresh dependencies" `
        }

        "add-autostart" {
            Show-CommandHelp -Name $SubCommand `
                -Description "Register Windows Scheduled Task at user logon" `
                -Options @(
                    "-Launch native|docker|docker-nvidia|docker-amd     Default: native",
                    "-Host <host>                                       Default: 127.0.0.1",
                    "-Port <port>                                       Default: 7000"
                ) `
                -Examples @(
                    ".\odysseus $SubCommand",
                    ".\odysseus $SubCommand -Host 0.0.0.0 -Port 8080"
                )
        }

        "remove-autostart" {
            Show-NoOptionsHelp -Name $SubCommand `
                -Description "Remove Windows Scheduled Task"
        }

        "add-to-path" {
            Show-NoOptionsHelp -Name $SubCommand `
                -Description "Add this repo path to User PATH"
        }

        "remove-from-path" {
            Show-NoOptionsHelp -Name $SubCommand `
                -Description "Remove this repo path from User PATH"
        }

        default {
@"
Odysseus Windows launcher

Usage:
  .\odysseus <command> [options]

Commands:
  run               Run the app
  update            Update app and dependencies
  add-to-path       Add repo to PATH
  remove-from-path  Remove repo from PATH
  add-autostart     Enable autostart
  remove-autostart  Disable autostart
  help              Show help

Get command-specific help:
  .\odysseus help run
  .\odysseus run help
"@ | Write-Host
        }
    }
}

function Find-GitBash {
    $cmd = Get-Command bash -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $roots = @()
    foreach ($name in @("ProgramFiles", "ProgramW6432", "ProgramFiles(x86)", "LocalAppData")) {
        $base = [Environment]::GetEnvironmentVariable($name)
        if ($base) { $roots += (Join-Path $base "Git") }
    }
    $roots += @("C:\Program Files\Git", "C:\Program Files (x86)\Git")

    foreach ($root in ($roots | Select-Object -Unique)) {
        foreach ($relative in @("bin\bash.exe", "usr\bin\bash.exe")) {
            $candidate = Join-Path $root $relative
            if (Test-Path $candidate) { return $candidate }
        }
    }
    return $null
}

function Get-PythonVersionText($launcher, $launcherArgs) {
    try {
        return (& $launcher @launcherArgs -c "import sys; print('.'.join(map(str, sys.version_info[:3])))" 2>$null).Trim()
    } catch {
        return $null
    }
}

function Resolve-Python {
    Write-Step "Checking for Python"

    $pyExe = $null
    $pyArgs = @()
    $pyVersion = $null

    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        foreach ($v in @("-3.13", "-3.12", "-3.11")) {
            $ver = Get-PythonVersionText $pyLauncher.Source @($v)
            if ($ver) {
                $pyExe = $pyLauncher.Source
                $pyArgs = @($v)
                $pyVersion = $ver
                break
            }
        }
    }

    if (-not $pyExe) {
        $pythonCmd = Get-Command python -ErrorAction SilentlyContinue
        if ($pythonCmd) {
            $ver = Get-PythonVersionText $pythonCmd.Source @()
            if ($ver) {
                $versionParts = $ver.Split('.')
                $major = [int]$versionParts[0]
                $minor = [int]$versionParts[1]
                if ($major -gt 3 -or ($major -eq 3 -and $minor -ge 11)) {
                    $pyExe = $pythonCmd.Source
                    $pyVersion = $ver
                }
            }
        }
    }

    if (-not $pyExe) {
        Fail "Couldn't find Python 3.11+ for Windows setup. Install Python 3.11+ from https://www.python.org/downloads/, then re-run this script."
    }

    $pythonLabel = ("Using Python {0}: {1} {2}" -f $pyVersion, $pyExe, ($pyArgs -join ' ')).TrimEnd()
    Write-Host $pythonLabel

    return @{
        Exe = $pyExe
        Args = $pyArgs
    }
}

function Ensure-NativeRuntime {
    $py = Resolve-Python
    $venvPy = Join-Path $PSScriptRoot "venv\Scripts\python.exe"

    if (-not (Test-Path $venvPy)) {
        Write-Step "Creating virtual environment (venv)"
        & $py.Exe @($py.Args) -m venv venv
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $venvPy)) { Fail "Failed to create the virtual environment." }
    } else {
        Write-Host "venv already exists - skipping creation."
    }

    Write-Step "Installing dependencies"
    & $venvPy -m pip install --upgrade pip --quiet | Out-Host
    & $venvPy -m pip install -r requirements.txt | Out-Host
    if ($LASTEXITCODE -ne 0) { Fail "Dependency install failed. Scroll up for the pip error." }

    Write-Step "Running first-time setup"
    & $venvPy setup.py | Out-Host
    if ($LASTEXITCODE -ne 0) { Fail "setup.py failed." }

    if (-not (Find-GitBash)) {
        Write-Host ""
        Write-Host "NOTE: Git Bash (bash.exe) was not found on PATH." -ForegroundColor Yellow
        Write-Host "      Core app works without it. For full Cookbook/agent-shell parity:" -ForegroundColor Yellow
        Write-Host "      https://git-scm.com/download/win" -ForegroundColor Yellow
    }

    return $venvPy
}

function Resolve-DockerComposeArgs {
    param([string]$RequestedLaunch)

    if ($RequestedLaunch -eq "docker-amd") {
        Fail "docker-amd is not supported on Windows. ROCm Docker requires Linux kernel devices (/dev/kfd). Use: .\odysseus run -Launch native"
    }

    if ($RequestedLaunch -eq "docker-nvidia") {
        return @("-f", "docker-compose.yml", "-f", "docker/gpu.nvidia.yml")
    }

    if ($RequestedLaunch -eq "docker") {
        $hasNvidia = $false

        $nvidiaCmd = Get-Command nvidia-smi -ErrorAction SilentlyContinue
        if ($nvidiaCmd) {
            & $nvidiaCmd.Source 1>$null 2>$null
            if ($LASTEXITCODE -eq 0) { $hasNvidia = $true }
        }

        if ($hasNvidia) {
            Write-Host "NVIDIA GPU detected - using docker/gpu.nvidia.yml"
            return @("-f", "docker-compose.yml", "-f", "docker/gpu.nvidia.yml")
        }

        Write-Host "No NVIDIA Docker runtime detected - using CPU docker-compose.yml"
    }

    return @("-f", "docker-compose.yml")
}

function Invoke-Run {
    param([string]$RequestedLaunch, [string]$BindHost, [int]$BindPort)

    if ($RequestedLaunch -eq "native") {
        $venvPy = Ensure-NativeRuntime
        Write-Step ("Odysseus available at http://{0}:{1}" -f $BindHost, $BindPort)
        Write-Host "Press Ctrl+C to stop."
        Write-Host ""

        & $venvPy -m uvicorn app:app --host $BindHost --port $BindPort
        
        return
    }
    
    Write-Step "Starting Docker deployment"

    # Only set APP_BIND if user explicitly wants it network-accessible
    if ($BindHost -eq "0.0.0.0") {
        $env:APP_BIND = "0.0.0.0"
    } elseif ($BindHost -ne "127.0.0.1") {
        Fail "Docker launch on Windows supports -Host values of 127.0.0.1 or 0.0.0.0 only. Received: $BindHost"
    }

    $env:APP_PORT = $BindPort

    $composeArgs = Resolve-DockerComposeArgs -RequestedLaunch $RequestedLaunch

    docker compose @composeArgs up -d

    if ($LASTEXITCODE -ne 0) { Fail "docker compose up failed." }

    Write-Host "Docker services started."
    Write-Step ("Odysseus available at http://{0}:{1}" -f $BindHost, $BindPort)
}

function Invoke-Update {
    param([string]$RequestedLaunch)

    Write-Step "Pulling latest code"
    git pull --ff-only
    if ($LASTEXITCODE -ne 0) { Fail "git pull --ff-only failed. Resolve local branch state and retry." }

    $nativeVenvPy = $null
    if ($RequestedLaunch -eq "native") {
        $nativeVenvPy = Ensure-NativeRuntime
        Write-Step "Refreshing dependencies"
        & $nativeVenvPy -m pip install -r requirements.txt | Out-Host
        if ($LASTEXITCODE -ne 0) { Fail "Dependency refresh failed." }

        return
    }
    
    Write-Step "Rebuilding Docker services"

    $composeArgs = Resolve-DockerComposeArgs -RequestedLaunch $RequestedLaunch

    docker compose @composeArgs up -d --build
    
    if ($LASTEXITCODE -ne 0) { Fail "docker compose up -d --build failed." }

    Write-Step "Pruning dangling Docker images"
    docker image prune -f
    if ($LASTEXITCODE -ne 0) { Fail "docker image prune failed." }
}

function Add-ToPath {
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $parts = @()
    if ($userPath) { $parts = $userPath.Split(';') | Where-Object { $_ -and $_.Trim() } }

    foreach ($p in $parts) {
        if ($p.TrimEnd('\\').ToLowerInvariant() -eq $PSScriptRoot.TrimEnd('\\').ToLowerInvariant()) {
            Write-Host "Path already present in User PATH: $PSScriptRoot"
            return
        }
    }

    $newPath = if ($userPath) { "$userPath;$PSScriptRoot" } else { $PSScriptRoot }
    [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
    Write-Host "Added to User PATH: $PSScriptRoot"
    Write-Host "Open a new shell to pick up the updated PATH."
}

function Remove-FromPath {
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not $userPath) {
        Write-Host "User PATH is empty; nothing to remove."
        return
    }

    $parts = $userPath.Split(';') | Where-Object { $_ -and $_.Trim() }
    $filtered = @()
    foreach ($p in $parts) {
        if ($p.TrimEnd('\\').ToLowerInvariant() -ne $PSScriptRoot.TrimEnd('\\').ToLowerInvariant()) {
            $filtered += $p
        }
    }

    [Environment]::SetEnvironmentVariable("Path", ($filtered -join ';'), "User")
    Write-Host "Removed from User PATH (if present): $PSScriptRoot"
}

function Add-Autostart {
    $taskName = "OdysseusLauncher"
    $pwsh = (Get-Command pwsh -ErrorAction SilentlyContinue)
    $shellExe = if ($pwsh) { $pwsh.Source } else { "powershell.exe" }

    $scriptPath = Join-Path $PSScriptRoot "odysseus.ps1"
    $argString = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" run -Launch `"$Launch`" -BindHost `"$BindHost`" -Port `"$Port`""
    $taskRun = "`"$shellExe`" $argString"

    schtasks /Create /TN $taskName /SC ONLOGON /TR $taskRun /F | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "Failed to register scheduled task '$taskName'." }
    Write-Host "Autostart task registered: $taskName"
}

function Remove-Autostart {
    $taskName = "OdysseusLauncher"
    schtasks /Delete /TN $taskName /F | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Autostart task '$taskName' not found (or already removed)."
        return
    }
    Write-Host "Autostart task removed: $taskName"
}

# Map legacy flags to subcommands when explicitly requested
if ($Update) { $Command = "update" }
if ($AddToPath) { $Command = "add-to-path" }
if ($RemoveFromPath) { $Command = "remove-from-path" }
if ($AddAutostart) { $Command = "add-autostart" }
if ($RemoveAutostart) { $Command = "remove-autostart" }
if ($Help) { $SubCommand = "help" }

if ($SubCommand -eq "help") {
    $SubCommand = $Command
    $Command = "help"
}

switch ($Command) {
    "run" {
        Invoke-Run -RequestedLaunch $Launch -BindHost $BindHost -BindPort $Port
    }
    "update" {
        Invoke-Update -RequestedLaunch $Launch
    }
    "add-to-path" {
        Add-ToPath
    }
    "remove-from-path" {
        Remove-FromPath
    }
    "add-autostart" {
        Add-Autostart
    }
    "remove-autostart" {
        Remove-Autostart
    }
    "help" {
        Show-Help $SubCommand
        exit 0
    }
    default {
        Show-Help $SubCommand
        exit 1
    }
}