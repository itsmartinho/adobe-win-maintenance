# Contributing

1. Keep scripts compatible with Windows PowerShell 5.1 and PowerShell 7+.
2. Put pure logic in `AdobePrefsHelpers.ps1` and cover it in `tests/Test-AdobeWinMaintenance.ps1` without touching live registry keys or Adobe installs.
3. Run `powershell -ExecutionPolicy Bypass -File .\tests\Test-AdobeWinMaintenance.ps1` before opening a pull request.
