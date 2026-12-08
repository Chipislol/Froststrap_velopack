//! When applying an update fails, the update binary records why in a marker file in the packages dir before it
//! restarts the app. `VelopackApp::run` (and the C# `VelopackApp.Run`) consume the marker and call the
//! `on_update_failed` / `OnUpdateFailed` hook, so the app can tell the user: the update binary shows no dialogs.

use serde::{Deserialize, Serialize};
use std::path::Path;

/// File name of the update failure marker, inside the packages dir.
pub const UPDATE_FAILED_FILE_NAME: &str = ".velopack_update_failed.json";

/// Why applying an update failed.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdateFailure {
    /// The version that was being applied, if known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub version: Option<String>,
    /// The error message, as logged by the update binary.
    pub message: String,
}

/// Writes (replacing any previous one) the update failure marker into `packages_dir`.
pub fn write_update_failure(packages_dir: &Path, failure: &UpdateFailure) -> std::io::Result<()> {
    std::fs::create_dir_all(packages_dir)?;
    let json = serde_json::to_string_pretty(failure).map_err(std::io::Error::other)?;
    std::fs::write(packages_dir.join(UPDATE_FAILED_FILE_NAME), json)
}

/// Reads and deletes the update failure marker in `packages_dir`, so each failure is reported once.
/// A marker that can't be parsed is still deleted, and reported with its raw content as the message.
pub fn take_update_failure(packages_dir: &Path) -> Option<UpdateFailure> {
    let path = packages_dir.join(UPDATE_FAILED_FILE_NAME);
    let content = std::fs::read_to_string(&path).ok()?;
    if let Err(e) = std::fs::remove_file(&path) {
        warn!("Failed to delete update failure marker {:?}: {}", path, e);
    }
    Some(serde_json::from_str(&content).unwrap_or(UpdateFailure { version: None, message: content }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn write_then_take_round_trips_once() {
        let dir = tempfile::tempdir().unwrap();
        let failure = UpdateFailure { version: Some("1.2.3".into()), message: "Error applying package: boom".into() };
        write_update_failure(dir.path(), &failure).unwrap();
        assert_eq!(take_update_failure(dir.path()), Some(failure));
        assert_eq!(take_update_failure(dir.path()), None, "the marker must be consumed");
    }

    #[test]
    fn version_is_optional_and_garbage_is_still_reported() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join(UPDATE_FAILED_FILE_NAME), r#"{"message":"no version"}"#).unwrap();
        assert_eq!(take_update_failure(dir.path()), Some(UpdateFailure { version: None, message: "no version".into() }));

        std::fs::write(dir.path().join(UPDATE_FAILED_FILE_NAME), "not json").unwrap();
        assert_eq!(take_update_failure(dir.path()), Some(UpdateFailure { version: None, message: "not json".into() }));
    }

    #[test]
    fn missing_marker_is_none() {
        let dir = tempfile::tempdir().unwrap();
        assert_eq!(take_update_failure(dir.path()), None);
    }
}
