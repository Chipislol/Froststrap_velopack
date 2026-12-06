# param(
#     [string]$nuGetPackageVersion = $(nbgv get-version -v NuGetPackageVersion).Trim()
# )

$semverVersion = $(nbgv get-version -v NuGetPackageVersion).Trim()

$originalLocation = Get-Location

# setting cargo workspace version
$scriptDir = "$PSScriptRoot/.."
$path = Join-Path $scriptDir "Cargo.toml"
Write-Host "Setting version to $semverVersion"

(Get-Content $path) | ForEach-Object {
    if ($_ -match '^version\s*=\s*".*"') {
        $_ -replace '^version\s*=\s*".*"', "version = `"$semverVersion`""
    }
    else {
        $_
    }
} | Set-Content $path

# update Cargo.lock to reflect the new workspace version (so --locked builds work)
$lockPath = Join-Path $scriptDir "Cargo.lock"
(Get-Content $lockPath -Raw) -replace '"0\.0\.0-local"', "`"$semverVersion`"" | Set-Content $lockPath -NoNewline

# setting nodejs version
Set-Location "$scriptDir/src/lib-nodejs"
npm version $semverVersion --no-git-tag-version

# copying README.md
Copy-Item -Path "$scriptDir/src/README_NUGET.md" -Destination "$scriptDir/src/lib-nodejs/README.md" -Force
Copy-Item -Path "$scriptDir/src/README_NUGET.md" -Destination "$scriptDir/src/lib-rust/README.md" -Force

Set-Location $originalLocation

