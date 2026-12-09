# MSI derleme betiği (yerelde ve GitHub Actions'ta aynı adımlar).
# Kullanım (repo kökünden):  powershell -ExecutionPolicy Bypass -File installer\build.ps1 -Version 1.0.0
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

# 1) Başlatıcı: ClearFrame.exe (ikonlu, konsolsuz). Windows'un kendi C# derleyicisi kullanılır.
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /target:winexe /platform:anycpu /optimize+ `
    /win32icon:installer\ClearFrame.ico /win32manifest:installer\Launcher.manifest `
    /reference:System.Windows.Forms.dll /out:installer\ClearFrame.exe installer\Launcher.cs
if ($LASTEXITCODE) { throw "Başlatıcı derlenemedi ($LASTEXITCODE)" }

# 2) MSI
wix build installer\ClearFrame.wxs -ext WixToolset.UI.wixext -d Version=$Version -o "ClearFrame-$Version.msi"
if ($LASTEXITCODE) { throw "MSI derlenemedi ($LASTEXITCODE)" }
Write-Host "Hazır: ClearFrame-$Version.msi"
