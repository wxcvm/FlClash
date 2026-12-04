import 'dart:collection';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

bool isWindowsProcessElevated() {
  if (!Platform.isWindows) return false;
  return using((arena) {
    final handle = arena<Pointer>();
    final opened = OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, handle);
    if (!opened.value) {
      throw ProcessException('OpenProcessToken', const [], '', opened.error);
    }
    final token = HANDLE(handle.value);
    try {
      final elevation = arena<TOKEN_ELEVATION>();
      final read = GetTokenInformation(
        token,
        TokenElevation,
        elevation,
        sizeOf<TOKEN_ELEVATION>(),
        arena<Uint32>(),
      );
      if (!read.value) {
        throw ProcessException('GetTokenInformation', const [], '', read.error);
      }
      return elevation.ref.TokenIsElevated != 0;
    } finally {
      CloseHandle(token);
    }
  });
}

Future<bool> windowsExecutableExists(String executable) async {
  if (!Platform.isWindows) return false;
  return using((arena) {
    final attributes = GetFileAttributes(
      PCWSTR(executable.toNativeUtf16(allocator: arena)),
    ).value;
    return attributes != 0xffffffff && attributes & 0x10 == 0;
  });
}

Future<void> startWindowsConsole(
  String executable,
  List<String> arguments,
  Map<String, String> overrides,
  String? workingDirectory,
) async {
  if (!Platform.isWindows) {
    throw ProcessException(executable, arguments, 'Requires Windows');
  }
  using((arena) {
    // The keys in a Windows environment block are case-insensitive and sorted.
    final environment = SplayTreeMap<String, String>(
      (a, b) => a.toUpperCase().compareTo(b.toUpperCase()),
    )..addAll(Platform.environment);
    for (final entry in overrides.entries) {
      environment.remove(entry.key);
      environment[entry.key] = entry.value;
    }
    final block = environment.entries
        .map((entry) => '${entry.key}=${entry.value}\u0000')
        .join();
    final image = executable.toNativeUtf16(allocator: arena);
    final command = '"$executable" ${arguments.join(' ')}'.toNativeUtf16(
      allocator: arena,
    );
    final startup = arena<STARTUPINFO>()..ref.cb = sizeOf<STARTUPINFO>();
    final process = arena<PROCESS_INFORMATION>();
    final started = CreateProcess(
      PCWSTR(image),
      PWSTR(command),
      null,
      null,
      false,
      CREATE_NEW_CONSOLE | CREATE_UNICODE_ENVIRONMENT,
      '$block\u0000'.toNativeUtf16(allocator: arena),
      workingDirectory == null
          ? null
          : PCWSTR(workingDirectory.toNativeUtf16(allocator: arena)),
      startup,
      process,
    );
    if (!started.value) {
      throw ProcessException(executable, arguments, '', started.error);
    }
    CloseHandle(process.ref.hThread);
    CloseHandle(process.ref.hProcess);
  });
}
