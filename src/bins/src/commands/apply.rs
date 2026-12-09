use crate::shared::{self, OperationWait};
use crate::{err, shared::error::Result};
use std::{ffi::OsString, path::PathBuf};
use velopack::{bundle, constants, locator, locator::VelopackLocator, update_failure, UpdateFailure};

#[cfg(target_os = "linux")]
use super::apply_linux_impl::apply_package_impl;
#[cfg(target_os = "macos")]
use super::apply_osx_impl::apply_package_impl;
#[cfg(target_os = "windows")]
use super::apply_windows_impl::apply_package_impl;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum HookRunMode {
    /// Do not run any hooks.
    None,
    /// Run all hooks (pre and post).
    All,
    /// Only run post-apply hooks (e.g. --veloapp-updated). Used during legacy migration
    /// where the obsolete hook is irrelevant but the app needs to know it was updated.
    PostOnly,
}

pub fn apply(
    locator: &VelopackLocator,
    restart: bool,
    wait: OperationWait,
    package: Option<&PathBuf>,
    exe_args: Option<Vec<OsString>>,
    hook_mode: HookRunMode,
) -> Result<VelopackLocator> {
    shared::operation_wait(wait);

    let packages_dir = locator.get_packages_dir();
    let package = package.cloned().or_else(|| locator::find_latest_full_package(&packages_dir).map(|x| x.0));

    match package {
        Some(package) => {
            info!(
                "Getting ready to apply package to {} ver {}: {:?}",
                locator.get_manifest_id(),
                locator.get_manifest_version_full_string(),
                package
            );
            match apply_package_impl(locator, &package, hook_mode) {
                Ok(applied_locator) => {
                    info!(
                        "Package version {} applied successfully.",
                        applied_locator.get_manifest_version_full_string()
                    );
                    // if successful, we want to restart the new version of the app, which could have different metadata
                    if restart {
                        shared::start_package(&applied_locator, exe_args, Some(constants::HOOK_ENV_RESTART))?;
                    }
                    Ok(applied_locator)
                }
                Err(e) => {
                    let error = err!("Error applying package: {}", e);
                    record_failure(locator, Some(&package), &error);
                    if restart {
                        shared::start_package(locator, exe_args, Some(constants::HOOK_ENV_RESTART))?;
                    }
                    Err(error)
                }
            }
        }
        None => {
            let error = err!("Failed to locate full package to apply. Please provide with the --package {{path}} argument");
            record_failure(locator, None, &error);
            if restart {
                shared::start_package(locator, exe_args, Some(constants::HOOK_ENV_RESTART))?;
            }
            Err(error)
        }
    }
}

/// Leaves the failure marker for the app's `OnUpdateFailed` hook. Written before the app is restarted, so the
/// restarted app finds it.
fn record_failure(locator: &VelopackLocator, package: Option<&PathBuf>, error: &crate::shared::error::Error) {
    let failure = UpdateFailure {
        version: package.and_then(bundle::parse_package_file_path).map(|p| p.version.to_string()),
        message: error.to_string(),
    };
    if let Err(e) = update_failure::write_update_failure(&locator.get_packages_dir(), &failure) {
        error!("Failed to write the update failure marker: {}", e);
    }
}
