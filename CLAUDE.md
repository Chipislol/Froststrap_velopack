# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

**Keep this CLAUDE.md file up to date.** When the user tells you something about the project (conventions, patterns, warnings), eagerly add it here. If you make changes that conflict with what's documented here, update this file to match. The user will use git to revert if they disagree.

## Project Overview

Velopack is an installation and auto-update framework for cross-platform desktop applications. It has a C#/.NET frontend (library + CLI tool called `vpk`) and a Rust backend (update binaries for Windows/macOS/Linux). The library supports C# and Rust clients.

## CRITICAL: Do Not `cd` to the Repo Root

**The working directory is ALREADY the repo root.** Never write `cd /c/Source/velopack &&` or any variation — you are already there. Just run commands directly (e.g. `cargo build`, `dotnet test test/Velopack.Tests`). You may `cd` into a subdirectory if a specific task genuinely requires it, but never `cd` to the repo root itself.

## Build Commands

```bash
# .NET (main solution)
dotnet build                          # Build all .NET projects (Debug)
dotnet build -c Release               # Build all .NET projects (Release)

# Rust
cargo build                           # Build all Rust workspace members (Debug)
cargo build --release                  # Build all Rust workspace members (Release)
cargo bw                              # Alias for `cargo build --features windows` — required on Windows
                                      # to also build stub.exe/setup.exe (needed by packaging tests)
```

## Test Commands

```bash
# Run all .NET tests
dotnet test

# Run a specific test project (must use --project)
dotnet test --project test/Velopack.Tests
dotnet test --project test/Velopack.CommandLine.Tests
# Velopack.Packaging.Tests runs in well under a minute since TestApp publishes are
# cached per process and collections parallelize; running the whole project is fine.
# Targeted subsets: tests use xunit v3 on Microsoft.Testing.Platform, so filters go
# after `--` and use --filter-class / --filter-method with * wildcards
# (NOT the old VSTest --filter "FullyQualifiedName~..." syntax):
dotnet test --project test/Velopack.Packaging.Tests -- --filter-class "*MsiTests"

# Run a single test by name
dotnet test --project test/Velopack.Tests -- --filter-method "*TestMethodName*"

# Rust tests
cargo test
```

**Run tests locally in Debug (the default), never `-c Release`.** In Debug, `HelperFile` and
`PathHelper.GetRustBuildOutputDir()` resolve unsuffixed rust binaries from `target/debug`, so a plain
`cargo build` (add `--features windows` on Windows) is all the setup needed. Release-mode tests
expect CI's arch-suffixed vendored binaries (`update_x64.exe` etc.) — do not fake those locally by
copying files into `target/release`.

## Repository Structure

```
src/
├── lib-csharp/          # Core C# library (Velopack NuGet package)
│   ├── Sources/         # Update sources (Velopack Flow, GitHub, GitLab, Gitea, HTTP, file)
│   ├── Locators/        # Platform-specific app locators (Windows, Linux, OSX)
│   ├── NuGet/           # Package handling (ZipPackage, PackageManifest)
│   └── UpdateManager.cs, VelopackApp.cs  # Primary public API
├── lib-rust/            # Core Rust library
├── bins/                # Rust update binaries (update.exe, UpdateNix, UpdateMac)
├── vpk/                 # CLI tool entry point
│   ├── Velopack.Core/           # Core CLI abstractions
│   ├── Velopack.Packaging/      # Base packaging logic
│   ├── Velopack.Packaging.Windows/  # MSI, setup.exe (Handlebars templates)
│   ├── Velopack.Packaging.Unix/     # AppImage, tarball
│   ├── Velopack.Deployment/     # Upload to GitHub, S3, Azure, etc.
│   ├── Velopack.Flow/           # Application flow/orchestration
│   └── Velopack.Vpk/           # CLI entry using System.CommandLine
└── wix-dll/             # WiX MSI integration
test/
├── Velopack.Tests/              # Core library unit tests
├── Velopack.Packaging.Tests/    # Packaging/CLI tests
├── Velopack.CommandLine.Tests/  # CLI command parsing tests
├── Velopack.Deployment.Tests/   # vpk destination + cross-language update-source tests (docker stack)
├── TestApp/                     # Test application used by integration tests
├── fixtures/                    # Test fixture files
├── PathHelper.cs                # Shared test utilities (linked into all test projects)
└── GlobalUsings.cs              # Shared usings (linked into all test projects)
samples/                         # Example apps (C#, Rust)
```

