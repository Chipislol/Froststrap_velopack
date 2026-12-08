#!/usr/bin/env bash
# Like ../build.sh, but builds Velopack from this repo first and packs with the local vpk.
# Runs on Linux, macOS and Windows (Git Bash). Needs cargo, dotnet and nbgv (dotnet tool install -g nbgv);
# on Windows also the C++ build tools ("Desktop development with C++" workload).
# Usage: ./build.sh <version> [extra vpk pack args...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$SCRIPT_DIR/../../.."

if [ "$#" -lt 1 ]; then
    echo "Version number is required."
    echo "Usage: ./build.sh <version> [extra vpk pack args...]"
    exit 1
fi

BUILD_VERSION="$1"
shift
RELEASE_DIR="$SCRIPT_DIR/../releases"
PUBLISH_DIR="$SCRIPT_DIR/../publish"

ARCH="$(uname -m)"
CARGO_ARGS=()
PACK_ARGS=()
case "$OSTYPE" in
    darwin*)
        [ "$ARCH" = "arm64" ] && RID="osx-arm64" || RID="osx-x64" ;;
    linux*)
        [ "$ARCH" = "aarch64" ] && RID="linux-arm64" || RID="linux-x64" ;;
    msys* | cygwin* | win32*)
        RID="win-x64"
        # setup.exe/stub.exe, and the MSI with the sample's installer texts
        CARGO_ARGS=(--features windows)
        PACK_ARGS=(--msi
            --instWelcome "$SCRIPT_DIR/installer-welcome.txt"
            --instReadme "$SCRIPT_DIR/installer-readme.md"
            --instLicense "$SCRIPT_DIR/installer-license.md"
            --instConclusion "$SCRIPT_DIR/installer-conclusion.txt") ;;
    *)
        echo "Unsupported OS type: $OSTYPE"
        exit 1 ;;
esac

echo "Using RID: $RID"

cd "$REPO_DIR"

echo ""
echo "Building Velopack Rust"
cargo build ${CARGO_ARGS[@]+"${CARGO_ARGS[@]}"}

echo ""
echo "Building Velopack Vpk"
dotnet build src/vpk/Velopack.Vpk/Velopack.Vpk.csproj

cd "$SCRIPT_DIR/.."

echo ""
echo "Compiling VelopackCSharpAvalonia with dotnet..."
dotnet publish -c Release --self-contained -r "$RID" -o "$PUBLISH_DIR" -p:UseLocalVelopack=true

echo ""
echo "Building Velopack Release v$BUILD_VERSION"
"$REPO_DIR/build/Debug/net8.0/vpk" pack -u VelopackCSharpAvalonia -v "$BUILD_VERSION" -o "$RELEASE_DIR" -p "$PUBLISH_DIR" \
    ${PACK_ARGS[@]+"${PACK_ARGS[@]}"} "$@"
