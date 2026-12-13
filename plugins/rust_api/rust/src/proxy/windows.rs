use std::collections::HashMap;
use std::ffi::c_void;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use std::sync::{Mutex, MutexGuard, Once};
use std::time::Duration;

use windows_sys::core::PWSTR;
use windows_sys::Win32::Foundation::{
    GlobalFree, ERROR_INSUFFICIENT_BUFFER, ERROR_SUCCESS, HWND, LPARAM, LRESULT, NO_ERROR, WPARAM,
};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    GetExtendedTcpTable, MIB_TCP6ROW_OWNER_PID, MIB_TCPROW_OWNER_PID, TCP_TABLE_OWNER_PID_LISTENER,
};
use windows_sys::Win32::NetworkManagement::Rras::{
    RasEnumEntriesW, ERROR_BUFFER_TOO_SMALL, RASENTRYNAMEW,
};
use windows_sys::Win32::Networking::WinInet::{
    InternetQueryOptionW, InternetSetOptionW, INTERNET_OPTION_PER_CONNECTION_OPTION,
    INTERNET_OPTION_REFRESH, INTERNET_OPTION_SETTINGS_CHANGED, INTERNET_PER_CONN_AUTOCONFIG_URL,
    INTERNET_PER_CONN_FLAGS, INTERNET_PER_CONN_OPTIONW, INTERNET_PER_CONN_OPTIONW_0,
    INTERNET_PER_CONN_OPTION_LISTW, INTERNET_PER_CONN_PROXY_BYPASS, INTERNET_PER_CONN_PROXY_SERVER,
    PROXY_TYPE_AUTO_PROXY_URL, PROXY_TYPE_DIRECT, PROXY_TYPE_PROXY,
};
use windows_sys::Win32::Networking::WinSock::{AF_INET, AF_INET6};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, RegisterClassW,
    TranslateMessage, MSG, WM_ENDSESSION, WNDCLASSW,
};

use super::wininet::{bypass_list, local_pac_port, local_proxy_port};
use super::{Target, PROXY_HOST};

type Connections = HashMap<Vec<u16>, Ownership>;

static SETTINGS: Mutex<Option<Connections>> = Mutex::new(None);

pub fn start(target: &Target) -> bool {
    watch_session_end();
    let mut settings = lock_settings();
    let owned = settings.get_or_insert_with(HashMap::new);
    let applied = for_each_connection(|connection| {
        let Some(current) = read_snapshot(connection) else {
            return false;
        };
        let key = unsafe { copy_wide(connection) };
        let requested = requested_snapshot(&current, target);
        let owner = owned.entry(key).or_insert_with(|| Ownership {
            original: current.clone(),
            applied: current.clone(),
        });
        let wrote = write_snapshot(connection, &requested);
        let confirmed = owner.record_write(&current, requested, wrote, read_snapshot(connection));
        wrote && confirmed
    });
    let notified = notify_settings_changed();
    applied && notified
}

pub fn stop() -> bool {
    let mut settings = lock_settings();
    stop_locked(&mut settings)
}

