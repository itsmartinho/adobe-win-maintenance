# AdobePrefsHelpers.ps1
# Pure, testable helpers for Adobe Creative Cloud preferences & legacy version detection.

function ConvertFrom-AdobeHex {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$HexBlock)
    $clean = ($HexBlock -replace '[^0-9a-fA-F]', '')
    if ($clean.Length -eq 0 -or ($clean.Length % 2) -ne 0) { return '' }
    $bytes = New-Object byte[] ($clean.Length / 2)
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        $bytes[$i] = [Convert]::ToByte($clean.Substring($i * 2, 2), 16)
    }
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}

function ConvertTo-AdobeHexBlock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [string]$Indent = "`t`t",
        [string]$NewLine = "`r`n"
    )
    if ($Text.Length -eq 0) {
        return [PSCustomObject]@{
            ByteCount = 0
            LinesText = ''
        }
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hex = ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
    $lines = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $hex.Length; $i += 64) {
        $len = [Math]::Min(64, $hex.Length - $i)
        [void]$lines.Add($Indent + $hex.Substring($i, $len))
    }
    return [PSCustomObject]@{
        ByteCount = $bytes.Length
        LinesText = ($lines -join $NewLine)
    }
}

function Repair-IllustratorPrefsText {
    <#
    .SYNOPSIS
    Self-heals Adobe Illustrator Prefs text: enables CrashRecovery (including complex docs),
    sets 2-minute AutoInstantSave interval, enables auto-activation for missing fonts,
    and optionally repoints broken RecoveryFolderLocation / SmartExportFolderPath entries.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RawText,
        [Parameter(Mandatory)][string]$TargetRecoveryDir,
        [string]$FallbackExportDir = '',
        [int]$AutoSaveMinutes = 2,
        [scriptblock]$PathExists = { param($p) Test-Path -LiteralPath $p }
    )

    if ($AutoSaveMinutes -lt 1) {
        throw [System.ArgumentOutOfRangeException]::new('AutoSaveMinutes', 'AutoSaveMinutes must be at least 1.')
    }

    $nl = if ($RawText.Contains("`r`n")) { "`r`n" } else { "`n" }
    $updated = $RawText

    $crRegex = [regex]'(?s)(/CrashRecovery\s*\{)(.*?)(\})'
    $crMatch = $crRegex.Match($updated)
    if ($crMatch.Success) {
        $crBody = $crMatch.Groups[2].Value
        $crBody = [regex]::Replace($crBody, '/AutomaticallySave\s+\d+', '/AutomaticallySave 1')
        $crBody = [regex]::Replace($crBody, '/TurnOffForComplexDocument\s+\d+', '/TurnOffForComplexDocument 0')

        $recMatch = [regex]::Match($crBody, '(?s)/RecoveryFolderLocation\s*\[\s*\d+\s*\r?\n(?:(.*?)\r?\n)?([ \t]*)\]')
        if ($recMatch.Success) {
            $curRecPath = ConvertFrom-AdobeHex -HexBlock $recMatch.Groups[1].Value
            $closeIndent = $recMatch.Groups[2].Value
            $lineIndent = "$closeIndent`t"
            if ($curRecPath -ne $TargetRecoveryDir) {
                $enc = ConvertTo-AdobeHexBlock -Text $TargetRecoveryDir -Indent $lineIndent -NewLine $nl
                $newRecBlock = "/RecoveryFolderLocation [ $($enc.ByteCount)$nl$($enc.LinesText)$nl$closeIndent]"
                $crBody = $crBody.Substring(0, $recMatch.Index) + $newRecBlock + $crBody.Substring($recMatch.Index + $recMatch.Length)
            }
        }
        $updated = $updated.Substring(0, $crMatch.Index) + $crMatch.Groups[1].Value + $crBody + $crMatch.Groups[3].Value + $updated.Substring($crMatch.Index + $crMatch.Length)
    }

    $aisRegex = [regex]'(?s)(/AutoInstantSave\s*\{)(.*?)(\})'
    $aisMatch = $aisRegex.Match($updated)
    if ($aisMatch.Success) {
        $aisBody = [regex]::Replace($aisMatch.Groups[2].Value, '/IdleLoopTimeInterval\s+\d+', "/IdleLoopTimeInterval $AutoSaveMinutes")
        $updated = $updated.Substring(0, $aisMatch.Index) + $aisMatch.Groups[1].Value + $aisBody + $aisMatch.Groups[3].Value + $updated.Substring($aisMatch.Index + $aisMatch.Length)
    }

    $updated = [regex]::Replace($updated, '/Missing_AutoActivate_Font\s+\d+', '/Missing_AutoActivate_Font 1')

    if (-not [string]::IsNullOrWhiteSpace($FallbackExportDir)) {
        $seMatch = [regex]::Match($updated, '(?s)/SmartExportFolderPath\s*\[\s*\d+\s*\r?\n(?:(.*?)\r?\n)?([ \t]*)\]')
        if ($seMatch.Success) {
            $curSePath = ConvertFrom-AdobeHex -HexBlock $seMatch.Groups[1].Value
            $closeIndent = $seMatch.Groups[2].Value
            $lineIndent = "$closeIndent`t"
            $exists = if ([string]::IsNullOrWhiteSpace($curSePath)) { $false } else { [bool](& $PathExists $curSePath) }
            if (-not $exists) {
                $encSe = ConvertTo-AdobeHexBlock -Text $FallbackExportDir -Indent $lineIndent -NewLine $nl
                $newSeBlock = "/SmartExportFolderPath [ $($encSe.ByteCount)$nl$($encSe.LinesText)$nl$closeIndent]"
                $updated = $updated.Substring(0, $seMatch.Index) + $newSeBlock + $updated.Substring($seMatch.Index + $seMatch.Length)
            }
        }
    }

    return $updated
}