## Architecture

**Core libraries**: `lib-csharp` and `lib-rust` are the two core libraries and must be kept in sync. The libraries invoke the update binaries (`src/bins/` — e.g. `update.exe`) to perform actual install/update operations.

**Backwards compatibility**: Changes to the CLI/binaries must be backwards compatible, because older library versions shipped with apps in the field may call newer executables.

### Update Flow

1. **`VelopackApp.Run()`** executes at app startup. It handles fast-exit lifecycle hooks invoked by the update binary (`--veloapp-install`, `--veloapp-updated`, `--veloapp-obsolete`, `--veloapp-uninstall` — each with a version arg). These hooks have strict time limits (15-30s) and the process is killed if exceeded. It also auto-applies pending updates if a newer local package exists, fires `OnFirstRun`/`OnRestarted` callbacks based on environment variables (`VELOPACK_FIRSTRUN`, `VELOPACK_RESTART`), and cleans up old packages.

2. **`UpdateManager.CheckForUpdatesAsync()`** queries an `IUpdateSource` for the remote release feed, compares against the installed version, and builds a delta strategy. It selects deltas if: they exist, there are ≤10 in the chain, and their total size < the full package size. Returns `UpdateInfo` with `TargetFullRelease` and `DeltasToTarget[]`.

3. **`UpdateManager.DownloadUpdatesAsync()`** acquires a lock (`PackagesDir/.velopack_lock`), downloads deltas (or falls back to full package), verifies checksums (SHA256 preferred, SHA1 fallback), then invokes the update binary's `patch` command to reconstruct the full package from deltas. On Windows, it also extracts the new `Update.exe` from the downloaded package. Local paths for feed assets always go through `PathUtil.GetSafeFilename` (C#, via `IVelopackLocator.GetLocalPackagePath`) / `misc::get_safe_filename` (Rust, via `local_package_path`): only the last path segment of `FileName` is kept, so a feed may reference packages in sub-folders or at absolute URLs (#596) and can never write outside `PackagesDir`. The raw `FileName` is still what gets resolved against the source's base URL/directory for the download.

4. **`UpdateManager.ApplyUpdatesAndRestart()`** invokes the update binary's `apply` command with `--waitPid`, `--rootDir`, `--packageDir`, and optional `--package` and restart args, then exits the app. The update binary waits for the app to exit, extracts the package, calls the app's fast-exit hooks, and relaunches.

### Packaging Flow

The `vpk pack` command (`PackageBuilder<T>` in `Velopack.Packaging`) runs platform-specific command runners:

1. **Preprocessing**: Locates the main executable, detects CPU architecture from the binary, copies files to a staging directory. On Windows: embeds icon in Update.exe, removes ClickOnce manifests, creates execution stubs. On Linux: builds an AppDir with `AppRun` script, `.desktop` file, and icon hierarchy. On macOS: creates or validates `.app` bundle structure.

2. **Code signing** (signtool `--signParams` on Windows only; `--signTemplate` and Azure Trusted Signing of Windows packages on all OSes; `codesign` on macOS): Signs all PE/Mach-O binaries. Supports `signtool.exe` (`--signParams`), custom sign templates, Azure Trusted Signing, and `codesign` with optional notarization (macOS).
   - **Azure Trusted Signing** (`--azureTrustedSignFile`, all OSes) does not use signtool: `Velopack.Packaging.Windows/Signing/` is a managed Authenticode signer (PE digest/embed + `SignedCms`, RFC3161 timestamp from `timestamp.acs.microsoft.com`) whose RSA key calls `Azure.CodeSigning.Sdk`. MSI files (Windows only) are signed via the `AzureSign.Core` package. Already-signed files are skipped: on Windows only if the signature is trusted (`CodeSign.ShouldSign`), on Linux/macOS if the PE has any certificate table. One `AzureTrustedSigner` is reused for the whole pack so the credential and certificate chain are fetched once; if the profile certificate rotates mid-pack (service reports another cert, or the signature does not verify with the cached one) the chain is refetched once and the file retried, for PE and MSI alike. Unlisted `ExcludeCredentials` are force-enabled only on Windows (Dlib parity); elsewhere SDK defaults apply, keeping SharedTokenCache/InteractiveBrowser off. After signing an MSI only signature integrity + signer certificate are checked, not trust (Private Trust profiles chain to roots Windows does not trust).

