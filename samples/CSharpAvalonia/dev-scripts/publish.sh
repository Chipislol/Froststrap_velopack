#!/usr/bin/env bash
# Publishes the sample's releases with the local vpk built by ./build.sh.
# Usage: ./publish.sh [vpk publish args...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.."

"$SCRIPT_DIR/../../../build/Debug/net8.0/vpk" publish -o releases "$@"
