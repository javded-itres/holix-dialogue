# Publishes Holix Desktop and, when Inno Setup is installed, builds HolixDesktop-Setup.exe.
# The installer copies the app to Program Files, adds Start menu and Desktop shortcuts, and uninstalls cleanly.
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$publish = Join-Path $root "dist\windows"
New-Item -ItemType Directory -Force -Path $publish | Out-Null

dotnet publish (Join-Path $root "windows\HolixDialogue.csproj") `
  -c Release -r win-x64 --self-contained true `
  -o $publish

$iscc = @(
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $iscc) {
  Write-Host "Сборка готова: $publish\HolixDesktop.exe"
  Write-Host "Установите Inno Setup 6 и запустите этот скрипт снова, чтобы получить HolixDesktop-Setup.exe"
  exit 0
}

& $iscc (Join-Path $PSScriptRoot "HolixDesktop.iss")
Write-Host "Готово: $(Join-Path $root 'dist\HolixDesktop-Setup.exe')"
