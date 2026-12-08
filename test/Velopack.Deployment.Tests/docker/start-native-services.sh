#!/usr/bin/env bash
# Starts the deployment-test services natively on Windows (Git Bash) and macOS, where the Linux docker
# containers in docker-compose.yml are not available (Windows CI runners cannot run Linux containers,
# and macOS runners have no docker daemon). Mirrors docker-compose.yml:
#   gitea 1.22 -> http://localhost:3122      azurite blob -> http://localhost:10000
#   gitea 1.24 -> http://localhost:3124      s3mock       -> http://localhost:9090
#   gitea latest -> http://localhost:3199    (gitlab has no Windows/macOS form and stays unavailable)
#
# Idempotent: services already responding on their port are left alone, so this coexists with a
# running docker compose stack and can be re-run freely. Ports/credentials must stay in sync with
# docker-compose.yml and Infra/DockerServices.cs / Infra/GiteaAdmin.cs.
#
# Requires: bash, curl, node/npm (azurite), java 17+ (s3mock). On macOS also xz (brew-installed
# automatically if missing) to unpack the gitea binaries. Service output goes to obj/native-services/*.log.
set -euo pipefail

case "$OSTYPE" in
    msys* | cygwin* | win32*) ON_WINDOWS=1 ;;
    *) ON_WINDOWS=0 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="$SCRIPT_DIR/../obj/native-services"
mkdir -p "$CACHE_DIR"
CACHE_DIR="$(cd "$CACHE_DIR" && pwd)"

GITEA_ADMIN_USER="velopack"
GITEA_ADMIN_PASSWORD="VelopackTest123!"
GITEA_ADMIN_EMAIL="velopack@example.com"
S3MOCK_VERSION="5.2.3"

fail() {
    echo "error: $*" >&2
    exit 1
}

# paths handed to native Windows programs (gitea.exe, java, node) as Windows paths
native_path() {
    if [ "$ON_WINDOWS" = 1 ]; then cygpath -w "$1"; else printf '%s\n' "$1"; fi
}

# Any HTTP response (including 4xx, e.g. azurite's 403 on unauthenticated requests) proves a live
# listener; only connection failures count as down. Without --fail, curl exits 0 on 4xx/5xx.
test_endpoint() {
    curl -s -o /dev/null --max-time 3 "$1"
}

wait_endpoint() {
    local name="$1" url="$2" timeout="${3:-90}"
    local deadline=$((SECONDS + timeout))
    while [ "$SECONDS" -lt "$deadline" ]; do
        if test_endpoint "$url"; then
            echo "$name is up at $url"
            return
        fi
        sleep 2
    done
    fail "$name did not become healthy at $url within ${timeout}s"
}

get_cached_file() {
    local url="$1" dest="$2"
    if [ ! -f "$dest" ]; then
        echo "Downloading $url" >&2
        curl -fsSL -o "$dest.download" "$url"
        mv -f "$dest.download" "$dest"
    fi
}

# Starts a long-running service detached from this script: nohup plus a subshell so it survives the
# script (and CI step) exiting, and output to a log file so nothing holds the step's output pipe open.
start_background() {
    local log="$1" workdir="$2"
    shift 2
    (cd "$workdir" && nohup "$@" >"$log" 2>&1 &)
}

# true when version $1 sorts before $2
version_lt() {
    [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$1" ]
}

get_gitea_binary() {
    local version="$1" legacy=0 exe os arch
    # gitea 28+ dropped the minimum-OS-version segment (windows-4.0, darwin-10.12) from asset names
    version_lt "$version" "28.0" && legacy=1

    if [ "$ON_WINDOWS" = 1 ]; then
        [ "$legacy" = 1 ] && os="windows-4.0" || os="windows"
        exe="$CACHE_DIR/gitea-$version.exe"
        get_cached_file "https://dl.gitea.com/gitea/$version/gitea-$version-$os-amd64.exe" "$exe"
        echo "$exe"
        return
    fi

    # macOS: gitea ships darwin binaries as bare .xz files; `xz -d` strips the suffix in place
    exe="$CACHE_DIR/gitea-$version"
    if [ ! -f "$exe" ]; then
        [ "$(uname -m)" = "arm64" ] && arch="arm64" || arch="amd64"
        [ "$legacy" = 1 ] && os="darwin-10.12" || os="darwin"
        get_cached_file "https://dl.gitea.com/gitea/$version/gitea-$version-$os-$arch.xz" "$exe.xz"
        command -v xz >/dev/null || brew install xz >&2
        xz -d -f "$exe.xz" || fail "xz failed to decompress gitea $version"
        chmod +x "$exe"
    fi
    echo "$exe"
}

start_gitea() {
    local version="$1" port="$2"
    local health="http://localhost:$port/api/healthz"
    if test_endpoint "$health"; then
        echo "gitea $version already running on port $port, skipping"
        return
    fi

    local exe workdir confdir appini
    exe="$(get_gitea_binary "$version")"
    workdir="$CACHE_DIR/gitea-$version-data"
    confdir="$workdir/custom/conf"
    appini="$confdir/app.ini"
    mkdir -p "$confdir"
    if [ ! -f "$appini" ]; then
        cat >"$appini" <<EOF
RUN_MODE = prod

[server]
HTTP_PORT = $port
ROOT_URL = http://localhost:$port/
OFFLINE_MODE = true

[database]
DB_TYPE = sqlite3

[security]
INSTALL_LOCK = true

[log]
LEVEL = Warn
EOF
    fi

    local native_work native_ini
    native_work="$(native_path "$workdir")"
    native_ini="$(native_path "$appini")"

    # Initialize the DB and create the admin user BEFORE starting the server: the gitea CLI opens the
    # sqlite database directly and would contend with a running server for the write lock.
    GITEA_WORK_DIR="$native_work" "$exe" migrate --config "$native_ini" >/dev/null 2>&1 || true
    local create_output
    if ! create_output="$(GITEA_WORK_DIR="$native_work" "$exe" admin user create --config "$native_ini" --admin \
        --username "$GITEA_ADMIN_USER" --password "$GITEA_ADMIN_PASSWORD" --email "$GITEA_ADMIN_EMAIL" \
        --must-change-password=false 2>&1)"; then
        case "$create_output" in
            *"already exists"*) ;;
            *) fail "gitea $version admin user create failed: $create_output" ;;
        esac
    fi

    start_background "$CACHE_DIR/gitea-$version.log" "$workdir" env GITEA_WORK_DIR="$native_work" "$exe" web --config "$native_ini"
    wait_endpoint "gitea $version" "$health"
}

