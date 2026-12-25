import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fl_clash/common/portable_data_root.dart';

String portableStartupFailureMessage(PortableRootStatus? status) =>
    'Portable mode startup failed (${status?.name ?? 'invalid'}).\n'
    '便携模式启动失败。\n\n'
    'Extract the ZIP into a separate folder from installed FlClash. '
    'Check FlClash.portable, portable-data access and any running instance, '
    'then restart. Installed application data will not be cleared.';

Never exitPortableStartup(PortableRootStatus? status) {
  final message = portableStartupFailureMessage(status);
  try {
    final nativeMessage = message.toNativeUtf16();
    final title = 'FlClash Portable'.toNativeUtf16();
    try {
      final show = DynamicLibrary.open('user32.dll')
          .lookupFunction<
            Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32),
            int Function(int, Pointer<Utf16>, Pointer<Utf16>, int)
          >('MessageBoxW');
      show(0, nativeMessage, title, 0x10);
    } finally {
      calloc.free(nativeMessage);
      calloc.free(title);
    }
  } catch (_) {
    stderr.writeln(message);
  }
  exit(1);
}