fn stop_locked(settings: &mut Option<Connections>) -> bool {
    let Some(owned) = settings.as_mut() else {
        return true;
    };
    let mut success = true;
    owned.retain(|key, owner| {
        let mut name = key.clone();
        let connection = if name.is_empty() {
            null_mut()
        } else {
            name.push(0);
            name.as_mut_ptr()
        };
        if owner.original == owner.applied {
            return false;
        }
        let restored = match read_snapshot(connection) {
            Some(current) if !owner.still_owns(&current) => true,
            Some(_) => write_snapshot(connection, &owner.original),
            None => false,
        };
        success &= restored;
        !restored
    });
    let notified = notify_settings_changed();
    if success && notified {
        *settings = None;
    }
    success && notified
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Snapshot {
    flags: u32,
    server: Vec<u16>,
    bypass: Vec<u16>,
    pac_url: Vec<u16>,
}

#[derive(Debug)]
struct Ownership {
    original: Snapshot,
    applied: Snapshot,
}

impl Ownership {
    fn still_owns(&self, current: &Snapshot) -> bool {
        current == &self.applied
    }

    fn record_write(
        &mut self,
        before: &Snapshot,
        requested: Snapshot,
        wrote: bool,
        actual: Option<Snapshot>,
    ) -> bool {
        let proxy_modes = PROXY_TYPE_PROXY | PROXY_TYPE_AUTO_PROXY_URL;
        let mode = requested.flags & proxy_modes;
        let confirmed = actual.as_ref().is_some_and(|snapshot| {
            snapshot.flags & proxy_modes == mode
                && (mode != PROXY_TYPE_PROXY || snapshot.server == requested.server)
                && (mode != PROXY_TYPE_AUTO_PROXY_URL || snapshot.pac_url == requested.pac_url)
        });
        if confirmed || (wrote && actual.is_none()) {
            if !self.still_owns(before) {
                self.original = before.clone();
            }
            // With no read-back, stop only restores if this exact snapshot is observed.
            self.applied = actual.unwrap_or(requested);
        }
        confirmed
    }
}

fn requested_snapshot(current: &Snapshot, target: &Target) -> Snapshot {
    let mut next = current.clone();
    match target {
        Target::Manual {
            port,
            bypass_domain,
        } => {
            next.flags = PROXY_TYPE_DIRECT | PROXY_TYPE_PROXY;
            next.server = format!("{PROXY_HOST}:{port}").encode_utf16().collect();
            next.bypass = bypass_list(bypass_domain).encode_utf16().collect();
        }
        Target::Pac { url } => {
            next.flags = PROXY_TYPE_DIRECT | PROXY_TYPE_AUTO_PROXY_URL;
            next.pac_url = url.encode_utf16().collect();
        }
    }
    next
}

/// Clears a `127.0.0.1:<port>` proxy or PAC URL that nothing listens behind. The
/// installer and uninstaller call it after killing the app, whose exit path is
/// what normally turns the system proxy off.
fn clear_stale() -> bool {
    let _settings = lock_settings();
    let mut released = HashMap::new();
    let cleared =
        for_each_connection(|connection| clear_stale_for_connection(connection, &mut released));
    let notified = notify_settings_changed();
    cleared && notified
}

#[no_mangle]
pub extern "C" fn flclash_clear_stale_proxy() -> bool {
    clear_stale()
}

fn lock_settings() -> MutexGuard<'static, Option<Connections>> {
    SETTINGS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain(std::iter::once(0)).collect()
}

fn flags_option(flags: u32) -> INTERNET_PER_CONN_OPTIONW {
    INTERNET_PER_CONN_OPTIONW {
        dwOption: INTERNET_PER_CONN_FLAGS,
        Value: INTERNET_PER_CONN_OPTIONW_0 { dwValue: flags },
    }
}

fn string_option(kind: u32, value: PWSTR) -> INTERNET_PER_CONN_OPTIONW {
    INTERNET_PER_CONN_OPTIONW {
        dwOption: kind,
        Value: INTERNET_PER_CONN_OPTIONW_0 { pszValue: value },
    }
}

fn option_list(
    connection: PWSTR,
    options: &mut [INTERNET_PER_CONN_OPTIONW],
) -> INTERNET_PER_CONN_OPTION_LISTW {
    INTERNET_PER_CONN_OPTION_LISTW {
        dwSize: size_of::<INTERNET_PER_CONN_OPTION_LISTW>() as u32,
        pszConnection: connection,
        dwOptionCount: options.len() as u32,
        dwOptionError: 0,
        pOptions: options.as_mut_ptr(),
    }
}

fn set_options(connection: PWSTR, options: &mut [INTERNET_PER_CONN_OPTIONW]) -> bool {
    let list = option_list(connection, options);
    unsafe {
        InternetSetOptionW(
            null(),
            INTERNET_OPTION_PER_CONNECTION_OPTION,
            (&list as *const INTERNET_PER_CONN_OPTION_LISTW).cast(),
            size_of::<INTERNET_PER_CONN_OPTION_LISTW>() as u32,
        ) != 0
    }
}

