import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fl_clash/common/windows_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final folderCalls = <(List<int>, int, int)>[];
  final queryCalls = <String>[];
  final allocated = <int>{};
  var moduleLength = 0;
  var size = 1024;
  var failFolder = false;
  var failInfo = false;
  var corruptString = false;

  WindowsMetadataReader fake() => WindowsMetadataReader(
    moduleName: (handle, buffer, capacity) {
      expect(handle, 0);
      expect(capacity, 260);
      const name = r'D:\Bundle\FlClash.exe';
      buffer.cast<Uint16>().asTypedList(name.length).setAll(0, name.codeUnits);
      return moduleLength == 0 ? name.length : moduleLength;
    },
    versionSize: (module, unused) {
      expect(module.toDartString(), r'D:\Bundle\FlClash.exe');
      return size;
    },
    versionInfo: (module, handle, length, info) {
      expect(handle, 0);
      expect(length, size);
      return failInfo ? 0 : 1;
    },
    versionQuery: (info, query, value, length) {
      final key = query.toDartString();
      queryCalls.add(key);
      final data = switch (key) {
        r'\StringFileInfo\040904e4\CompanyName' => 'com.follow',
        r'\StringFileInfo\040904e4\ProductName' => 'clash',
        _ => null,
      };
      if (data == null) return 0;
      final text = (info + 128).cast<Uint16>();
      text.asTypedList(data.length + 1).setAll(0, [...data.codeUnits, 0]);
      value.value = text.cast<Utf16>();
      length.value = corruptString ? size + 1 : data.length + 1;
      return 1;
    },
    knownFolder: (guid, flags, token, result) {
      final words = guid.asTypedList(4).toList();
      folderCalls.add((words, flags, token));
      final folder = words.first == 0x3eb685db ? r'R:\Roaming' : r'L:\Local';
      result.value = folder.toNativeUtf16(allocator: calloc);
      allocated.add(result.value.address);
      return failFolder ? -1 : 0;
    },
    freeKnownFolder: (value) {
      expect(allocated.remove(value.address), isTrue);
      calloc.free(value);
    },
  );

  setUp(() {
    folderCalls.clear();
    queryCalls.clear();
    moduleLength = 0;
    size = 1024;
    failFolder = false;
    failInfo = false;
    corruptString = false;
  });

  tearDown(() => expect(allocated, isEmpty));

  test('native symbols bind without querying any actual paths', () {
    expect(WindowsMetadataReader.native, returnsNormally);
  }, skip: !Platform.isWindows);

  test(
    'native adapter uses strict no-create flags and frees both results',
    () async {
      expect(await fake().readRoots(), (
        support: r'R:\Roaming\com.follow\clash',
        cache: r'L:\Local\com.follow\clash',
      ));
      expect(folderCalls.map((call) => call.$1).toList(), [
        [0x3eb685db, 0x4cf665f9, 0xefe33aa0, 0x3d9f7265],
        [0xf1b32785, 0x4fcf6fba, 0x8e7b559d, 0x9170157f],
      ]);
      expect(folderCalls.map((call) => (call.$2, call.$3)).toList(), [
        (0, 0),
        (0, 0),
      ]);
      expect(queryCalls, [
        r'\StringFileInfo\040904e4\CompanyName',
        r'\StringFileInfo\040904e4\ProductName',
      ]);
    },
  );

  test('failure HRESULT still releases allocated pointer', () async {
    failFolder = true;
    await expectLater(fake().readRoots(), throwsFormatException);
    expect(folderCalls, hasLength(1));
  });

  test('truncated module path rejected before further native lookup', () async {
    moduleLength = 260;
    await expectLater(fake().readRoots(), throwsFormatException);
    expect(queryCalls, isEmpty);
    expect(folderCalls, isEmpty);
  });

  test('missing VERSIONINFO preserves module filename fallback', () async {
    size = 0;
    expect((await fake().readRoots()).support, r'R:\Roaming\FlClash');
    expect(queryCalls, isEmpty);
  });

  test('failed metadata read does not look up installed folder', () async {
    failInfo = true;
    await expectLater(fake().readRoots(), throwsFormatException);
    expect(folderCalls, isEmpty);
  });

  test('oversized metadata rejected before allocating payload', () async {
    size = 16 * 1024 * 1024 + 1;
    await expectLater(fake().readRoots(), throwsFormatException);
    expect(folderCalls, isEmpty);
  });

  test('out-of-bounds VERSIONINFO string fails closed', () async {
    corruptString = true;
    await expectLater(fake().readRoots(), throwsFormatException);
    expect(folderCalls, isEmpty);
  });
}
