#!/usr/bin/env pwsh
#
# devcontainer-init.ps1
#
# Scaffolds a .devcontainer/ setup for any project by picking a config
# from the devcontainers repo.
#
# USAGE:
#
#   PS> devcontainer-init.ps1
#   # => sets up devcontainer in current directory
#
#   PS> devcontainer-init.ps1 /path/to/project
#   # => sets up devcontainer in the given directory
#
#   PS> devcontainer-init.ps1 -d /path/to/devcontainers /path/to/project
#   # => uses the given devcontainers repo location

param(
    [Alias('d')]
    [string]$Dir,
    [Alias('h')]
    [switch]$Help,
    [Parameter(Position = 0)]
    [string]$TargetPath
)

$ErrorActionPreference = 'Stop'

# -- resolve devcontainers dir -------------------------------------------------

$DevcontainersDir = if ($Dir) {
    $Dir
} elseif ($env:DEVCONTAINER_REPO) {
    $env:DEVCONTAINER_REPO
} else {
    Join-Path $HOME 'src/devcontainers'
}

# -- helpers -------------------------------------------------------------------

function Die([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 1
}

function Show-Usage {
    Write-Host "Usage: devcontainer-init.ps1 [-d dir] [path]"
    Write-Host ""
    Write-Host "Scaffolds .devcontainer/ for a project using a config from"
    Write-Host "the devcontainers repo."
    Write-Host ""
    Write-Host "Options:"
    Write-Host "  -d, --dir     Path to devcontainers repo (overrides `$DEVCONTAINER_REPO and default)"
    Write-Host "  -h, --help    Show this help message and exit"
    Write-Host ""
    Write-Host "Resolution order for devcontainers repo location:"
    Write-Host "  1. -d / --dir flag"
    Write-Host "  2. `$DEVCONTAINER_REPO environment variable"
    Write-Host "  3. ~/src/devcontainers (default)"
    exit 0
}

# Show a colored diff of proposed content vs an existing file.
# Returns $true if they differ (or file is new), $false if identical.
function Show-FileDiff([string]$ExistingFile, [string]$ProposedContent) {
    $hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
    $tmpFile = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($tmpFile, $ProposedContent)

        if (-not (Test-Path $ExistingFile)) {
            if ($hasGit) {
                $emptyFile = [System.IO.Path]::GetTempFileName()
                try {
                    [System.IO.File]::WriteAllText($emptyFile, '')
                    $output = & git diff --no-index --color=always -- $emptyFile $tmpFile
                    foreach ($line in $output) {
                        $line = $line -replace [regex]::Escape("--- $emptyFile"), '--- (new file)'
                        $line = $line -replace [regex]::Escape("+++ $tmpFile"), "+++ $ExistingFile"
                        Write-Host $line
                    }
                } finally {
                    Remove-Item $emptyFile -ErrorAction SilentlyContinue
                }
            } else {
                Write-Host "(new file) $ExistingFile"
            }
            return $true
        }

        if ($hasGit) {
            $output = & git diff --no-index --color=always -- $ExistingFile $tmpFile
            if ($LASTEXITCODE -eq 0) {
                return $false  # identical
            }
            foreach ($line in $output) {
                Write-Host ($line -replace [regex]::Escape("+++ $tmpFile"), "+++ $ExistingFile (proposed)")
            }
        } else {
            $existingContent = Get-Content $ExistingFile -Raw -ErrorAction SilentlyContinue
            if ($existingContent -eq $ProposedContent) { return $false }
            Write-Host "Files differ: $ExistingFile"
        }
        return $true
    } finally {
        Remove-Item $tmpFile -ErrorAction SilentlyContinue
    }
}

function Get-SanitizedHostname([string]$Name) {
    $result = $Name.ToLower() -replace '[^a-z0-9-]', '-'
    $result = $result -replace '-{2,}', '-'
    $result = $result.Trim('-')
    if ($result.Length -gt 63) { $result = $result.Substring(0, 63).TrimEnd('-') }
    return $result
}

