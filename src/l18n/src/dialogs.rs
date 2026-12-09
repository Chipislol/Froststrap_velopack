//! The Setup / Update binaries show no GUI: every former dialog is a log line, and every former question takes the
//! answer a user would normally pick (or, with `--silent`, the silent-mode answer). The one exception is a Setup
//! error on Windows, shown in a plain `MessageBoxW` so a failed install is not invisible.
//! Update failures reach the app through the `.velopack_update_failed.json` marker and its `OnUpdateFailed` hook.

use std::fmt;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

static SILENT: AtomicBool = AtomicBool::new(false);

pub fn set_silent(silent: bool) {
    SILENT.store(silent, Ordering::Relaxed);
}

pub fn get_silent() -> bool {
    SILENT.load(Ordering::Relaxed)
}

/// Returned by [`ask_user_to_elevate`] when `--silent` forbids the OS elevation prompt.
#[derive(Debug)]
pub struct ElevationRefused;

impl fmt::Display for ElevationRefused {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Not allowed to ask for elevated permissions because --silent flag is set.")
    }
}

impl std::error::Error for ElevationRefused {}

/// Elevation is still allowed without asking: the OS prompt (pkexec / osascript / UAC) is the confirmation.
/// With `--silent` it is refused, since that prompt would not be silent.
pub fn ask_user_to_elevate(app_title: &str, new_version: &str) -> Result<(), ElevationRefused> {
    if get_silent() {
        return Err(ElevationRefused);
    }
    info!("Elevation is required to update {app_title} to {new_version}, requesting it from the OS.");
    Ok(())
}

pub fn show_restart_required(app_name: &str, _app_version: &str) {
    warn!("A restart is required to finish installing prerequisites for {app_name}.");
}

/// Missing runtimes are installed without asking, except with `--silent`, where the update is cancelled (as before).
pub fn show_update_missing_dependencies_dialog(app_name: &str, dependency_string: &str, _from_ver: &str, _to_ver: &str) -> bool {
    if get_silent() {
        warn!("Cancelling pre-requisite installation because silent flag is true.");
        return false;
    }
    info!("{app_name} needs missing dependencies ({dependency_string}), installing them.");
    true
}

pub fn show_setup_missing_dependencies_dialog(app_name: &str, _app_version: &str, dependency_string: &str) -> bool {
    info!("{app_name} needs missing dependencies ({dependency_string}), installing them.");
    true
}

pub fn show_uninstall_complete_with_errors_dialog(app_title: &str, log_path: Option<&Path>) {
    warn!("Uninstall of {app_title} completed with errors, see the log for details ({log_path:?}).");
}

/// Setup always proceeds with the repair / update / downgrade of an existing install.
pub fn show_overwrite_repair_dialog(
    app_title: &str,
    app_version: &semver::Version,
    root_path: &Path,
    installed_version: Option<&semver::Version>,
) -> bool {
    info!(
        "{app_title} is already installed at {} ({installed_version:?}), overwriting it with {app_version}.",
        root_path.display()
    );
    true
}

pub fn show_install_hook_warning(app_title: &str) {
    warn!("The install hook of {app_title} failed or timed out.");
}

pub fn show_uninstall_complete(app_title: &str) {
    info!("{app_title} was uninstalled.");
}

pub fn show_start_corrupt_error(app_title: &str) {
    error!("{app_title} could not be started: the installation is corrupt or incomplete.");
}

/// Logs a Setup error and, on Windows (unless `--silent`), shows it in a plain message box.
/// `app_title` is `None` for errors that happen before the package manifest is read.
pub fn show_setup_error(app_title: Option<&str>, error_string: &str) {
    error!("Setup of {} failed: {error_string}", app_title.unwrap_or("the application"));
    #[cfg(target_os = "windows")]
    if !get_silent() {
        let title = match app_title {
            Some(app_title) => crate::locale_strings::title_setup(app_title),
            None => crate::locale_strings::error_title("Setup"),
        };
        let header = crate::locale_strings::setup_error_header();
        message_box_error(&title, &format!("{header}\n\n{error_string}"));
    }
}

#[cfg(target_os = "windows")]
fn message_box_error(title: &str, text: &str) {
    use windows::core::HSTRING;
    use windows::Win32::UI::WindowsAndMessaging::{MessageBoxW, MB_ICONERROR, MB_OK, MB_SETFOREGROUND};
    unsafe {
        MessageBoxW(None, &HSTRING::from(text), &HSTRING::from(title), MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
    }
}

// one test, since the silent flag is process-global and tests run in parallel
#[test]
fn test_questions_take_the_default_or_silent_answers() {
    set_silent(false);
    assert!(ask_user_to_elevate("TestApp", "1.0.0").is_ok());
    assert!(show_update_missing_dependencies_dialog("TestApp", "dotnet", "1.0.0", "2.0.0"));
    assert!(show_setup_missing_dependencies_dialog("TestApp", "1.0.0", "dotnet"));
    let v = semver::Version::new(1, 0, 0);
    assert!(show_overwrite_repair_dialog("TestApp", &v, Path::new("/tmp"), Some(&v)));

    set_silent(true);
    assert!(ask_user_to_elevate("TestApp", "1.0.0").is_err());
    assert!(!show_update_missing_dependencies_dialog("TestApp", "dotnet", "1.0.0", "2.0.0"));
    assert!(show_setup_missing_dependencies_dialog("TestApp", "1.0.0", "dotnet"));
    set_silent(false);
}
