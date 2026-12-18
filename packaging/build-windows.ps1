$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
flutter pub get
if ($LASTEXITCODE) {throw 'flutter pub get'}
flutter build windows --release
if ($LASTEXITCODE) {throw 'flutter build windows'}
$compiler = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source
if (!$compiler) {
    $compiler = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
}
& $compiler (Join-Path $PSScriptRoot 'filament.iss')
if ($LASTEXITCODE) {throw 'Inno Setup'}
