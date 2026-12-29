# Sync-CreativeSetup.ps1
# Version-agnostic Windows optimizer for Adobe Creative Cloud and Figma:
#  1. Pins installed Adobe CC & Figma binaries to High-Performance GPU (UserGpuPreferences)
#     and prunes stale registry entries from uninstalled versions.
#  2. Self-heals Illustrator CrashRecovery, AutoInstantSave, auto-font activation, and broken SmartExport paths.
#  3. Enables Lightroom CC Custom GPU acceleration (Display + Compute + Export).
#  4. Reports read-only Creative Cloud per-app auto-update status.
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipGpuPin,
    [switch]$SkipIllustrator,
    [switch]$SkipLightroom,
    [switch]$IncludeChrome,
    [int]$IllustratorAutoSaveMinutes = 2
)

$ErrorActionPreference = 'Stop'
if ($IllustratorAutoSaveMinutes -lt 1) {
    throw [System.ArgumentOutOfRangeException]::new('IllustratorAutoSaveMinutes', 'IllustratorAutoSaveMinutes must be at least 1.')
}
. (Join-Path $PSScriptRoot 'AdobePrefsHelpers.ps1')

try {
    [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal'
} catch {}

$todayTag = (Get-Date).ToString('yyyyMMdd')
$result = [ordered]@{
    gpuPinned     = @()
    gpuPruned     = @()
    illustrator   = 'skipped'
    lightroom     = 'skipped'
    creativeCloud = [ordered]@{}
}

# --- 1. Dynamic High-Performance GPU Pinning (GpuPreference=2;) ---
if (-not $SkipGpuPin) {
    $gpuRegPath = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    if (-not (Test-Path $gpuRegPath) -and $PSCmdlet.ShouldProcess($gpuRegPath, 'Create UserGpuPreferences key')) {
        New-Item -Path $gpuRegPath -Force | Out-Null
    }

    $programFiles = $env:ProgramFiles
    $exePatterns = @(
        (Join-Path $programFiles 'Adobe\Adobe Photoshop *\Photoshop.exe'),
        (Join-Path $programFiles 'Adobe\Adobe Illustrator *\Support Files\Contents\Windows\Illustrator.exe'),
        (Join-Path $programFiles 'Adobe\Adobe InDesign *\InDesign.exe'),
        (Join-Path $programFiles 'Adobe\Adobe Lightroom CC\lightroom.exe'),
        (Join-Path $programFiles 'Adobe\Adobe Media Encoder *\Adobe Media Encoder.exe'),
        (Join-Path $env:LOCALAPPDATA 'Figma\Figma.exe'),
        (Join-Path $env:LOCALAPPDATA 'Figma\app-*\Figma.exe')
    )
    if ($IncludeChrome) {
        $exePatterns += (Join-Path $programFiles 'Google\Chrome\Application\chrome.exe')
    }

    $discoveredExes = New-Object System.Collections.Generic.List[string]
    foreach ($pat in $exePatterns) {
        Get-Item -Path $pat -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
            if (-not $discoveredExes.Contains($_.FullName)) {
                [void]$discoveredExes.Add($_.FullName)
            }
        }
    }

    $existingProps = Get-ItemProperty -Path $gpuRegPath -ErrorAction SilentlyContinue
    foreach ($exe in $discoveredExes) {
        $curVal = $null
        if ($existingProps -and ($existingProps.PSObject.Properties.Name -contains $exe)) {
            $curVal = $existingProps.$exe
        }
        if ($curVal -ne 'GpuPreference=2;') {
            if ($PSCmdlet.ShouldProcess($exe, 'Pin High-Performance GPU (GpuPreference=2;)')) {
                Set-ItemProperty -Path $gpuRegPath -Name $exe -Value 'GpuPreference=2;' -Type String
                $result.gpuPinned += $exe
            }
        }
    }

    if ($existingProps) {
        foreach ($prop in $existingProps.PSObject.Properties) {
            if ($prop.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
            if (($prop.Name -match '\\Adobe\\' -or $prop.Name -match '\\Figma\\app-') -and ($prop.Name -like '*.exe')) {
                if (-not (Test-Path -LiteralPath $prop.Name)) {
                    if ($PSCmdlet.ShouldProcess($prop.Name, 'Prune stale GPU preference entry')) {
                        Remove-ItemProperty -Path $gpuRegPath -Name $prop.Name -ErrorAction SilentlyContinue
                        $result.gpuPruned += $prop.Name
                    }
                }
            }
        }
    }
}

# --- 2. Dynamic Illustrator Prefs Self-Healing ---
if (-not $SkipIllustrator) {
    $aiRunning = Get-Process -Name 'Illustrator' -ErrorAction SilentlyContinue
    if (-not $aiRunning) {
        $adobeAppData = Join-Path $env:APPDATA 'Adobe'
        $latestAi = Get-ChildItem -Path $adobeAppData -Directory -Filter 'Adobe Illustrator * Settings' -ErrorAction SilentlyContinue |
            ForEach-Object {
                if ($_.Name -match 'Adobe Illustrator (\d+) Settings') {
                    [PSCustomObject]@{ Ver = [int]$Matches[1]; Dir = $_.FullName }
                }
            } | Sort-Object Ver -Descending | Select-Object -First 1

        if ($latestAi) {
            $aiPrefsFile = Get-ChildItem -Path $latestAi.Dir -Filter 'Adobe Illustrator Prefs' -Recurse -Depth 3 -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($aiPrefsFile) {
                $prefsPath = $aiPrefsFile.FullName
                $x64Dir = Split-Path -Parent $prefsPath
                $targetRecoveryDir = Join-Path $x64Dir 'DataRecovery'
                if (-not (Test-Path $targetRecoveryDir) -and $PSCmdlet.ShouldProcess($targetRecoveryDir, 'Create Illustrator DataRecovery directory')) {
                    New-Item -ItemType Directory -Path $targetRecoveryDir -Force | Out-Null
                }

                $raw = [System.IO.File]::ReadAllText($prefsPath, [System.Text.Encoding]::UTF8)
                $fallbackExport = (Join-Path $env:USERPROFILE 'Desktop') + '\'
                $updated = Repair-IllustratorPrefsText -RawText $raw -TargetRecoveryDir $targetRecoveryDir -FallbackExportDir $fallbackExport -AutoSaveMinutes $IllustratorAutoSaveMinutes

                if ($updated -ne $raw) {
                    if ($PSCmdlet.ShouldProcess($prefsPath, 'Backup and update Illustrator Prefs')) {
                        $bakPath = "$prefsPath.bak-$todayTag"
                        if (-not (Test-Path -LiteralPath $bakPath)) {
                            Copy-Item -LiteralPath $prefsPath -Destination $bakPath -Force
                        }
                        [System.IO.File]::WriteAllText($prefsPath, $updated, (New-Object System.Text.UTF8Encoding($false)))
                        $result.illustrator = "updated (v$($latestAi.Ver))"
                    }
                } else {
                    $result.illustrator = "ok (v$($latestAi.Ver))"
                }
            }
        }
    } else {
        $result.illustrator = 'skipped (running)'
    }
}

# --- 3. Dynamic Lightroom CC GPU Self-Healing ---
if (-not $SkipLightroom) {
    $lrRunning = Get-Process -Name 'lightroom' -ErrorAction SilentlyContinue
    if (-not $lrRunning) {
        $lrPrefsPath = Join-Path $env:APPDATA 'Adobe\Lightroom CC\Preferences\Lightroom CC Preferences.agprefs'
        if (Test-Path $lrPrefsPath) {
            $rawLr = [System.IO.File]::ReadAllText($lrPrefsPath, [System.Text.Encoding]::UTF8)
            $updLr = Repair-LightroomPrefsText -RawText $rawLr
            if ($updLr -ne $rawLr) {
                if ($PSCmdlet.ShouldProcess($lrPrefsPath, 'Backup and update Lightroom CC GPU preferences')) {
                    $lrBak = "$lrPrefsPath.bak-$todayTag"
                    if (-not (Test-Path -LiteralPath $lrBak)) {
                        Copy-Item -LiteralPath $lrPrefsPath -Destination $lrBak -Force
                    }
                    [System.IO.File]::WriteAllText($lrPrefsPath, $updLr, (New-Object System.Text.UTF8Encoding($false)))
                    $result.lightroom = 'updated'
                }
            } else {
                $result.lightroom = 'ok'
            }
        }
    } else {
        $result.lightroom = 'skipped (running)'
    }
}

# --- 4. Read-only Creative Cloud Auto-Update Status ---
$oobeDir = Join-Path $env:LOCALAPPDATA 'Adobe\OOBE'
$accAppPrefs = Get-ChildItem -Path $oobeDir -Filter 'com.adobe.accc.apps.*.prefs' -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne 'com.adobe.accc.apps.default.prefs' } | Select-Object -First 1
if ($accAppPrefs) {
    $prefXml = Get-Content $accAppPrefs.FullName -Raw -ErrorAction SilentlyContinue
    if ($prefXml -match '<property key="Apps_Panel_Pref">([^<]+)</property>') {
        $decoded = [System.Net.WebUtility]::HtmlDecode($Matches[1])
        foreach ($code in @('PHSP', 'ILST', 'IDSN', 'LRCC', 'ACR', 'AME')) {
            if ($decoded -match "<app><sapcode>$code</sapcode>.*?<autoUpdatePreference>(true|false)</autoUpdatePreference>.*?</app>") {
                $result.creativeCloud[$code] = "autoUpdate=$($Matches[1])"
            } elseif ($decoded -match "<app><sapcode>$code</sapcode>") {
                $result.creativeCloud[$code] = 'autoUpdate=unset'
            }
        }
    }
}

Write-Output ($result | ConvertTo-Json -Depth 4 -Compress)