# Point the template's host-state mounts (devcontainer-homes/home-python-next/...) at the chosen home
# volume, using the Windows home variable, and swap its POSIX initializeCommand for a PowerShell one
# that creates the same host folders (and known_hosts if missing). Keep in sync with devcontainer-init.
function Convert-HostStatePaths([string]$Json, [string]$HomeVolume) {
    $Json = $Json -replace 'devcontainer-homes/home-python-next/', "devcontainer-homes/$HomeVolume/"
    # $$ in a .NET replacement string is a literal $
    $Json = $Json -replace '\$\{localEnv:HOME\}', '$${localEnv:USERPROFILE}'

    $script = @'
$h = Join-Path $env:USERPROFILE 'devcontainer-homes/@@VOLUME@@'; 'claude','clauth','config','history' | ForEach-Object { New-Item -ItemType Directory -Force -Path (Join-Path $h $_) | Out-Null }; $k = Join-Path $h 'known_hosts'; if (-not (Test-Path $k)) { New-Item -ItemType File -Path $k | Out-Null }
'@
    $script = $script.Replace('@@VOLUME@@', $HomeVolume).Trim()
    $command = 'powershell -NoProfile -Command "' + $script + '"'
    $escaped = $command.Replace('\', '\\').Replace('"', '\"')
    $pattern = '(?m)^(\s*)"initializeCommand"\s*:\s*".*?"(,?)(\r?)$'
    return [regex]::Replace($Json, $pattern, {
        param($m)
        $m.Groups[1].Value + '"initializeCommand": "' + $escaped + '"' + $m.Groups[2].Value + $m.Groups[3].Value
    })
}

function Invoke-NumberedMenu([string]$Prompt, [string[]]$Choices) {
    for ($i = 0; $i -lt $Choices.Count; $i++) {
        Write-Host "  $($i + 1)) $($Choices[$i])"
    }
    while ($true) {
        $sel = Read-Host $Prompt
        $idx = 0
        if ([int]::TryParse($sel, [ref]$idx) -and $idx -ge 1 -and $idx -le $Choices.Count) {
            return $Choices[$idx - 1]
        }
        Write-Host "Invalid selection."
    }
}

# -- usage ---------------------------------------------------------------------

if ($Help) { Show-Usage }

# -- dependency checks ---------------------------------------------------------

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host "warning: git not found - colored diff display will be unavailable" -ForegroundColor Yellow
}
# podman is optional and checked at point of use (image build check only)

# -- resolve target dir --------------------------------------------------------

if (-not $TargetPath) { $TargetPath = $PWD.Path }
if (-not (Test-Path $TargetPath -PathType Container)) { Die "directory not found: $TargetPath" }
$TargetPath = (Resolve-Path $TargetPath).Path

# -- pick config ---------------------------------------------------------------

if (-not (Test-Path $DevcontainersDir -PathType Container)) {
    Die "devcontainers directory not found: $DevcontainersDir"
}

$configs = Get-ChildItem $DevcontainersDir -Directory |
    Where-Object { $_.Name -notmatch '^\.' -and (Test-Path (Join-Path $_.FullName '.devcontainer') -PathType Container) } |
    Sort-Object Name |
    Select-Object -ExpandProperty Name

if ($configs.Count -eq 0) { Die "no configs found in $DevcontainersDir" }

if ($configs.Count -eq 1) {
    $ConfigName = $configs[0]
    Write-Host "Using config: $ConfigName"
} else {
    Write-Host "Select a devcontainer config:"
    $ConfigName = Invoke-NumberedMenu -Prompt 'Config' -Choices $configs
}

$ConfigDir = Join-Path $DevcontainersDir $ConfigName

# -- pick mode -----------------------------------------------------------------

Write-Host ""
Write-Host "Select setup mode:"
$Mode = Invoke-NumberedMenu -Prompt 'Mode' -Choices @(
    'image (reference pre-built image)',
    'copy (copy Dockerfile + scripts)'
)
$Mode = if ($Mode -match '^image') { 'image' } else { 'copy' }

# -- hostname ------------------------------------------------------------------

$DevcontainerDir = Join-Path $TargetPath '.devcontainer'
$DevcontainerJson = Join-Path $DevcontainerDir 'devcontainer.json'
$ProjectName = Split-Path $TargetPath -Leaf
$HostnameSafe = Get-SanitizedHostname $ProjectName

