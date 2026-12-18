$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (!$env:FILAMENT_STORE_FILE -or !(Test-Path $env:FILAMENT_STORE_FILE)) {
    throw 'Ustaw FILAMENT_STORE_FILE na pełną ścieżkę klucza PKCS12.'
}
if (!$env:FILAMENT_PASSWORD) {
    $password = Read-Host 'Hasło klucza' -AsSecureString
    $env:FILAMENT_PASSWORD = [System.Net.NetworkCredential]::new('', $password).Password
}
try {
    flutter pub get
    if ($LASTEXITCODE) {throw 'flutter pub get'}
    flutter build apk --release
    if ($LASTEXITCODE) {throw 'flutter build apk'}
} finally {
    if ($password) {Remove-Item Env:FILAMENT_PASSWORD}
}
