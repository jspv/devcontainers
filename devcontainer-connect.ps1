#!/usr/bin/env pwsh
#
# devcontainer-connect.ps1
#
# Connects to the running devcontainer for the current directory.
# Reads .devcontainer/devcontainer.json to identify the container,
# then execs into it via podman.
#
# USAGE:
#
#   PS> .\devcontainer-connect.ps1
#   # => connects to the devcontainer for the current directory
#
#   PS> .\devcontainer-connect.ps1 /path/to/project
#   # => connects to the devcontainer for the given directory

param(
    [Parameter(Position = 0)]
    [string]$TargetPath
)

$ErrorActionPreference = 'Stop'

function Die([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 1
}

# -- resolve target dir --------------------------------------------------------

if (-not $TargetPath) { $TargetPath = $PWD.Path }
if (-not (Test-Path $TargetPath -PathType Container)) { Die "directory not found: $TargetPath" }
$TargetPath = (Resolve-Path $TargetPath).Path

# -- read devcontainer.json ----------------------------------------------------

$JsonPath = Join-Path $TargetPath '.devcontainer\devcontainer.json'
if (-not (Test-Path $JsonPath)) { Die "no .devcontainer/devcontainer.json found in $TargetPath" }

$JsonContent = Get-Content $JsonPath -Raw

# Extract remoteUser (default: dev)
$remoteUserMatch = [regex]::Match($JsonContent, '"remoteUser"\s*:\s*"([^"]+)"')
$RemoteUser = if ($remoteUserMatch.Success) { $remoteUserMatch.Groups[1].Value } else { 'dev' }

# Extract hostname from runArgs
$hostnameMatch = [regex]::Match($JsonContent, '"--hostname=([^"]+)"')
$HostnameVal = if ($hostnameMatch.Success) { $hostnameMatch.Groups[1].Value } else { '' }

# Extract workspaceMount source path
$wsMountMatch = [regex]::Match($JsonContent, '"workspaceMount"[^"]*"source=([^,]+)')
$WorkspaceSrc = if ($wsMountMatch.Success) { $wsMountMatch.Groups[1].Value } else { '' }

# Extract image name (image mode only; absent in build/copy mode)
$imageMatch = [regex]::Match($JsonContent, '"image"\s*:\s*"([^"]+)"')
$Image = if ($imageMatch.Success) { $imageMatch.Groups[1].Value } else { '' }

# Extract home volume name and target path
$homeVolMatch = [regex]::Match($JsonContent, '"source"\s*:\s*"(home-[^"]+)"')
$HomeVolume = if ($homeVolMatch.Success) { $homeVolMatch.Groups[1].Value } else { '' }

$homeVolObjMatch = [regex]::Match($JsonContent, '(?s)\{[^{}]*"source"\s*:\s*"home-[^"]+[^{}]*\}')
$HomeVolumeTarget = '/home/dev'
if ($homeVolObjMatch.Success) {
    $tgtMatch = [regex]::Match($homeVolObjMatch.Value, '"target"\s*:\s*"([^"]+)"')
    if ($tgtMatch.Success) { $HomeVolumeTarget = $tgtMatch.Groups[1].Value }
}

# Extract workspaceFolder
$wsFolderMatch = [regex]::Match($JsonContent, '"workspaceFolder"\s*:\s*"([^"]+)"')
$WorkspaceFolder = if ($wsFolderMatch.Success) { $wsFolderMatch.Groups[1].Value } else { '' }

# Build env args from remoteEnv in devcontainer.json, then override with
# the actual host TERM and always inject login identity vars.
$EnvArgs = @()
$remoteEnvMatch = [regex]::Match($JsonContent, '(?s)"remoteEnv"\s*:\s*\{([^}]*)\}')
if ($remoteEnvMatch.Success) {
    $envPairs = [regex]::Matches($remoteEnvMatch.Groups[1].Value, '"([^"]+)"\s*:\s*"([^"]*)"')
    foreach ($pair in $envPairs) {
        $EnvArgs += @('-e', "$($pair.Groups[1].Value)=$($pair.Groups[2].Value)")
    }
}
$termVal = if ($env:TERM) { $env:TERM } else { 'xterm-256color' }
$EnvArgs += @('-e', "TERM=$termVal", '-e', "USER=$RemoteUser", '-e', "LOGNAME=$RemoteUser")

# -- find the container --------------------------------------------------------

if (-not (Get-Command podman -ErrorAction SilentlyContinue)) { Die "podman not found" }

$CID = $null

# Strategy 1: container name matches hostname
$CID = $null
if ($HostnameVal) {
    $CID = & podman ps -q --filter "name=^${HostnameVal}$" 2>$null | Select-Object -First 1
}

# Strategy 2: VS Code Dev Containers label
if (-not $CID) {
    $CID = & podman ps -q --filter "label=devcontainer.local_folder=$TargetPath" 2>$null |
        Select-Object -First 1
}

# Strategy 3: running container with a bind mount whose source is TargetPath
if (-not $CID) {
    $CID = & podman ps -q 2>$null | ForEach-Object {
        $id = $_
        $sources = & podman inspect $id --format '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' 2>$null
        if ($sources -contains $TargetPath) { $id }
    } | Select-Object -First 1
}

# Strategy 4: match by workspaceMount source from devcontainer.json
if (-not $CID -and $WorkspaceSrc -and $WorkspaceSrc -ne $TargetPath) {
    $CID = & podman ps -q 2>$null | ForEach-Object {
        $id = $_
        $sources = & podman inspect $id --format '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' 2>$null
        if ($sources -contains $WorkspaceSrc) { $id }
    } | Select-Object -First 1
}

# Strategy 5: match by hostname
if (-not $CID -and $HostnameVal) {
    $CID = & podman ps -q 2>$null | ForEach-Object {
        $id = $_
        $h = & podman inspect $id --format '{{.Config.Hostname}}' 2>$null
        if ($h -eq $HostnameVal) { $id }
    } | Select-Object -First 1
}

# -- check for stopped container -----------------------------------------------

if (-not $CID -and $HostnameVal) {
    $stoppedCID = & podman ps -aq --filter "name=^${HostnameVal}$" 2>$null | Select-Object -First 1
    if ($stoppedCID) {
        Write-Host "Starting stopped container $HostnameVal ..."
        & podman start $stoppedCID | Out-Null
        $execArgs = @('-it') + $EnvArgs
        if ($WorkspaceFolder) { $execArgs += @('-w', $WorkspaceFolder) }
        $execArgs += @('-u', $RemoteUser, $stoppedCID, 'zsh')
        & podman exec @execArgs
        exit $LASTEXITCODE
    }
}

if (-not $CID) {
    $proj = Split-Path $TargetPath -Leaf
    $wsSrc = if ($WorkspaceSrc) { $WorkspaceSrc } else { $TargetPath }

    Write-Host "No running container found for $TargetPath"
    if ($HostnameVal) { Write-Host "  hostname: $HostnameVal" }

    if (-not $Image) {
        Write-Host ""
        Write-Host "devcontainer.json uses a build block - build the image first, then try again." -ForegroundColor Red
        exit 1
    }

    Write-Host ""
    $answer = Read-Host "Start container now? [Y/n]"
    if ($answer -and $answer -notmatch '^[Yy]$') { Write-Host "Aborted."; exit 0 }

    $runArgs = @('-it', '--rm')
    if ($JsonContent -match '"--userns=keep-id"') { $runArgs += '--userns=keep-id' }
    if ($HostnameVal) { $runArgs += "--hostname=$HostnameVal" }
    $runArgs += @('-v', '/etc/localtime:/etc/localtime:ro')
    if ($HomeVolume) { $runArgs += @('-v', "${HomeVolume}:${HomeVolumeTarget}") }
    $runArgs += @('-v', "${wsSrc}:/workspaces/${proj}")
    $runArgs += @('-w', "/workspaces/${proj}")
    if ($HostnameVal) { $runArgs += "--name=$HostnameVal" }
    $runArgs += $EnvArgs
    # Pass only zsh -- the Dockerfile ENTRYPOINT already invokes entrypoint.sh
    $runArgs += @($Image, 'zsh')

    & podman run @runArgs
    exit $LASTEXITCODE
}

Write-Host "Connecting to $CID as $RemoteUser ..."
$execArgs = @('-it') + $EnvArgs
if ($WorkspaceFolder) { $execArgs += @('-w', $WorkspaceFolder) }
$execArgs += @('-u', $RemoteUser, $CID, 'zsh')
& podman exec @execArgs
exit $LASTEXITCODE
