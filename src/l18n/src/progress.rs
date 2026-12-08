//! Progress used to be shown in dialogs; it is now only logged (start, every 25%, and the end).

use std::sync::atomic::{AtomicI16, Ordering};

pub trait ProgressReporter: Send {
    fn set_progress(&self, value: i16);
    fn set_indeterminate(&self);
    fn set_text(&self, text: &str);
    fn close(&self);
}

struct LogProgressReporter {
    operation: String,
    last_logged: AtomicI16,
}

impl LogProgressReporter {
    fn start(operation: String) -> Box<dyn ProgressReporter> {
        info!("{operation}...");
        Box::new(Self { operation, last_logged: AtomicI16::new(0) })
    }
}

impl ProgressReporter for LogProgressReporter {
    fn set_progress(&self, value: i16) {
        let step = value.clamp(0, 100) / 25 * 25;
        if step > self.last_logged.fetch_max(step, Ordering::Relaxed) {
            info!("{}: {step}%", self.operation);
        }
    }

    fn set_indeterminate(&self) {}

    fn set_text(&self, text: &str) {
        info!("{}: {text}", self.operation);
    }

    fn close(&self) {
        info!("{}: done.", self.operation);
    }
}

pub fn show_apply_progress(app_name: &str, version: &str) -> Box<dyn ProgressReporter> {
    LogProgressReporter::start(format!("Applying {app_name} {version}"))
}

pub fn show_splash_progress(app_name: &str, app_version: &str) -> Box<dyn ProgressReporter> {
    LogProgressReporter::start(format!("Installing {app_name} {app_version}"))
}

pub fn show_uninstall_progress(app_name: &str) -> Box<dyn ProgressReporter> {
    LogProgressReporter::start(format!("Uninstalling {app_name}"))
}

pub fn show_deps_download_progress(dep_name: &str, _is_update: bool) -> Box<dyn ProgressReporter> {
    LogProgressReporter::start(format!("Downloading {dep_name}"))
}
