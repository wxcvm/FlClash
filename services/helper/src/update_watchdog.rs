pub fn valid_transaction_id(value: &str) -> bool {
    value.len() == 32
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

#[cfg(all(feature = "windows-service", target_os = "windows"))]
pub fn run(id: &str) -> anyhow::Result<()> {
    use crate::service::peer::process_sid;
    use anyhow::{bail, Context};
    use std::fs::{self, OpenOptions};
    use std::io::Write;
    use std::os::windows::process::CommandExt;
    use std::path::PathBuf;
    use std::process::{Command, Stdio};

    if !valid_transaction_id(id) {
        bail!("invalid update transaction ID");
    }
    let root = PathBuf::from(std::env::var_os("LOCALAPPDATA").context("LOCALAPPDATA missing")?)
        .join("com.follow")
        .join("clash")
        .join("update-recovery")
        .join(id);
    let manifest: serde_json::Value =
        serde_json::from_slice(&fs::read(root.join("transaction.json"))?)?;
    let parent_pid = manifest["parentPid"]
        .as_u64()
        .filter(|pid| *pid > 0 && *pid <= u32::MAX as u64)
        .context("invalid parent PID")? as u32;
    if process_sid(parent_pid)? != process_sid(std::process::id())? {
        bail!("update owner mismatch");
    }
    let script = root.join("watchdog.ps1");
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&script)?;
    file.write_all(include_bytes!("update_watchdog.ps1"))?;
    file.sync_all()?;
    drop(file);
    let powershell = PathBuf::from(std::env::var_os("SystemRoot").context("SystemRoot missing")?)
        .join("System32/WindowsPowerShell/v1.0/powershell.exe");
    let status = Command::new(powershell)
        .args([
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
        ])
        .arg(script)
        .args(["-TransactionId", id])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(0x08000000)
        .status()
        .context("start offline update watchdog")?;
    if !status.success() {
        bail!("offline update transaction failed");
    }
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
}