Write-Host ""
$userHostname = Read-Host "Hostname [$HostnameSafe]"
if ($userHostname) {
    $HostnameSafe = Get-SanitizedHostname $userHostname
    if (-not $HostnameSafe) { Die "invalid hostname: $userHostname" }
    Write-Host "Using hostname: $HostnameSafe"
}

$WorkspaceSrc = $TargetPath
$userWorkspace = Read-Host "Workspace folder [$WorkspaceSrc]"
if ($userWorkspace) {
    if (-not (Test-Path $userWorkspace -PathType Container)) { Die "directory not found: $userWorkspace" }
    $WorkspaceSrc = (Resolve-Path $userWorkspace).Path
}

# -- home volume ---------------------------------------------------------------

$HomeVolumeDefault = "home-$HostnameSafe"
$HomeVolume = $null

$existingHomeVols = @()
if (Get-Command podman -ErrorAction SilentlyContinue) {
    $existingHomeVols = @(& podman volume ls --format '{{.Name}}' 2>$null |
        Where-Object { $_ -match '^home-' } |
        Sort-Object)
}

Write-Host ""
if ($existingHomeVols.Count -gt 0) {
    Write-Host "Select home volume:"
    $volChoices = @($existingHomeVols) + @('Create new')
    $volChoice = Invoke-NumberedMenu -Prompt 'Home volume' -Choices $volChoices
    if ($volChoice -eq 'Create new') {
        $userVol = Read-Host "New home volume name [$HomeVolumeDefault]"
        $HomeVolume = if ($userVol) { $userVol } else { $HomeVolumeDefault }
    } else {
        $HomeVolume = $volChoice
    }
} else {
    $userVol = Read-Host "Home volume name [$HomeVolumeDefault]"
    $HomeVolume = if ($userVol) { $userVol } else { $HomeVolumeDefault }
}

if ($HomeVolume -notmatch '^home-') { Die "home volume name must start with 'home-'" }

# -- image mode: prepare proposed JSON -----------------------------------------

if ($Mode -eq 'image') {
    $srcJson = Join-Path $ConfigDir '.devcontainer/devcontainer.json'
    if (-not (Test-Path $srcJson)) { Die "source devcontainer.json not found: $srcJson" }

    $json = Get-Content $srcJson -Raw

    # Remove "build": { ... } block
    $json = $json -replace '(?s)\r?\n\s*"build"\s*:\s*\{[^{}]*\},?', ''
    # Update name
    $json = $json -replace '"name"\s*:.*', "`"name`": `"$ProjectName`","
    # Update hostname in runArgs
    $json = $json -replace '"--hostname=[^"]*"', "`"--hostname=$HostnameSafe`", `"--name=$HostnameSafe`""
    # Update home volume
    $json = $json -replace '"source"\s*:\s*"home-[^"]*"', "`"source`": `"$HomeVolume`""
    # Point the host-state mounts and initializeCommand at the chosen home volume
    $json = Convert-HostStatePaths $json $HomeVolume
    # Insert image reference after the name line
    $json = $json -replace '(?m)("name"\s*:.*)', "`$1`n  `"image`": `"$ConfigName`:latest`","
    # Insert workspaceMount and workspaceFolder after the image line
    $mountLine = "  `"workspaceMount`": `"source=$WorkspaceSrc,target=/workspaces/$ProjectName,type=bind`","
    $folderLine = "  `"workspaceFolder`": `"/workspaces/$ProjectName`","
    $json = [regex]::Replace($json, '(?m)("image"\s*:.*)', '$1' + "`n$mountLine`n$folderLine", 1)

    $ProposedJson = $json
}

$ProposedCopyJson = $null
if ($Mode -eq 'copy') {
    $srcJson = Join-Path $ConfigDir '.devcontainer/devcontainer.json'
    if (Test-Path $srcJson) {
        $json = Get-Content $srcJson -Raw
        # Update name and hostname
        $json = $json -replace '"name"\s*:.*', "`"name`": `"$ProjectName`","
        $json = $json -replace '"--hostname=[^"]*"', "`"--hostname=$HostnameSafe`", `"--name=$HostnameSafe`""
        $json = $json -replace '"source"\s*:\s*"home-[^"]*"', "`"source`": `"$HomeVolume`""
        $json = Convert-HostStatePaths $json $HomeVolume
        $json = $json -replace '"context"\s*:\s*"\.\."', '"context": "."'
        $json = $json -replace '"dockerfile"\s*:\s*"\.\.\/', '"dockerfile": "'
        $mountLine = "  `"workspaceMount`": `"source=$WorkspaceSrc,target=/workspaces/$ProjectName,type=bind`","
        $folderLine = "  `"workspaceFolder`": `"/workspaces/$ProjectName`","
        $ProposedCopyJson = [regex]::Replace($json, '(?m)("name"\s*:.*)', '$1' + "`n$mountLine`n$folderLine", 1)
    }
}

