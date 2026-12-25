# Windows portable mode

The separate **portable ZIP** includes the `FlClash.portable` marker. The installer does not include it. Existing unmarked installs continue using their current Windows application data directories.

1. Close any running FlClash instance before opening an extracted portable bundle.
2. Extract the verified architecture-matching portable ZIP into a writable folder. Keep its executable, Flutter `data` bundle, marker and accompanying files together.
3. Start FlClash. Its application data is created in `portable-data` beside the executable, including settings, profiles, databases, app cache, temporary and download locations.
4. To move the portable copy, exit it fully first and move the entire extracted directory. Do not move only the executable or rename the existing Flutter `data` directory.

The marker is a regular text file whose entire content is `flclash-portable-v1` (an optional LF or CRLF is accepted). No settings, profiles or credentials are automatically copied from a previous installation. Use the app's existing backup/import features when you choose to transfer supported configuration.

The native single-instance behavior is unchanged. A validated data-directory lock is acquired before portable settings or databases are opened and held until process teardown. Explicit preflight failure releases its claim and exits without opening or clearing installed data. A read-only folder, invalid marker, link escaping the portable directory, or overlap with the installed data/cache root is rejected rather than silently falling back.

System autostart, URL protocol registration and in-app installer updates are not performed in portable mode. Version checks may still offer the release page for a manual update. To update, close the portable copy and manually replace the program files with the verified newer portable ZIP, retaining its `portable-data` folder. Never replace or erase that folder merely to update. OS-managed network settings and optional helper/service requirements remain platform features; a portable program directory does not make Windows system services or credentials portable.
