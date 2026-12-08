#!/usr/bin/env bash
# Builds and packs the sample. Runs on macOS and Windows (Git Bash); MAUI has no Linux target.
# Usage: ./build.sh <version>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ "$#" -ne 1 ]; then
    echo "Version number is required."
    echo "Usage: ./build.sh <version>"
    exit 1
fi

BUILD_VERSION="$1"
RELEASE_DIR="$SCRIPT_DIR/releases"
PUBLISH_DIR="$SCRIPT_DIR/publish"

case "$OSTYPE" in
    darwin*)
        [ "$(uname -m)" = "x86_64" ] && RID="maccatalyst-x64" || RID="maccatalyst-arm64"
        echo "Using RID: $RID"

        echo ""
        echo "Compiling VelopackCSharpMaui with dotnet..."
        dotnet build "$SCRIPT_DIR/CSharpMaui.csproj" -c Release -f net10.0-maccatalyst -r "$RID" -o "$PUBLISH_DIR" \
            -p:ApplicationDisplayVersion="$BUILD_VERSION"

        echo ""
        echo "Building Velopack Release v$BUILD_VERSION"
        vpk pack -u VelopackCSharpMaui -v "$BUILD_VERSION" -o "$RELEASE_DIR" -p "$PUBLISH_DIR/VelopackCSharpMaui.app" ;;

    msys* | cygwin* | win32*)
        echo ""
        echo "Compiling VelopackCSharpMaui with dotnet..."
        dotnet publish "$SCRIPT_DIR/CSharpMaui.csproj" -c Release -f net10.0-windows10.0.19041.0 -r win-x64 --no-self-contained \
            -o "$PUBLISH_DIR"

        echo ""
        echo "Building Velopack Release v$BUILD_VERSION"
        vpk pack -u VelopackCSharpMaui -v "$BUILD_VERSION" -o "$RELEASE_DIR" -p "$PUBLISH_DIR" -f net10-x64-desktop ;;

    *)
        echo "MAUI does not support $OSTYPE; build this sample on macOS or Windows."
        exit 1 ;;
esac