function Repair-LightroomPrefsText {
    <#
    .SYNOPSIS
    Enables Custom GPU mode (Display, Compute, Export) in Lightroom CC Preferences.agprefs.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RawText)

    $upd = $RawText
    $upd = [regex]::Replace($upd, '(?m)^(\s*gpu4setting\s*=\s*)"[^"]*"', '$1"custom"')
    $upd = [regex]::Replace($upd, '(?m)^(\s*useGPUforDisplayCB\s*=\s*)(true|false)', '${1}true')
    $upd = [regex]::Replace($upd, '(?m)^(\s*useGPUforComputeCB\s*=\s*)(true|false)', '${1}true')
    $upd = [regex]::Replace($upd, '(?m)^(\s*useGPUforExportCB\s*=\s*)(true|false)', '${1}true')
    return $upd
}

function Find-LegacyAdobeDirs {
    <#
    .SYNOPSIS
    Given installed major versions and folder names, returns only strictly older Adobe
    preference directories so active installs are never archived.
    #>
    [CmdletBinding()]
    param(
        [string[]]$PhotoshopFolders = @(),
        [int]$CurrentPhotoshopYear = 0,
        [string[]]$IllustratorFolders = @(),
        [int]$CurrentIllustratorVer = 0,
        [string[]]$InDesignFolders = @(),
        [int]$CurrentInDesignVer = 0
    )

    $legacy = New-Object System.Collections.Generic.List[string]
    if ($CurrentPhotoshopYear -gt 0) {
        foreach ($name in $PhotoshopFolders) {
            if ($name -match 'Adobe Photoshop (\d{4})' -and ([int]$Matches[1] -lt $CurrentPhotoshopYear)) {
                [void]$legacy.Add($name)
            }
        }
    }
    if ($CurrentIllustratorVer -gt 0) {
        foreach ($name in $IllustratorFolders) {
            if ($name -match 'Adobe Illustrator (\d+) Settings' -and ([int]$Matches[1] -lt $CurrentIllustratorVer)) {
                [void]$legacy.Add($name)
            }
        }
    }
    if ($CurrentInDesignVer -gt 0) {
        foreach ($name in $InDesignFolders) {
            if ($name -match 'Version (\d+)' -and ([int]$Matches[1] -lt $CurrentInDesignVer)) {
                [void]$legacy.Add($name)
            }
        }
    }
    return $legacy.ToArray()
}