fn write_snapshot(connection: PWSTR, snapshot: &Snapshot) -> bool {
    let mut server = snapshot.server.clone();
    let mut bypass = snapshot.bypass.clone();
    let mut pac = snapshot.pac_url.clone();
    server.push(0);
    bypass.push(0);
    pac.push(0);
    set_options(
        connection,
        &mut [
            flags_option(snapshot.flags),
            string_option(INTERNET_PER_CONN_PROXY_SERVER, server.as_mut_ptr()),
            string_option(INTERNET_PER_CONN_PROXY_BYPASS, bypass.as_mut_ptr()),
            string_option(INTERNET_PER_CONN_AUTOCONFIG_URL, pac.as_mut_ptr()),
        ],
    )
}

fn read_snapshot(connection: PWSTR) -> Option<Snapshot> {
    let mut options = [
        flags_option(0),
        string_option(INTERNET_PER_CONN_PROXY_SERVER, null_mut()),
        string_option(INTERNET_PER_CONN_PROXY_BYPASS, null_mut()),
        string_option(INTERNET_PER_CONN_AUTOCONFIG_URL, null_mut()),
    ];
    let mut list = option_list(connection, &mut options);
    let mut size = list.dwSize;
    unsafe {
        let queried = InternetQueryOptionW(
            null(),
            INTERNET_OPTION_PER_CONNECTION_OPTION,
            (&mut list as *mut INTERNET_PER_CONN_OPTION_LISTW).cast(),
            &mut size,
        ) != 0;
        let snapshot = Snapshot {
            flags: options[0].Value.dwValue,
            server: take_global_wide(options[1].Value.pszValue),
            bypass: take_global_wide(options[2].Value.pszValue),
            pac_url: take_global_wide(options[3].Value.pszValue),
        };
        queried.then_some(snapshot)
    }
}

fn notify_settings_changed() -> bool {
    let changed =
        unsafe { InternetSetOptionW(null(), INTERNET_OPTION_SETTINGS_CHANGED, null(), 0) != 0 };
    let refreshed = unsafe { InternetSetOptionW(null(), INTERNET_OPTION_REFRESH, null(), 0) != 0 };
    changed && refreshed
}

/// The LAN settings, then every dial-up and VPN entry, each of which keeps
/// its own proxy configuration.
fn for_each_connection(mut visit: impl FnMut(PWSTR) -> bool) -> bool {
    let mut success = visit(null_mut());
    let mut size = 0u32;
    let mut count = 0u32;
    let ret = unsafe { RasEnumEntriesW(null(), null(), null_mut(), &mut size, &mut count) };
    if ret == ERROR_BUFFER_TOO_SMALL && count > 0 {
        let entry_size = size_of::<RASENTRYNAMEW>();
        let len = (count as usize).max((size as usize).div_ceil(entry_size));
        let mut entries = vec![
            RASENTRYNAMEW {
                dwSize: entry_size as u32,
                ..Default::default()
            };
            len
        ];
        size = (len * entry_size) as u32;
        let ret =
            unsafe { RasEnumEntriesW(null(), null(), entries.as_mut_ptr(), &mut size, &mut count) };
        if ret == ERROR_SUCCESS {
            for entry in entries.iter_mut().take(count as usize) {
                success = visit(entry.szEntryName.as_mut_ptr()) && success;
            }
        } else {
            success = false;
        }
    } else if ret != ERROR_SUCCESS {
        success = false;
    }
    success
}

fn clear_stale_for_connection(connection: PWSTR, released: &mut HashMap<u16, bool>) -> bool {
    let Some(snapshot) = read_snapshot(connection) else {
        return false;
    };
    let flags = snapshot.flags;
    let server = String::from_utf16_lossy(&snapshot.server);
    let pac_url = String::from_utf16_lossy(&snapshot.pac_url);
    let mut is_released = |port: u16| {
        *released
            .entry(port)
            .or_insert_with(|| is_port_released(port))
    };
    let mut cleared = flags;
    if flags & PROXY_TYPE_PROXY != 0 && local_proxy_port(&server).is_some_and(&mut is_released) {
        cleared &= !PROXY_TYPE_PROXY;
    }
    if flags & PROXY_TYPE_AUTO_PROXY_URL != 0
        && local_pac_port(&pac_url).is_some_and(&mut is_released)
    {
        cleared &= !PROXY_TYPE_AUTO_PROXY_URL;
    }
    if cleared == flags {
        return true;
    }
    set_options(connection, &mut [flags_option(cleared | PROXY_TYPE_DIRECT)])
}

