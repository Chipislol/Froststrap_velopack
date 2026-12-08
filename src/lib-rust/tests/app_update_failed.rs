use std::{cell::RefCell, fs, path::PathBuf};
use velopack::{locator::VelopackLocatorConfig, update_failure, UpdateFailure, VelopackApp};

fn test_locator(temp_dir: &std::path::Path) -> VelopackLocatorConfig {
    let root_dir = temp_dir.join("root");
    let packages_dir = root_dir.join("packages");
    let current_binary_dir = root_dir.join("current");
    fs::create_dir_all(&packages_dir).unwrap();
    fs::create_dir_all(&current_binary_dir).unwrap();
    fs::write(root_dir.join("Update.exe"), []).unwrap(); // the locator requires it to exist
    VelopackLocatorConfig {
        UpdateExePath: root_dir.join("Update.exe"),
        RootAppDir: root_dir,
        PackagesDir: packages_dir,
        ManifestPath: PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../test/fixtures/Test.Squirrel-App.nuspec"),
        CurrentBinaryDir: current_binary_dir,
        IsPortable: true,
    }
}

fn run_app(locator: &VelopackLocatorConfig) -> Option<UpdateFailure> {
    let reported = RefCell::new(None);
    VelopackApp::build()
        .set_args(vec![])
        .set_auto_apply_on_startup(false)
        .set_locator(locator.clone())
        .on_update_failed(|failure| *reported.borrow_mut() = Some(failure))
        .run();
    reported.into_inner()
}

#[test]
fn update_failed_hook_reports_the_marker_once() {
    let temp_dir = tempfile::tempdir().unwrap();
    let locator = test_locator(temp_dir.path());
    let failure = UpdateFailure { version: Some("2.0.0".into()), message: "Error applying package: test".into() };
    update_failure::write_update_failure(&locator.PackagesDir, &failure).unwrap();

    assert_eq!(run_app(&locator), Some(failure));
    assert!(!locator.PackagesDir.join(update_failure::UPDATE_FAILED_FILE_NAME).exists());
    assert_eq!(run_app(&locator), None, "a consumed marker must not be reported again");
}
