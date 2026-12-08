#!/usr/bin/env bash
# Stamps the Nerdbank.GitVersioning version into the cargo workspace before a CI build.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="$(nbgv get-version -v NuGetPackageVersion | tr -d '[:space:]')"

echo "Setting version to $version"

# the workspace version line in Cargo.toml
sed -i.bak -E "s/^version[[:space:]]*=[[:space:]]*\".*\"/version = \"$version\"/" "$root/Cargo.toml"

# Cargo.lock, so --locked builds still accept the new workspace version
sed -i.bak "s/\"0\.0\.0-local\"/\"$version\"/g" "$root/Cargo.lock"

rm -f "$root/Cargo.toml.bak" "$root/Cargo.lock.bak"

cp -f "$root/src/README_NUGET.md" "$root/src/lib-rust/README.md"
