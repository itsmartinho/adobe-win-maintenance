# Standalone unit tests for AdobePrefsHelpers.ps1 (no live registry or Adobe installation touched)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'AdobePrefsHelpers.ps1')

function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    if ($Actual -ne $Expected) {
        throw "FAIL: $Message`n  Expected: $Expected`n  Actual:   $Actual"
    }
}

# 1. Adobe hex encode / decode round-trip (including non-ASCII UTF-8)
$samplePath = 'C:\Users\example\AppData\Roaming\Adobe\DataRecovery\'
$enc = ConvertTo-AdobeHexBlock -Text $samplePath -Indent "`t`t" -NewLine "`n"
Assert-Equal $enc.ByteCount ([System.Text.Encoding]::UTF8.GetByteCount($samplePath)) 'ByteCount matches UTF-8 length'
$dec = ConvertFrom-AdobeHex -HexBlock $enc.LinesText
Assert-Equal $dec $samplePath 'Hex round-trip restores exact path'

# 2. Illustrator prefs self-healing
$oldPath = 'C:\Missing\OldDrive\DataRecovery'
$oldEnc = ConvertTo-AdobeHexBlock -Text $oldPath -Indent "`t`t" -NewLine "`n"
$oldExport = 'C:\Missing\Export\'
$oldExpEnc = ConvertTo-AdobeHexBlock -Text $oldExport -Indent "`t`t`t" -NewLine "`n"

$prefsIn = @"
/CrashRecovery {
	/AutomaticallySave 0
	/TurnOffForComplexDocument 1
	/RecoveryFolderLocation [ $($oldEnc.ByteCount)
$($oldEnc.LinesText)
	]
}
/AutoInstantSave {
	/IdleLoopTimeInterval 5
}
/Missing_AutoActivate_Font 0
/SmartExportFolderPath [ $($oldExpEnc.ByteCount)
$($oldExpEnc.LinesText)
		]
"@

$targetRec = 'C:\Users\example\DataRecovery'
$fallbackExp = 'C:\Users\example\Desktop\'
$prefsOut = Repair-IllustratorPrefsText -RawText $prefsIn -TargetRecoveryDir $targetRec -FallbackExportDir $fallbackExp -AutoSaveMinutes 2 -PathExists { param($p) $false }

Assert-Equal ($prefsOut -match '/AutomaticallySave 1') $true 'AutomaticallySave enabled'
Assert-Equal ($prefsOut -match '/TurnOffForComplexDocument 0') $true 'Complex documents kept enabled'
Assert-Equal ($prefsOut -match '/IdleLoopTimeInterval 2') $true 'AutoInstantSave interval set to 2'
Assert-Equal ($prefsOut -match '/Missing_AutoActivate_Font 1') $true 'Missing font auto-activation enabled'

$recAfter = [regex]::Match($prefsOut, '(?s)/RecoveryFolderLocation\s*\[\s*\d+\s*\r?\n(.*?)\r?\n\t\]')
Assert-Equal (ConvertFrom-AdobeHex -HexBlock $recAfter.Groups[1].Value) $targetRec 'RecoveryFolderLocation repointed'

$expAfter = [regex]::Match($prefsOut, '(?s)/SmartExportFolderPath\s*\[\s*\d+\s*\r?\n(.*?)\r?\n\t\t\]')
Assert-Equal (ConvertFrom-AdobeHex -HexBlock $expAfter.Groups[1].Value) $fallbackExp 'Broken SmartExportFolderPath repointed'

# 3. Lightroom CC GPU prefs
$lrIn = @"
prefs = {
	gpu4setting = "off",
	useGPUforDisplayCB = false,
	useGPUforComputeCB = false,
	useGPUforExportCB = false,
}
"@
$lrOut = Repair-LightroomPrefsText -RawText $lrIn
Assert-Equal ($lrOut -match 'gpu4setting = "custom"') $true 'Lightroom gpu4setting -> custom'
Assert-Equal ($lrOut -match 'useGPUforDisplayCB = true') $true 'Lightroom Display GPU enabled'
Assert-Equal ($lrOut -match 'useGPUforComputeCB = true') $true 'Lightroom Compute GPU enabled'
Assert-Equal ($lrOut -match 'useGPUforExportCB = true') $true 'Lightroom Export GPU enabled'

