# adobe-win-maintenance

Version-agnostic Windows PowerShell maintenance scripts for **Adobe Creative Cloud** (`Photoshop`, `Illustrator`, `InDesign`, `Lightroom CC`, `Media Encoder`) and **Figma Desktop**.

Major Adobe yearly upgrades frequently leave behind orphaned GPU registry entries, reset Illustrator CrashRecovery/AutoSave preferences, disable Lightroom GPU export, and accumulate gigabytes of old version preference directories. These scripts automate safe, repeatable upkeep with `-WhatIf` dry-run support and zero hardcoded version numbers.

## Scripts

### `Sync-CreativeSetup.ps1`
- **Dynamic High-Performance GPU pinning:** Discovers installed Adobe CC apps and Figma binaries (`app-*` shims included), sets `GpuPreference=2;` under `HKCU:\Software\Microsoft\DirectX\UserGpuPreferences`, and prunes stale entries from removed versions.
- **Illustrator Prefs self-healing (only when Illustrator is closed):** Enables CrashRecovery (including complex documents), sets 2-minute AutoInstantSave, enables missing font auto-activation, and repoints broken hex-encoded `RecoveryFolderLocation` and `SmartExportFolderPath` entries — creating a dated `.bak-YYYYMMDD` backup first.
- **Lightroom CC GPU self-healing (only when Lightroom is closed):** Keeps `gpu4setting = "custom"` with Display, Compute, and Export GPU enabled.
- **Read-only Creative Cloud auto-update status** emitted as compact JSON.

### `Clean-CreativeCaches.ps1`
- **Safe legacy preference archiver (`-ArchiveLegacy`):** Dynamically detects the highest installed Photoshop, Illustrator, and InDesign versions and archives only strictly older preference directories via `robocopy` before removing originals — never touching any running application.
- **Stale `%TEMP%` cleanup** older than `-TempMaxAgeDays` (default `2`), silently skipping locked files.
- **Optional Figma cache & font-cache reset (`-ResetFigmaCache`)** when Figma is closed.

## Usage

```powershell
# Preview changes without modifying registry or files
powershell -ExecutionPolicy Bypass -File .\Sync-CreativeSetup.ps1 -WhatIf

# Apply GPU pinning and Illustrator/Lightroom preference healing
powershell -ExecutionPolicy Bypass -File .\Sync-CreativeSetup.ps1

# Preview legacy version archival & cache cleanup
powershell -ExecutionPolicy Bypass -File .\Clean-CreativeCaches.ps1 -ArchiveLegacy -WhatIf

# Archive legacy Adobe version prefs to a custom path and reset Figma cache
powershell -ExecutionPolicy Bypass -File .\Clean-CreativeCaches.ps1 -ArchiveLegacy -ArchiveRoot D:\Backups\Adobe-Legacy -ResetFigmaCache
```

## Testing

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\Test-AdobeWinMaintenance.ps1
```

## License

MIT — see [LICENSE](LICENSE).
