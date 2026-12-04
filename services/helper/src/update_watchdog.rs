pub fn valid_transaction_id(value: &str) -> bool {
    valid_hex(value, 32)
}

fn valid_hex(value: &str, width: usize) -> bool {
    value.len() == width
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

#[cfg(all(feature = "windows-service", target_os = "windows"))]
pub fn run(id: &str, installer_sha: &str, parent_pid: u32) -> anyhow::Result<()> {
    use crate::service::peer::process_sid;
    use anyhow::{bail, Context};
    use std::io::Write;
    use std::os::windows::process::CommandExt;
    use std::path::PathBuf;
    use std::process::{Command, Stdio};

    if !valid_transaction_id(id) || !valid_hex(installer_sha, 64) || parent_pid == 0 {
        bail!("invalid update transaction identity");
    }
    if process_sid(parent_pid)? != process_sid(std::process::id())? {
        bail!("update owner mismatch");
    }
    let mut windows_root = [0u16; 32768];
    let length = unsafe {
        windows_sys::Win32::System::SystemInformation::GetSystemDirectoryW(
            windows_root.as_mut_ptr(),
            windows_root.len() as u32,
        ) as usize
    };
    if length == 0 || length >= windows_root.len() {
        bail!("Windows system directory unavailable");
    }
    let system_dir = PathBuf::from(String::from_utf16(&windows_root[..length])?);
    let powershell = system_dir.join("WindowsPowerShell/v1.0/powershell.exe");
    let command = format!(
        "& ([ScriptBlock]::Create([Console]::In.ReadToEnd())) -TransactionId '{id}' -InstallerSha256 '{installer_sha}' -ParentPid {parent_pid}"
    );
    let mut child = Command::new(powershell)
        .args([
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-Command",
        ])
        .arg(command)
        .env("FLCLASH_UPDATE_HELPER_EXE", std::env::current_exe()?)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(0x08000000)
        .spawn()
        .context("start offline update watchdog")?;
    child
        .stdin
        .take()
        .context("open offline watchdog script input")?
        .write_all(include_bytes!("update_watchdog.ps1"))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn transaction_ids_are_opaque_local_names() {
        assert!(valid_transaction_id("0123456789abcdef0123456789abcdef"));
        for value in [
            "",
            "../escape",
            "C:\\transaction",
            "0123456789ABCDEF0123456789ABCDEF",
            "0123456789abcdef0123456789abcdef.ps1",
        ] {
            assert!(!valid_transaction_id(value));
        }
    }

    #[test]
    fn installer_digest_is_bound_to_64_lowercase_hex_digits() {
        assert!(valid_hex(&"7b".repeat(32), 64));
        assert!(!valid_hex("../installer.exe", 64));
        assert!(!valid_hex(&"7B".repeat(32), 64));
    }
}
