#!/usr/bin/env bash
# Builds and packs the sample. Runs on Linux, macOS and Windows (Git Bash).
# Usage: ./build.sh <version> [extra vpk pack args...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ "$#" -lt 1 ]; then
    echo "Version number is required."
    echo "Usage: ./build.sh <version> [extra vpk pack args...]"
    exit 1
fi

BUILD_VERSION="$1"
shift
RELEASE_DIR="$SCRIPT_DIR/releases"
PUBLISH_DIR="$SCRIPT_DIR/publish"

ARCH="$(uname -m)"
PUBLISH_ARGS=(--self-contained)
PACK_ARGS=()
case "$OSTYPE" in
    darwin*)
        [ "$ARCH" = "arm64" ] && RID="osx-arm64" || RID="osx-x64" ;;
    linux*)
        [ "$ARCH" = "aarch64" ] && RID="linux-arm64" || RID="linux-x64" ;;
    msys* | cygwin* | win32*)
        # framework-dependent on Windows; vpk installs the .NET runtime with the app
        RID="win-x64"
        PUBLISH_ARGS=(--no-self-contained)
        PACK_ARGS=(-f net8-x64-desktop) ;;
    *)
        echo "Unsupported OS type: $OSTYPE"
        exit 1 ;;
esac

echo "Using RID: $RID"

echo ""
echo "Compiling VelopackCSharpAvalonia with dotnet..."
dotnet publish -c Release "${PUBLISH_ARGS[@]}" -r "$RID" -o "$PUBLISH_DIR"

echo ""
echo "Building Velopack Release v$BUILD_VERSION"
vpk pack -u VelopackCSharpAvalonia -v "$BUILD_VERSION" -o "$RELEASE_DIR" -p "$PUBLISH_DIR" ${PACK_ARGS[@]+"${PACK_ARGS[@]}"} "$@"