# -- existing config check -----------------------------------------------------

if (Test-Path $DevcontainerDir) {
    Write-Host ""
    Write-Host "[!] .devcontainer/ already exists in $TargetPath" -ForegroundColor Yellow
    Write-Host ""

    $hasDiff = $false

    if ($Mode -eq 'image') {
        if (Show-FileDiff $DevcontainerJson $ProposedJson) { $hasDiff = $true }
    } else {
        $srcFiles = Get-ChildItem $ConfigDir -File |
            Where-Object { $_.Name -notmatch '^\.' } |
            Sort-Object Name
        foreach ($srcFile in $srcFiles) {
            $dest = Join-Path $DevcontainerDir $srcFile.Name
            $content = Get-Content $srcFile.FullName -Raw
            if (Show-FileDiff $dest $content) { $hasDiff = $true }
        }
        if ($ProposedCopyJson) {
            if (Show-FileDiff $DevcontainerJson $ProposedCopyJson) { $hasDiff = $true }
        }
    }

    if (-not $hasDiff) {
        Write-Host "No changes - .devcontainer/ is already up to date."
        exit 0
    }

    Write-Host ""
    $answer = Read-Host "Overwrite? [y/N]"
    if ($answer -notmatch '^[Yy]$') { Write-Host "Aborted."; exit 0 }
}

# -- write files ---------------------------------------------------------------

New-Item -ItemType Directory -Path $DevcontainerDir -Force | Out-Null

if ($Mode -eq 'image') {
    [System.IO.File]::WriteAllText($DevcontainerJson, $ProposedJson)
    Write-Host "[ok] Wrote $DevcontainerJson"
} else {
    $srcFiles = Get-ChildItem $ConfigDir -File |
        Where-Object { $_.Name -notmatch '^\.' } |
        Sort-Object Name
    foreach ($srcFile in $srcFiles) {
        $dest = Join-Path $DevcontainerDir $srcFile.Name
        Copy-Item $srcFile.FullName $dest -Force
        Write-Host "[ok] Copied .devcontainer/$($srcFile.Name)"
    }
    if ($ProposedCopyJson) {
        [System.IO.File]::WriteAllText($DevcontainerJson, $ProposedCopyJson)
        Write-Host "[ok] Wrote .devcontainer/devcontainer.json"
    }
}

# -- build check (image mode only) --------------------------------------------

if ($Mode -eq 'image') {
    $podman = Get-Command podman -ErrorAction SilentlyContinue
    if (-not $podman) {
        Write-Host ""
        Write-Host "Note: podman not found - skipping image build check."
    } else {
        & podman image exists "$ConfigName`:latest" 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Host ""
            Write-Host "Image $ConfigName`:latest is not present locally."
            $answer = Read-Host "Build it now? [Y/n]"
            if (-not $answer -or $answer -match '^[Yy]$') {
                Write-Host "Building $ConfigName`:latest..."
                Push-Location $ConfigDir
                try {
                    & podman build -t "$ConfigName`:latest" .
                    if ($LASTEXITCODE -eq 0) {
                        Write-Host "[ok] Built $ConfigName`:latest"
                    } else {
                        Write-Host "error: build failed - check output above." -ForegroundColor Red
                        exit 1
                    }
                } finally {
                    Pop-Location
                }
            } else {
                Write-Host "Skipped. Build it later with:"
                Write-Host "  cd `"$ConfigDir`"; podman build -t $ConfigName`:latest ."
            }
        } else {
            Write-Host "[ok] Image $ConfigName`:latest already present."
        }
    }
}

Write-Host ""
Write-Host "Done. Open $TargetPath in VS Code and choose 'Reopen in Container'."