find_azurite() {
    if command -v azurite-blob >/dev/null; then
        command -v azurite-blob
        return
    fi

    # the npm global bin dir is usually on PATH; otherwise look under the npm prefix. `npm prefix -g`
    # prints an empty string on some runner images (e.g. blacksmith windows), so fall back to
    # `npm config get prefix`.
    local prefix
    prefix="$(npm prefix -g 2>/dev/null | tr -d '\r')"
    [ -n "$prefix" ] || prefix="$(npm config get prefix 2>/dev/null | tr -d '\r')"
    [ -n "$prefix" ] || return 1
    [ "$ON_WINDOWS" = 1 ] && prefix="$(cygpath -u "$prefix")" || prefix="$prefix/bin"

    # npm writes a plain sh shim (alongside .cmd/.ps1 ones on Windows), which bash runs on every OS
    [ -f "$prefix/azurite-blob" ] && echo "$prefix/azurite-blob"
}

start_azurite() {
    # probing "/" of azurite returns 400 (invalid request), which test_endpoint counts as alive
    local probe="http://127.0.0.1:10000/devstoreaccount1?comp=list"
    if test_endpoint "$probe"; then
        echo "azurite already running on port 10000, skipping"
        return
    fi

    local shim
    if ! shim="$(find_azurite)"; then
        echo "Installing azurite via npm"
        npm install -g azurite >/dev/null || fail "npm install -g azurite failed"
        shim="$(find_azurite)" || fail "azurite-blob not found after npm install -g azurite"
    fi

    local datadir="$CACHE_DIR/azurite-data"
    mkdir -p "$datadir"
    # --skipApiVersionCheck/--loose mirror docker-compose.yml (newer Azure SDKs send API versions
    # azurite does not know yet)
    start_background "$CACHE_DIR/azurite.log" "$CACHE_DIR" "$shim" --blobHost 127.0.0.1 --blobPort 10000 \
        --location "$(native_path "$datadir")" --silent --skipApiVersionCheck --loose
    wait_endpoint "azurite" "$probe"
}

start_s3mock() {
    local probe="http://localhost:9090/"
    if test_endpoint "$probe"; then
        echo "s3mock already running on port 9090, skipping"
        return
    fi

    command -v java >/dev/null || fail "java is required to run S3Mock natively but was not found on PATH"

    local jar="$CACHE_DIR/s3mock-$S3MOCK_VERSION-exec.jar"
    get_cached_file "https://repo1.maven.org/maven2/com/adobe/testing/s3mock/$S3MOCK_VERSION/s3mock-$S3MOCK_VERSION-exec.jar" "$jar"
    start_background "$CACHE_DIR/s3mock.log" "$CACHE_DIR" java -jar "$(native_path "$jar")"
    wait_endpoint "s3mock" "$probe" 120
}

start_gitea "1.22.6" 3122
start_gitea "1.24.7" 3124
latest="$(curl -fsSL "https://dl.gitea.com/gitea/version.json" | tr -d '[:space:]' \
    | sed -n 's/.*"latest":{[^}]*"version":"\([^"]*\)".*/\1/p')"
[ -n "$latest" ] || fail "could not read the latest gitea version"
start_gitea "$latest" 3199
start_azurite
start_s3mock

echo ""
echo "All native deployment-test services are up (gitlab is unavailable on Windows/macOS; its tests skip)."