# 4. Legacy Adobe version detection never includes active or newer versions
$legacy = Find-LegacyAdobeDirs `
    -PhotoshopFolders @('Adobe Photoshop 2021', 'Adobe Photoshop 2026', 'Adobe Photoshop 2027') -CurrentPhotoshopYear 2027 `
    -IllustratorFolders @('Adobe Illustrator 29 Settings', 'Adobe Illustrator 31 Settings') -CurrentIllustratorVer 31 `
    -InDesignFolders @('Version 19.0', 'Version 22.0') -CurrentInDesignVer 22

Assert-Equal ($legacy -join ',') 'Adobe Photoshop 2021,Adobe Photoshop 2026,Adobe Illustrator 29 Settings,Version 19.0' 'Only strictly older Adobe folders flagged as legacy'

# 5. Empty [ 0 ] hex blocks, UTF-8 non-ASCII round-trip, and argument validation
$utf8Path = "C:\Users\example\Áudio\Recuperação\"
$utf8Enc = ConvertTo-AdobeHexBlock -Text $utf8Path -Indent "`t`t" -NewLine "`n"
Assert-Equal (ConvertFrom-AdobeHex -HexBlock $utf8Enc.LinesText) $utf8Path 'UTF-8 non-ASCII hex round-trip preserves accents'

$emptyPrefsIn = @"
/CrashRecovery {
	/AutomaticallySave 0
	/TurnOffForComplexDocument 1
	/RecoveryFolderLocation [ 0
	]
}
/AutoInstantSave {
	/IdleLoopTimeInterval 5
}
/SmartExportFolderPath [ 0
		]
"@
$emptyPrefsOut = Repair-IllustratorPrefsText -RawText $emptyPrefsIn -TargetRecoveryDir $targetRec -FallbackExportDir $fallbackExp -AutoSaveMinutes 3 -PathExists { param($p) $false }
$emptyRecAfter = [regex]::Match($emptyPrefsOut, '(?s)/RecoveryFolderLocation\s*\[\s*\d+\s*\r?\n(.*?)\r?\n\t\]')
Assert-Equal $emptyRecAfter.Success $true 'Empty RecoveryFolderLocation [ 0 ] repaired'
Assert-Equal (ConvertFrom-AdobeHex -HexBlock $emptyRecAfter.Groups[1].Value) $targetRec 'Empty RecoveryFolderLocation repointed to target'
$emptyExpAfter = [regex]::Match($emptyPrefsOut, '(?s)/SmartExportFolderPath\s*\[\s*\d+\s*\r?\n(.*?)\r?\n\t\t\]')
Assert-Equal $emptyExpAfter.Success $true 'Empty SmartExportFolderPath [ 0 ] repaired'
Assert-Equal (ConvertFrom-AdobeHex -HexBlock $emptyExpAfter.Groups[1].Value) $fallbackExp 'Empty SmartExportFolderPath repointed to fallback'

$threwAutoSave = $false
try {
    $null = Repair-IllustratorPrefsText -RawText $emptyPrefsIn -TargetRecoveryDir $targetRec -AutoSaveMinutes 0
} catch [System.ArgumentOutOfRangeException] {
    $threwAutoSave = $true
}
Assert-Equal $threwAutoSave $true 'AutoSaveMinutes < 1 rejected'

$threwTempDays = $false
try {
    & (Join-Path (Split-Path -Parent $PSScriptRoot) 'Clean-CreativeCaches.ps1') -TempMaxAgeDays 0 -WhatIf | Out-Null
} catch [System.ArgumentOutOfRangeException] {
    $threwTempDays = $true
}
Assert-Equal $threwTempDays $true 'Clean-CreativeCaches rejects TempMaxAgeDays < 1'

Write-Host 'PASS: All adobe-win-maintenance unit tests passed'
