use crate::wide_strings::wide_to_os_string;
use crate::Error;
use std::path::PathBuf;
use windows::{
    core::GUID,
    Win32::UI::Shell::{FOLDERID_LocalAppData, SHGetKnownFolderPath},
};

#[cfg(windows)]
fn get_known_folder(rfid: *const GUID) -> Result<PathBuf, Error> {
    unsafe {
        let flag = windows::Win32::UI::Shell::KNOWN_FOLDER_FLAG(0);
        let result = SHGetKnownFolderPath(rfid, flag, None)?;
        if result.is_null() {
            return Err(Error::Other(
                "Failed to get known folder path (SHGetKnownFolderPath returned null)".into(),
            ));
        }

        let str = wide_to_os_string(result);
        let path = PathBuf::from(str);
        Ok(path)
    }
}

#[cfg(windows)]
pub fn get_local_app_data() -> Result<PathBuf, Error> {
    get_known_folder(&FOLDERID_LocalAppData)
}
