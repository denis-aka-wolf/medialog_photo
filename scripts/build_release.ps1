$ErrorActionPreference = 'Stop'

# Always build from the repository root, regardless of the caller's working directory.
$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $projectRoot

if (!(Test-Path 'windows\CMakeLists.txt')) {
    Write-Host 'Windows platform files are missing. Generating them...'
    & flutter create --platforms=windows .
    if ($LASTEXITCODE -ne 0) {
        throw "flutter create failed with exit code $LASTEXITCODE"
    }
}

Write-Host 'Resolving Flutter dependencies...'
& flutter pub get
if ($LASTEXITCODE -ne 0) {
    throw "flutter pub get failed with exit code $LASTEXITCODE"
}

Write-Host 'Building Windows Release...'
& flutter build windows --release
if ($LASTEXITCODE -ne 0) {
    throw "flutter build windows --release failed with exit code $LASTEXITCODE"
}

$releaseDir = Join-Path $projectRoot 'build\windows\x64\runner\Release'
$exePath = Join-Path $releaseDir 'medialog_photo.exe'
if (!(Test-Path $exePath)) {
    throw "Release executable not found: $exePath"
}

$outDir = Join-Path $projectRoot 'out'
if (Test-Path $outDir) {
    Remove-Item -LiteralPath $outDir -Recurse -Force
}
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

Get-ChildItem -LiteralPath $releaseDir -Force |
    Copy-Item -Destination $outDir -Recurse -Force

$templatePath = Join-Path $projectRoot 'templates\medialog_patient_photo_template.xml'
if (!(Test-Path $templatePath)) {
    throw "Medialog XML template not found: $templatePath"
}
Copy-Item -LiteralPath $templatePath -Destination $outDir -Force

$outExe = Join-Path $outDir 'medialog_photo.exe'
if (!(Test-Path $outExe)) {
    throw "Release executable was not copied to: $outExe"
}

Write-Host ''
Write-Host 'Release build completed successfully.'
Write-Host "Output: $outDir"
