#!/usr/bin/env bash
# Rebuilds the legacy installer fixtures in ../fixtures: the same test app packed with Squirrel.Windows 2.0.1,
# Clowd.Squirrel 2.11.1 and 3.0.210, and Velopack 0.0.84. Windows only (run from Git Bash): the legacy
# tools are Windows executables. Needs nuget.exe next to this script.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

case "$OSTYPE" in
    msys* | cygwin* | win32*) ;;
    *) echo "The legacy installers can only be built on Windows (Git Bash)."; exit 1 ;;
esac

NUGET_PACKAGES="${NUGET_PACKAGES:-$HOME/.nuget/packages}"
FIXTURES="../fixtures"

clean() {
    rm -rf bin obj releases Releases
}

nuget_pack() {
    ./nuget pack LegacyTestApp.nuspec -OutputDirectory bin -BasePath bin/Release/net48
}

build_squirrel_windows() {
    dotnet build -c Release
    nuget_pack
    "$NUGET_PACKAGES/squirrel.windows/2.0.1/tools/Squirrel.com" --releasify bin/LegacyTestApp.1.0.0.nupkg --no-msi
    cp -f Releases/Setup.exe "$FIXTURES/LegacyTestApp-SquirrelWinV2-Setup.exe"
}

build_clowd_v2() {
    dotnet build -c Release -p:UseClowd=2.11.1
    nuget_pack
    "$NUGET_PACKAGES/clowd.squirrel/2.11.1/tools/Squirrel.exe" releasify -p bin/LegacyTestApp.1.0.0.nupkg
    cp -f releases/LegacyTestAppSetup.exe "$FIXTURES/LegacyTestApp-ClowdV2-Setup.exe"
}

build_clowd_v3() {
    dotnet build -c Release -p:UseClowd=3.0.210-g5f9f594
    nuget_pack
    dotnet tool install csq --version 3.0.210-g5f9f594 --tool-path bin/csq
    ./bin/csq/csq.exe --csq-version 3.0.210-g5f9f594 releasify -p bin/LegacyTestApp.1.0.0.nupkg
    cp -f releases/LegacyTestAppSetup.exe "$FIXTURES/LegacyTestApp-ClowdV3-Setup.exe"
}

build_velopack_0084() {
    dotnet build -c Release -p:UseVelopack=0.0.84
    dotnet tool install vpk --version 0.0.84 --tool-path bin/vpk
    ./bin/vpk/vpk.exe pack -u LegacyTestApp -v 1.0.0 -p bin/Release/net48
    cp -f releases/LegacyTestApp-win-Setup.exe "$FIXTURES/LegacyTestApp-Velopack0084-Setup.exe"
}

for build in build_squirrel_windows build_clowd_v2 build_clowd_v3 build_velopack_0084; do
    clean
    "$build"
done
clean
