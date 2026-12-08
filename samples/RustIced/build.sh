#!/usr/bin/env bash
# Builds and packs the sample. Runs on Linux, macOS and Windows (Git Bash).
# Usage: ./build.sh <version> [extra vpk pack args...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

if [ "$#" -lt 1 ]; then
    echo "Version number is required."
    echo "Usage: ./build.sh <version> [extra vpk pack args...]"
    exit 1
fi

BUILD_VERSION="$1"
shift
RELEASE_DIR="$SCRIPT_DIR/releases"
PUBLISH_DIR="$SCRIPT_DIR/publish"

# vpk looks for a main executable named after the pack id
case "$OSTYPE" in
    msys* | cygwin* | win32*) EXE_SUFFIX=".exe" ;;
    *) EXE_SUFFIX="" ;;
esac

echo ""
echo "Compiling Rust/Iced with cargo..."
cargo build -r
mkdir -p "$PUBLISH_DIR"
cp "target/release/velorusticedsample$EXE_SUFFIX" "$PUBLISH_DIR/VeloRustIcedSample$EXE_SUFFIX"

echo ""
echo "Building Velopack Release v$BUILD_VERSION"
vpk pack -u VeloRustIcedSample -v "$BUILD_VERSION" -o "$RELEASE_DIR" -p "$PUBLISH_DIR" "$@"