unsafe fn copy_wide(value: PWSTR) -> Vec<u16> {
    if value.is_null() {
        return Vec::new();
    }
    let mut len = 0;
    while *value.add(len) != 0 {
        len += 1;
    }
    std::slice::from_raw_parts(value, len).to_vec()
}

unsafe fn take_global_wide(value: PWSTR) -> Vec<u16> {
    let result = copy_wide(value);
    if !value.is_null() {
        GlobalFree(value.cast());
    }
    result
}

/// `taskkill /f` returns once TerminateProcess has been issued, which is
/// before the killed Core has released its listening socket.
fn is_port_released(port: u16) -> bool {
    for _ in 0..20 {
        if !is_port_listening(port) {
            return true;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    false
}

/// A lookup that fails counts as listening, so a live proxy is never cleared.
fn is_port_listening(port: u16) -> bool {
    [AF_INET, AF_INET6]
        .into_iter()
        .any(|family| has_listener(u32::from(family), port).unwrap_or(true))
}

fn has_listener(family: u32, port: u16) -> Option<bool> {
    // u32 words keep the table's rows aligned.
    let mut buffer: Vec<u32> = Vec::new();
    let mut size = 0u32;
    let mut result = ERROR_INSUFFICIENT_BUFFER;
    for _ in 0..3 {
        if result != ERROR_INSUFFICIENT_BUFFER {
            break;
        }
        buffer.resize((size as usize).div_ceil(size_of::<u32>()), 0);
        let table = if buffer.is_empty() {
            null_mut()
        } else {
            buffer.as_mut_ptr().cast::<c_void>()
        };
        result = unsafe {
            GetExtendedTcpTable(table, &mut size, 0, family, TCP_TABLE_OWNER_PID_LISTENER, 0)
        };
    }
    if result != NO_ERROR || buffer.is_empty() {
        return None;
    }
    let found = unsafe {
        if family == u32::from(AF_INET) {
            rows::<MIB_TCPROW_OWNER_PID>(&buffer).any(|row| local_port(row.dwLocalPort) == port)
        } else {
            rows::<MIB_TCP6ROW_OWNER_PID>(&buffer).any(|row| local_port(row.dwLocalPort) == port)
        }
    };
    Some(found)
}

unsafe fn rows<Row>(table: &[u32]) -> std::slice::Iter<'_, Row> {
    let count = table[0] as usize;
    std::slice::from_raw_parts(table.as_ptr().add(1).cast::<Row>(), count).iter()
}

fn local_port(value: u32) -> u16 {
    u16::from_be(value as u16)
}

/// Shutting Windows down kills the process without running the Dart exit
/// path, so the setting would survive into a boot with nothing listening
/// behind it. Every top-level window hears `WM_ENDSESSION`, hidden ones too,
/// so this one needs nothing from the Flutter window.
fn watch_session_end() {
    static WATCH: Once = Once::new();
    WATCH.call_once(|| {
        let _ = std::thread::Builder::new()
            .name("system-proxy-session".into())
            .spawn(run_session_window);
    });
}

fn run_session_window() {
    unsafe {
        let instance = GetModuleHandleW(null());
        let class = wide("FlClashSystemProxySession");
        let window_class = WNDCLASSW {
            lpfnWndProc: Some(session_window_proc),
            hInstance: instance,
            lpszClassName: class.as_ptr(),
            ..zeroed()
        };
        if RegisterClassW(&window_class) == 0 {
            return;
        }
        let window = CreateWindowExW(
            0,
            class.as_ptr(),
            null(),
            0,
            0,
            0,
            0,
            0,
            null_mut(),
            null_mut(),
            instance,
            null(),
        );
        if window.is_null() {
            return;
        }
        let mut message: MSG = zeroed();
        while GetMessageW(&mut message, null_mut(), 0, 0) > 0 {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

unsafe extern "system" fn session_window_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    if message == WM_ENDSESSION && wparam != 0 {
        let mut settings = lock_settings();
        stop_locked(&mut settings);
        return 0;
    }
    DefWindowProcW(window, message, wparam, lparam)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn baseline() -> Snapshot {
        Snapshot {
            flags: PROXY_TYPE_DIRECT | PROXY_TYPE_AUTO_PROXY_URL,
            server: "corp.example:3128".encode_utf16().collect(),
            bypass: "<local>".encode_utf16().collect(),
            pac_url: "https://corp.example/pac".encode_utf16().collect(),
        }
    }

    fn manual(current: &Snapshot, port: u16) -> Snapshot {
        requested_snapshot(
            current,
            &Target::Manual {
                port,
                bypass_domain: &[],
            },
        )
    }

    #[test]
    fn repeated_start_keeps_prior_pac_and_restores_over_our_normalized_values() {
        let original = baseline();
        let first = manual(&original, 7890);
        let mut owner = Ownership {
            original: original.clone(),
            applied: first.clone(),
        };
        let requested = manual(&first, 8090);
        let mut actual = requested.clone();
        actual.bypass = "localhost".encode_utf16().collect();
        assert!(owner.record_write(&first, requested, true, Some(actual.clone())));
        assert_eq!(owner.original, original);
        assert_eq!(owner.applied, actual);
    }

    #[test]
    fn new_baseline_is_recorded_after_another_proxy_manager_changes_bypass() {
        let original = baseline();
        let mut owner = Ownership {
            applied: manual(&original, 7890),
            original,
        };
        let mut external = owner.applied.clone();
        external.bypass = "example.test".encode_utf16().collect();
        assert!(!owner.still_owns(&external));
        assert!(owner.still_owns(&owner.applied));
        let requested = manual(&external, 8090);
        assert!(owner.record_write(&external, requested.clone(), true, Some(requested)));
        assert_eq!(owner.original, external);
    }

    #[test]
    fn failed_port_switch_keeps_ownership_of_the_running_proxy() {
        let original = baseline();
        let active = manual(&original, 7890);
        let mut owner = Ownership {
            original: original.clone(),
            applied: active.clone(),
        };
        assert!(!owner.record_write(&active, manual(&active, 8090), false, Some(active.clone())));
        assert_eq!(owner.applied, active);
        assert_eq!(owner.original, original);
    }

    #[test]
    fn missing_readback_retains_rollback_for_last_successful_write() {
        let original = baseline();
        let first = manual(&original, 7890);
        let next = manual(&first, 8090);
        let mut owner = Ownership {
            original: original.clone(),
            applied: first.clone(),
        };
        assert!(!owner.record_write(&first, next.clone(), false, None));
        assert_eq!(owner.applied, first);
        assert!(!owner.record_write(&first, next.clone(), true, None));
        assert_eq!(owner.applied, next);
        assert_eq!(owner.original, original);
    }

    #[test]
    fn manual_and_pac_only_claim_the_requested_endpoint_and_mode() {
        let original = baseline();
        let mut owner = Ownership {
            applied: manual(&original, 7890),
            original: original.clone(),
        };
        let first = owner.applied.clone();
        assert!(!owner.record_write(
            &original,
            first.clone(),
            true,
            Some(manual(&original, 7891))
        ));
        assert!(!owner.record_write(&original, first.clone(), false, Some(original.clone())));
        let pac = Target::Pac {
            url: "http://127.0.0.1:8080/flclash.pac".into(),
        };
        let next = requested_snapshot(&owner.applied, &pac);
        let mut external = next.clone();
        external.pac_url = "https://example.test/other.pac".encode_utf16().collect();
        assert!(!owner.record_write(&first, next.clone(), true, Some(external.clone())));
        assert!(!owner.still_owns(&external));
        assert_eq!(owner.applied, first);
        assert!(owner.record_write(&first, next.clone(), true, Some(next)));
        assert_eq!(owner.original, original);
    }
}
