import 'package:fl_clash/common/windows_installed_roots.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const module = r'E:\Moved\FlClash.exe';
  final calls = <(String, int)>[];
  final queries = <(String, String)>[];
  final values = <(String, String), String>{};

  Future<String?> knownFolder(String id, int flags) async {
    calls.add((id, flags));
    return switch (id) {
      windowsRoamingAppDataId => r'R:\Redirected\Roaming',
      windowsLocalAppDataId => r'L:\Redirected\Local',
      _ => null,
    };
  }

  String? versionString(String key, String translation) {
    queries.add((key, translation));
    return values[(key, translation)];
  }

  Future<InstalledWindowsRoots> resolve({String path = module}) =>
      resolveInstalledWindowsRoots(
        modulePath: path,
        readKnownFolder: knownFolder,
        readVersionString: versionString,
      );

  setUp(() {
    calls.clear();
    queries.clear();
    values.clear();
  });

  test('runner metadata matches both redirected installed roots', () async {
    values[('CompanyName', '040904e4')] = 'com.follow';
    values[('ProductName', '040904e4')] = 'clash';
    expect(await resolve(), (
      support: r'R:\Redirected\Roaming\com.follow\clash',
      cache: r'L:\Redirected\Local\com.follow\clash',
    ));
    expect(calls, [(windowsRoamingAppDataId, 0), (windowsLocalAppDataId, 0)]);
    expect(queries, [('CompanyName', '040904e4'), ('ProductName', '040904e4')]);
  });

  test('Unicode fallback only when CP1252 value absent', () async {
    values[('CompanyName', '040904b0')] = 'Vendor';
    values[('ProductName', '040904b0')] = '工具';
    expect((await resolve()).support, r'R:\Redirected\Roaming\Vendor\工具');
    expect(queries, [
      ('CompanyName', '040904e4'),
      ('CompanyName', '040904b0'),
      ('ProductName', '040904e4'),
      ('ProductName', '040904b0'),
    ]);
  });

  test('explicit empty CP1252 values do not try Unicode fallback', () async {
    values[('CompanyName', '040904e4')] = '';
    values[('ProductName', '040904e4')] = '';
    values[('ProductName', '040904b0')] = 'not-used';
    expect((await resolve()).support, r'R:\Redirected\Roaming\FlClash');
    expect(queries, [('CompanyName', '040904e4'), ('ProductName', '040904e4')]);
  });

  test('absent company and product use executable base name', () async {
    expect(
      (await resolve(path: r'Z:\Folder\Renamed.exe')).support,
      r'R:\Redirected\Roaming\Renamed',
    );
  });

  test(
    'metadata sanitization matches pinned plugin for valid result',
    () async {
      values[('CompanyName', '040904e4')] = r'A/B?...  ';
      values[('ProductName', '040904e4')] = 'x' * 260;
      expect(
        (await resolve()).support,
        r'R:\Redirected\Roaming\A_B_\' + 'x' * 255,
      );
    },
  );

  test('unsafe metadata is rejected before known folder lookup', () async {
    values[('ProductName', '040904e4')] = 'NUL.txt';
    await expectLater(resolve(), throwsFormatException);
    expect(calls, isEmpty);
  });

  test('relative module rejected before native callbacks', () async {
    await expectLater(resolve(path: 'FlClash.exe'), throwsFormatException);
    expect(queries, isEmpty);
    expect(calls, isEmpty);
  });

  test('missing known folder fails rather than guessing a profile', () async {
    await expectLater(
      resolveInstalledWindowsRoots(
        modulePath: module,
        readKnownFolder: (_, _) async => null,
        readVersionString: versionString,
      ),
      throwsFormatException,
    );
  });
}
