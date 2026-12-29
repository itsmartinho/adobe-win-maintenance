# Clean-CreativeCaches.ps1
# Safe cache and legacy-version preference maintenance for Adobe Creative Cloud & Figma.
# Never modifies folders belonging to any currently running app.
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$ArchiveLegacy,
    [string]$ArchiveRoot = (Join-Path $env:USERPROFILE "Documents\Adobe-Legacy-Archive-$((Get-Date).ToString('yyyyMMdd'))"),
    [switch]$ResetFigmaCache,
    [int]$TempMaxAgeDays = 2
)

$ErrorActionPreference = 'Continue'
if ($TempMaxAgeDays -lt 1) {
    throw [System.ArgumentOutOfRangeException]::new('TempMaxAgeDays', 'TempMaxAgeDays must be at least 1.')
}
. (Join-Path $PSScriptRoot 'AdobePrefsHelpers.ps1')

try {
    [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal'
} catch {}

$running = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName)
$report = [ordered]@{
    archived       = @()
    skippedRunning = @()
    tempCleanedMB  = 0
    figmaReset     = $false
}

function Get-DirSizeMB {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($null -eq $sum) { return 0 }
    return [math]::Round($sum / 1MB, 2)
}

if ($ArchiveLegacy) {
    $adobeProgramDir = Join-Path $env:ProgramFiles 'Adobe'
    $psMaxYear = (Get-ChildItem $adobeProgramDir -Directory -Filter 'Adobe Photoshop *' -ErrorAction SilentlyContinue |
        ForEach-Object { if ($_.Name -match '(\d{4})') { [int]$Matches[1] } } | Sort-Object -Descending | Select-Object -First 1)
    $aiMaxVer = (Get-ChildItem $adobeProgramDir -Directory -Filter 'Adobe Illustrator *' -ErrorAction SilentlyContinue |
        ForEach-Object { if ($_.Name -match '(\d{4})') { [int]$Matches[1] - 1996 } } | Sort-Object -Descending | Select-Object -First 1)
    $idMaxVer = (Get-ChildItem $adobeProgramDir -Directory -Filter 'Adobe InDesign *' -ErrorAction SilentlyContinue |
        ForEach-Object { if ($_.Name -match '(\d{4})') { [int]$Matches[1] - 2005 } } | Sort-Object -Descending | Select-Object -First 1)

    $candidates = New-Object System.Collections.Generic.List[hashtable]

    if (-not ($running -contains 'Photoshop')) {
        foreach ($base in @((Join-Path $env:APPDATA 'Adobe'), (Join-Path $env:LOCALAPPDATA 'Adobe'))) {
            $dirs = @(Get-ChildItem $base -Directory -Filter 'Adobe Photoshop *' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
            foreach ($legacyName in (Find-LegacyAdobeDirs -PhotoshopFolders $dirs -CurrentPhotoshopYear ([int]$psMaxYear))) {
                [void]$candidates.Add(@{ Src = (Join-Path $base $legacyName); Tag = "$(Split-Path $base -Leaf)_$legacyName" })
            }
        }
    } else {
        $report.skippedRunning += 'Photoshop'
    }

    if (-not ($running -contains 'Illustrator')) {
        $roamingAdobe = Join-Path $env:APPDATA 'Adobe'
        $dirs = @(Get-ChildItem $roamingAdobe -Directory -Filter 'Adobe Illustrator * Settings' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
        foreach ($legacyName in (Find-LegacyAdobeDirs -IllustratorFolders $dirs -CurrentIllustratorVer ([int]$aiMaxVer))) {
            [void]$candidates.Add(@{ Src = (Join-Path $roamingAdobe $legacyName); Tag = "Roaming_$legacyName" })
        }
    } else {
        $report.skippedRunning += 'Illustrator'
    }

    if (-not ($running -contains 'InDesign')) {
        $idDir = Join-Path $env:APPDATA 'Adobe\InDesign'
        $dirs = @(Get-ChildItem $idDir -Directory -Filter 'Version *' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
        foreach ($legacyName in (Find-LegacyAdobeDirs -InDesignFolders $dirs -CurrentInDesignVer ([int]$idMaxVer))) {
            [void]$candidates.Add(@{ Src = (Join-Path $idDir $legacyName); Tag = "Roaming_InDesign_$legacyName" })
        }
    } else {
        $report.skippedRunning += 'InDesign'
    }

    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c.Src) {
            $item = Get-Item -LiteralPath $c.Src -Force -ErrorAction SilentlyContinue
            if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
            $mb = Get-DirSizeMB -Path $c.Src
            $dest = Join-Path $ArchiveRoot ($c.Tag -replace '\s+', '_')
            if ($PSCmdlet.ShouldProcess($c.Src, "Archive (${mb} MB) to $dest and remove original")) {
                New-Item -ItemType Directory -Force -Path $dest | Out-Null
                & robocopy.exe $c.Src $dest /E /XJ /R:1 /W:1 /NP /NFL /NDL | Out-Null
                if ($LASTEXITCODE -ge 0 -and $LASTEXITCODE -le 7) {
                    Remove-Item -LiteralPath $c.Src -Recurse -Force -ErrorAction SilentlyContinue
                    $report.archived += "$($c.Src) (${mb} MB -> $dest)"
                }
            }
        }
    }
}

$cutoff = (Get-Date).AddDays(-$TempMaxAgeDays)
$freedBytes = 0L
Get-ChildItem -LiteralPath $env:TEMP -Force -ErrorAction SilentlyContinue | Where-Object {
    $_.LastWriteTime -lt $cutoff -and -not ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
} | ForEach-Object {
    try {
        if ($_.PSIsContainer) {
            $hasRecentChild = Get-ChildItem -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -ge $cutoff -or ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) } |
                Select-Object -First 1
            if ($hasRecentChild) { return }
        }
        if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove stale temp item')) {
            if ($_.PSIsContainer) {
                $sz = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
                if ($sz) { $freedBytes += $sz }
            } else {
                $sz = $_.Length
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                $freedBytes += $sz
            }
        }
    } catch {}
}
$report.tempCleanedMB = [math]::Round($freedBytes / 1MB, 2)

if ($ResetFigmaCache) {
    if ($running -contains 'Figma') {
        $report.skippedRunning += 'Figma'
    } else {
        $figmaRoaming = Join-Path $env:APPDATA 'Figma'
        if ((Test-Path $figmaRoaming) -and $PSCmdlet.ShouldProcess($figmaRoaming, 'Reset Figma DesktopProfile Cache and font_cache.json')) {
            Get-ChildItem -Path (Join-Path $figmaRoaming 'DesktopProfile') -Directory -Recurse -Filter 'Cache' -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            Get-ChildItem -Path $figmaRoaming -Filter 'font_cache.json' -File -ErrorAction SilentlyContinue |
                Remove-Item -Force -ErrorAction SilentlyContinue
            $report.figmaReset = $true
        }
    }
}

Write-Output ($report | ConvertTo-Json -Depth 4 -Compress)