3. **Package creation** (parallel): Builds multiple outputs simultaneously:
   - **Release package** (`.nupkg`): ZIP with `lib/app/` containing all app files + update binary + `sq.version` manifest, plus a `.nuspec` with metadata. This is the canonical package format.
   - **Portable package**: On Windows: ZIP with `Update.exe`, `current/` dir, execution stub, and `.portable` marker. On Linux: AppImage (squashfs appended to runtime binary). On macOS: ditto ZIP of `.app` bundle.
   - **Setup installer**: On Windows: `setup.exe` template with the `.nupkg` appended as a bundle (offset+length header + signature). Optional MSI via WiX 5 compilation from Handlebars templates. On macOS: `.pkg` via `pkgbuild`.
   - **Delta package** (`.delta.nupkg`): Created if a previous release exists. Compares files between old and new releases — unchanged files get zero-length `.diff` markers, changed files get zstd patches (`.zsdiff`), new files included as-is. zstd is the only supported patch format (creation and apply); zstd being unavailable fails delta creation. Legacy `.bsdiff`/msdelta patches are rejected with an "Unsupported patch format" error on apply. vpk shells out to `zstd` once per changed file (`Zstd.cs`); on Windows `zstd.exe` mangles non-ASCII argument characters (facebook/zstd#3882), so when any path is non-ASCII the files are moved into a temp dir under ASCII names and zstd runs there with relative paths.

4. **Post-processing**: Writes `releases.<channel>.json` (asset feed for update clients) and legacy `RELEASES` file.

**`--signTemplate`** (`CodeSign.Sign`): the template is a shell command, run by `cmd.exe /C` on Windows and by
`bash -c` on Linux/macOS (passed via `ArgumentList`, unescaped, so quotes/`$VAR`/backticks behave as in bash).
On bash, `{{file}}` is replaced with `'\''`-escaped single-quoted paths, closing any `"`/`'` string the
placeholder sits in so each path stays one word. Do not reintroduce template escaping.

## No dialogs; update failures go to the app (src/l18n)

The Setup/Update binaries show **no GUI** (xdialog was removed: on Linux alone it was ~200 crates and ~6.8 MB of the
8.5 MB `update`). `velopack_l18n` keeps the old function names so callers are unchanged:
- Former dialogs (`dialogs.rs`) only log; progress (`progress.rs`) logs the start, every 25% and the end.
- Questions take the answer a user would normally pick: elevate (the OS prompt from pkexec/osascript/UAC is the
  confirmation), install missing runtimes, repair/overwrite in Setup. With `--silent` the old silent answers stay
  (elevation refused, update-time runtime install cancelled).
- Only exception: a **Setup** error on Windows is shown in a plain localized `MessageBoxW` (unless `--silent`), so a
  failed install is not invisible. Translations are therefore still compiled into Setup.exe and the WiX dll only.
- **Update failures:** `commands::apply` writes `{packagesDir}/.velopack_update_failed.json` (`{"version", "message"}`,
  `lib-rust/src/update_failure.rs`) before restarting the old version. `VelopackApp` consumes it on the next start and
  calls `on_update_failed` (Rust) / `OnUpdateFailed` (C#, `UpdateFailure.cs`) once; while a failure is pending,
  auto-apply on startup is skipped so the app can report it instead of exiting again. Keep both readers in sync.
- The command line (`apply`, `start`, `patch`, `uninstall`, `update-self`, `--silent`, …) is unchanged: older
  libraries calling a newer `Update.exe` must keep working.

## Windows 7 support

Our x86/x64 final artifacts — the binaries (update/setup/stub/testapp) and velopack_wix.dll (loaded by our MSI) — must
keep working on Windows 7. They are built on stable for the regular `*-pc-windows-msvc` targets, whose std statically
imports five Win8+ functions (`WaitOnAddress`/`WakeByAddressSingle`/`WakeByAddressAll`, `ProcessPrng`,
`GetSystemTimePreciseAsFileTime`), and windows-core links `CoTaskMemAlloc`/`CoTaskMemFree`/`CoCreateFreeThreadedMarshaler`
from `combase.dll` (Windows 8+; Windows 7 has them in ole32). `src/win7-shims` (`velopack_win7_shims::link_win7_shims!()`, invoked in the root of
each of those crates) defines the `__imp_` symbols for them via `global_asm!`, so the imports vanish and calls go through
shims that use the real function when present and a Win7 fallback otherwise. Do not move back to the tier 3
`*-win7-windows-msvc` targets (nightly + `-Z build-std` only, and they break on nightly).
- **Never link the shims into libraries end users link or load themselves**: only into our own final artifacts that
  users don't consume directly.
- A new such artifact invokes `link_win7_shims!()` in its own root: the symbols have to be in the final crate's own
  object (an rlib definition loses to the import library), and `global_asm!` keeps them out of a cdylib's export
  table, unlike `#[export_name]`.
- If a new Rust version makes std import another Win8+ function, add a shim for it in `src/win7-shims` (both arch
  variants of the macro; x86 symbols are stdcall-decorated, e.g. `__imp__WaitOnAddress@16`).
- Never statically import Windows 8+ APIs; resolve them at runtime with `libloading` (see `splash.rs`/`mitigate.rs`).
- A new missing import shows up as setup/update exiting with `0xC0000139` (STATUS_ENTRYPOINT_NOT_FOUND) on Windows 7.
  If it comes from our own code or crates (e.g. xdialog), fix the caller there; shim only what std/windows-core link.
- CI covers this with the `win7` job in `build-tests.yml`: it boots a Win7 SP1 qcow2 under QEMU/KVM and runs
  `CrossCompile.RunCrossAppWindows7` over SSH (`VELOPACK_WIN7_SSH=user:password@host:port`). The .NET 8 TestApp
  can't run on Win7, so it uses the x64 and x86 rust testapp packages (`-rust` / `-rust-x86` artifact ids; the
  x86 testapp ships as `testapp_x86.exe`, and x86 runs under WOW64 on the x64 VM). Commands run through a scheduled
  task in the desktop session, since Win32-OpenSSH kills a session's child processes (e.g. Update.exe) on exit.
- The image is built by the private `velopack/win7-build` repo (unattended install from the stock ISO, see its README);
  every push there replaces `ghcr.io/velopack/win7-build:latest`, which the `win7` job pulls with ORAS using its own
  `GITHUB_TOKEN` (`packages: read`; this repo has Read access under the package's "Manage Actions access"). To change
  the VM (installed updates, settings, OpenSSH), change that repo, not this one.

## 32-bit ARM Linux

32-bit ARM (`RuntimeCpu.arm`, RID `linux-arm`) means **ARMv7 hard-float only**, the same baseline as .NET's
`linux-arm`. `UpdateNix_arm` and `testapp_linux_arm` are `armv7-unknown-linux-musleabihf`, and the AppImage runtime is
type2-runtime's `runtime-armhf`. Soft-float (armel) and ARMv6 (Pi Zero / Pi 1) are not supported; C# maps only
`Architecture.Arm` (not `Armv6`) to `RuntimeCpu.arm`.

## Locators

Locators (`IVelopackLocator` in C#, `VelopackLocator` in Rust) resolve platform-specific paths and app metadata. Both implementations follow the same logic and must stay in sync. All locators read app identity (ID, version, channel) from a `sq.version` manifest file.

**Windows** (`WindowsVelopackLocator` / `locator.rs`):
- Discovers install by finding `Update.exe` in the parent directory of the running executable
- Layout: `{RootAppDir}/Update.exe`, `{RootAppDir}/current/sq.version`, `{RootAppDir}/current/<app files>`
- Packages: `{RootAppDir}/packages/` if writable, otherwise falls back to `{LocalAppData}/{AppId}/packages/` (copies Update.exe there too). This fallback handles MSI installs to read-only locations like Program Files.
- Portable mode: detected by presence of `.portable` file in RootAppDir
- Legacy fallback: if no manifest, tries parsing version from `app-{version}` directory name

**Linux** (`LinuxVelopackLocator` / `locator.rs`):
- Apps are distributed as AppImage files. When an AppImage runs, it mounts a filesystem containing the app. The locator detects this by finding `/usr/bin/` in the current exe path and extracting the mount root before it.
- Requires `$APPIMAGE` environment variable (set automatically by AppImage runtime) pointing to the .AppImage file on disk
- Layout inside the mounted AppImage: `{root}/usr/bin/UpdateNix`, `{root}/usr/bin/sq.version`, `{root}/usr/bin/<app files>`
- Packages: `/var/tmp/velopack/{AppId}/packages/` (persists across reboots)
- Never portable

**macOS** (`OsxVelopackLocator` / `locator.rs`):
- Discovers install by finding `.app/` in the current exe path, extracting the bundle root
- Layout: `{App}.app/Contents/MacOS/UpdateMac`, `{App}.app/Contents/MacOS/sq.version`
- Packages: `~/Library/Caches/velopack/{AppId}/packages/`
- Never portable

**TestVelopackLocator** (C# only): Mock locator for unit tests — all properties throw unless explicitly set in the constructor.

## Fork-specific setup

This is a hard fork. Releases are GitHub releases only (no NuGet or crates.io publishing). The Python,
Node.js/TypeScript and C++ bindings (`lib-python`, `lib-nodejs`, `lib-cpp`), their samples and harnesses, and the
cross-language type generator were removed.
- **Embedded mode:** when `.git/HEAD` doesn't exist (submodule checkout or a plain source tree, e.g. nix),
  `src/Directory.Build.props` sets `VelopackEmbedded=true`:
  - NBGV reads the version from `version.json` without git (`NBGV_GitEngine=Disabled`).
  - SourceLink is skipped and no NuGet package is generated.
  - `lib-csharp` builds only `net11.0`.
  - To pack from such a checkout anyway, pass `-p:VelopackEmbedded=false`.
- **Releases:** `.github/workflows/github-release.yml` (manual):
  - Builds the update binaries: Windows x86/x64 (+ `velopack_wix` dll), `UpdateMac_x64`, `UpdateMac_arm64`, `UpdateNix_x64`, `UpdateNix_arm64`.
  - Packs them into `vpk.<ver>.nupkg`. Only binaries that were built are packed (`Exists` conditions in `Directory.Build.targets`).
  - Publishes the `vpk` and `Velopack` nupkgs to a release tagged `v<ver>`; the `v` prefix avoids clashing with upstream's plain version tags.
- **macOS update binary is per-architecture** (no universal/lipo binary): vendor has `UpdateMac_x64` and `UpdateMac_arm64`.
  `vpk pack` on macOS takes the arch from `--runtime osx-x64|osx-arm64`, otherwise from the main executable's Mach-O header
  (`BinDetect.GetMachOArchitecture`); a universal main executable needs an explicit `--runtime`. Inside the app bundle the
  binary is still named `UpdateMac`, so locators are unchanged.
- **macOS `.pkg` installs are user-owned:** the pkg `postinstall` (`OsxBuildTools.cs`) chowns the installed `.app` to the
  installing user (skipped when `$USER` is empty or root, e.g. MDM). pkgbuild writes the bundle as root, which made every
  update fail the bundle swap and fall back to the osascript admin prompt.
- **Update binary size** (they ship inside every app, so size matters):
  - Release profile uses `panic = "abort"` and `strip = true` on top of `opt-level = "z"`/LTO. Nothing catches panics;
    `log-panics` still logs them.
  - `regex-lite` instead of `regex` (ASCII-only matching; the patterns are version/filename patterns).
  - `zip` uses only `deflate-flate2-zlib-rs` (no zopfli compressor).
  - `fluent-langneg` is 0.13 (the version `fluent-bundle` already uses) **without** the `cldr` feature: 0.14 pulled in a
    second ICU 1.x crate stack, and `cldr` on 0.13 adds ~300 KB of likely-subtags data. The one case that data handled
    for our locales, Traditional Chinese (zh-HK/zh-MO/zh-Hant → zh-TW), is mapped explicitly in `l18n/src/localization.rs`.
  - No single-use helper crates where std or a few lines do (e.g. `LazyLock` instead of `lazy_static`, our own
    `format_disk_space` instead of `pretty-bytes-rust`).
  - No `anyhow`: the bins use `velopack_bins::shared::error` (`Error`, `Result`, `Context`, `bail!`, `err!`), which keeps
    the wrapped error so `downcast_ref` still finds `io::Error`/`clap::Error`/`SetupError` through added context.
    `lib-rust` and `wix-dll` return `velopack::Error`; `l18n` returns its own `ElevationRefused`.
  - Froststrap builds UpdateMac/UpdateNix with `-Z build-std=std,panic_abort -Z build-std-features=optimize_for_size`
    (nightly + `rust-src`, see its xtask `build_update_binaries`): UpdateMac arm64 1.22 MB -> 0.96 MB. Adding
    `-Zunstable-options -Cpanic=immediate-abort` saves another ~100 KB but panics then bypass `log-panics` entirely.
    Windows keeps the prebuilt std: with build-std + LTO, recent nightlies fail to link
    `core::os::windows::__fastfail` (LNK2019 from `compiler_builtins` and `std::process::abort`), and the Win7 shims are
    verified against the prebuilt std.
  - Measured but not worth it: `opt-level = "s"` (larger), slimming clap features.
  - Measured, not yet applied: zstd with `default-features = false` (no legacy decoders / dictionary builder; only
    `Decoder::with_dictionary` is used) saves ~100 KB; keeping `ureq::Error` out of `velopack::Error` (e.g. storing it as
    a `String`) saves ~50 KB, because formatting the error otherwise links ureq/rustls error code into UpdateMac.
  - No dialog GUI at all (see "No dialogs" above): Linux `update` went from 8.5 MB to 1.6 MB. The 40 `locales/*.ftl`
    (~600 KB) are only linked where something still formats them (Setup.exe errors, the WiX dll); all 40 are kept.
- **Versioning:** `develop` is a public-release branch, so versions are plain `1.3.N`.

## Key Conventions

- **Do not `cd` to the repo root** — you are already there. Never prefix commands with `cd /c/Source/velopack &&`. You may `cd` into a subdirectory only if genuinely needed.
- **Test framework**: xunit v3. Test helpers in `test/PathHelper.cs` — use `PathHelper.GetFixturesDir()` for test fixture paths and `PathHelper.IsCI` to detect CI.
- **Versioning**: Nerdbank.GitVersioning (NBGV) — version derived from git height, not manually set.
- **Assembly signing**: All assemblies signed with `src/Velopack.snk`.
- **Build output**: Goes to `build/{Configuration}/{TargetFramework}/` (not default `bin/`).
- **Rust output**: `target/debug/` or `target/release/`.
- **Main branch**: `develop` (not `main`/`master`). Upstream releases from `master`; this fork releases from `develop` (see above).
- **Nullable reference types**: Enabled across all C# projects.
- **C# lang version**: `latest`.
- **Max line length**: 150 characters (C# and Rust).
- **Indent**: 4 spaces for C#, 2 spaces for XML/csproj/props, spaces everywhere (no tabs).
- **Rust formatting**: Always run `rustfmt` on Rust files after finishing edits, with
  `--config indent_style=Block,format_strings=false`: `rustfmt.toml` enables unstable options that only nightly rustfmt
  applies, and the code is formatted without them, so plain nightly `rustfmt` reformats whole files.
  `src/bins/src/windows/runtimes.rs` is hand-formatted; don't run rustfmt on it.
- **Checking Windows/Linux code from macOS** (needs nightly + `rust-src`; C build scripts are skipped via `links` overrides):
  `cargo check -Z build-std=std,panic_abort --target x86_64-pc-windows-msvc -p velopack_bins --features windows -p velopack_wix
  --config 'target.x86_64-pc-windows-msvc.zstd.rustc-link-lib=[]' --config 'target.x86_64-pc-windows-msvc.ring_core_0_17_14_.rustc-link-lib=[]'`
- **Scripts are bash only** — no `.bat`/`.cmd`/`.ps1`, in the repo or inline in workflows. On Windows they run
  under Git Bash (it ships with Git for Windows and is the `bash` on GitHub's Windows runners).
  - One `.sh` per task that branches on `$OSTYPE` (`msys`/`cygwin`/`win32` = Windows, `darwin*`, `linux*`) rather
    than per-OS scripts. Start with `#!/usr/bin/env bash` + `set -euo pipefail`, stay `shellcheck`-clean.
  - Must run on macOS's bash 3.2: no `mapfile`/`readarray`, no associative arrays, and expand possibly empty
    arrays as `${arr[@]+"${arr[@]}"}` (a bare `"${arr[@]}"` errors under `set -u`).
  - Pass paths to native Windows tools through `cygpath -w` when they need a Windows path.
  - Every workflow sets `defaults: run: shell: bash`, and composite actions put `shell: bash` on each step.
    Windows runners otherwise default to PowerShell.
  - `.gitattributes` forces `*.sh` to LF; new scripts need the exec bit (`git update-index --chmod=+x`).
  - The one exception is the Defender toggle in `.github/actions/job-setup`: `Set-MpPreference` is a cmdlet only,
    so that bash step calls `powershell.exe -Command` for that single line.
  - `test/fixtures/packages/**/install.ps1` is NuGet package test data, not a script we run.

## Deployment Tests (test/Velopack.Deployment.Tests)

Covers every `vpk` upload/download destination (local, S3, Azure, Gitea x3 versions, GitHub) and
update-*source* tests run in C# (in-process) and Rust (CLI harness in `harnesses/rust`). Destinations/sources run against a local docker
stack (Gitea, GitLab, Azurite, S3Mock), except GitHub which is live and uses a 5-repo lock pool
(`caesay/velopack-test-{1..5}`).

- **Start the stack once**, then re-run tests freely (see `test/Velopack.Deployment.Tests/docker/README.md`):
  ```bash
  docker compose -f test/Velopack.Deployment.Tests/docker/docker-compose.yml up -d
  ```
  GitLab takes several minutes to become healthy on first boot; other services are up in seconds.
- Tests **self-skip (never fail)** when a service, toolchain, or token is unavailable.
- **Live GitHub tests are currently disabled** (`DeploymentTestEnv.GitHubTestsDisabled = true`): their lock-pool
  polling shares the CI token's API rate limit and starved concurrent runs. Flip the flag to re-enable.
- Live GitHub tests need the `VELOPACK_DEPLOYMENT_TEST_TOKEN` env var (on Windows a User-level
  variable works — tests also read `EnvironmentVariableTarget.User`).
- The Rust harness is built once per test session; a missing cargo skips just its rows.
- **Avoid running test projects in parallel processes** — the C# TestApp is published once per
  test process (cached in `Velopack.TestCommon.TestApp`; the test string is injected via a
  `test_string.txt` file at pack time, not compiled in), but that publish still writes referenced
  projects' outputs to the shared `build/{Configuration}/` dir, so concurrent processes can race.

## Supply-chain audit

- `.github/scripts/supply_chain_audit.py` audits advisories for Rust (`cargo deny`).
- PR/push builds (`build-tests.yml` → `supply-chain`) gate on `cargo deny check bans licenses sources`, but only fail on advisories the change **introduces** vs the base commit (`diff --base`); pre-existing ones are warnings.
- `supply-chain.yml` runs daily on `develop` (`report`) and keeps one open issue labelled `supply-chain` while advisories exist, closing it when clean. Fix those on `develop` directly.
