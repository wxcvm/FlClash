import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fl_clash/common/windows_installed_roots.dart';

typedef ModuleNameCall = int Function(int, Pointer<Utf16>, int);
typedef VersionSizeCall = int Function(Pointer<Utf16>, Pointer<Uint32>);
typedef VersionInfoCall =
    int Function(Pointer<Utf16>, int, int, Pointer<Uint8>);
typedef VersionQueryCall =
    int Function(
      Pointer<Uint8>,
      Pointer<Utf16>,
      Pointer<Pointer<Utf16>>,
      Pointer<Uint32>,
    );
typedef KnownFolderCall =
    int Function(Pointer<Uint32>, int, int, Pointer<Pointer<Utf16>>);
typedef FreeKnownFolderCall = void Function(Pointer<Void>);

final class WindowsMetadataReader {
  final ModuleNameCall moduleName;
  final VersionSizeCall versionSize;
  final VersionInfoCall versionInfo;
  final VersionQueryCall versionQuery;
  final KnownFolderCall knownFolder;
  final FreeKnownFolderCall freeKnownFolder;

  const WindowsMetadataReader({
    required this.moduleName,
    required this.versionSize,
    required this.versionInfo,
    required this.versionQuery,
    required this.knownFolder,
    required this.freeKnownFolder,
  });

  factory WindowsMetadataReader.native() {
    if (!Platform.isWindows) {
      throw UnsupportedError('Windows metadata is unavailable');
    }
    final kernel = DynamicLibrary.open('kernel32.dll');
    final version = DynamicLibrary.open('version.dll');
    final shell = DynamicLibrary.open('shell32.dll');
    final ole = DynamicLibrary.open('ole32.dll');
    return WindowsMetadataReader(
      moduleName: kernel
          .lookupFunction<
            Uint32 Function(IntPtr, Pointer<Utf16>, Uint32),
            ModuleNameCall
          >('GetModuleFileNameW'),
      versionSize: version
          .lookupFunction<
            Uint32 Function(Pointer<Utf16>, Pointer<Uint32>),
            VersionSizeCall
          >('GetFileVersionInfoSizeW'),
      versionInfo: version
          .lookupFunction<
            Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Uint8>),
            VersionInfoCall
          >('GetFileVersionInfoW'),
      versionQuery: version
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Pointer<Utf16>,
              Pointer<Pointer<Utf16>>,
              Pointer<Uint32>,
            ),
            VersionQueryCall
          >('VerQueryValueW'),
      knownFolder: shell
          .lookupFunction<
            Int32 Function(
              Pointer<Uint32>,
              Uint32,
              IntPtr,
              Pointer<Pointer<Utf16>>,
            ),
            KnownFolderCall
          >('SHGetKnownFolderPath'),
      freeKnownFolder: ole
          .lookupFunction<Void Function(Pointer<Void>), FreeKnownFolderCall>(
            'CoTaskMemFree',
          ),
    );
  }

  Future<InstalledWindowsRoots> readRoots() async {
    final module = calloc<Uint16>(261).cast<Utf16>();
    final unused = calloc<Uint32>();
    Pointer<Uint8>? info;
    try {
      final length = moduleName(0, module, 260);
      if (length == 0 || length >= 260) {
        throw const FormatException('Unavailable Windows module path');
      }
      final path = module.toDartString(length: length);
      final size = versionSize(module, unused);
      if (size > 16 * 1024 * 1024) {
        throw const FormatException('Invalid Windows version metadata size');
      }
      if (size > 0) {
        info = calloc<Uint8>(size);
        if (versionInfo(module, 0, size, info) == 0) {
          throw const FormatException('Unavailable Windows version metadata');
        }
      }
      return await resolveInstalledWindowsRoots(
        modulePath: path,
        readKnownFolder: _readFolder,
        readVersionString: (key, translation) {
          if (info == null) return null;
          return _readVersionString(info, size, key, translation);
        },
      );
    } finally {
      if (info != null) calloc.free(info);
      calloc.free(unused);
      calloc.free(module);
    }
  }

  String? _readVersionString(
    Pointer<Uint8> info,
    int size,
    String key,
    String translation,
  ) {
    final query = '\\StringFileInfo\\$translation\\$key'.toNativeUtf16();
    final result = calloc<Pointer<Utf16>>();
    final length = calloc<Uint32>();
    try {
      if (versionQuery(info, query, result, length) == 0) return null;
      final value = result.value;
      final count = length.value;
      if (value == nullptr ||
          count == 0 ||
          count * 2 > size ||
          value.address < info.address ||
          value.address + count * 2 > info.address + size ||
          value.cast<Uint16>()[count - 1] != 0) {
        throw const FormatException('Invalid Windows version string');
      }
      return value.toDartString(length: count - 1);
    } finally {
      calloc.free(length);
      calloc.free(result);
      calloc.free(query);
    }
  }

  Future<String?> _readFolder(String id, int flags) async {
    final words = switch (id) {
      windowsRoamingAppDataId => [
        0x3eb685db,
        0x4cf665f9,
        0xefe33aa0,
        0x3d9f7265,
      ],
      windowsLocalAppDataId => [0xf1b32785, 0x4fcf6fba, 0x8e7b559d, 0x9170157f],
      _ => throw const FormatException('Unexpected known folder'),
    };
    if (flags != windowsKnownFolderDefaultFlags) {
      throw const FormatException('Unexpected known folder flags');
    }
    final guid = calloc<Uint32>(4);
    final result = calloc<Pointer<Utf16>>();
    try {
      guid.asTypedList(4).setAll(0, words);
      final hr = knownFolder(guid, flags, 0, result);
      if (hr < 0 || result.value == nullptr) {
        return null;
      }
      return result.value.toDartString();
    } finally {
      if (result.value != nullptr) freeKnownFolder(result.value.cast<Void>());
      calloc.free(result);
      calloc.free(guid);
    }
  }
}
