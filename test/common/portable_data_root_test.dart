import 'package:fl_clash/common/portable_data_root.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final windows = p.Context(style: p.Style.windows);
  const osRoot = r'C:\Users\local\AppData\Roaming\FlClash';

  PortableRootEvidence evidence(
    String directory, {
    PortableRootStatus status = PortableRootStatus.ready,
    String? root,
    String os = osRoot,
  }) => (
    canonicalExecutableDirectory: directory,
    canonicalOsDataRoot: os,
    canonicalPortableRoot: root ?? windows.join(directory, 'portable-data'),
    status: status,
  );

  Matcher failsWith(PortableRootStatus status) => throwsA(
    isA<PortableRootException>().having(
      (error) => error.status,
      'status',
      status,
    ),
  );

  test('normal mode keeps the OS root without probing a portable path', () {
    expect(
      resolveDataRoot(
        paths: windows,
        portable: false,
        executablePath: r'D:\FlClash\FlClash.exe',
        osDataRoot: osRoot,
        inspectPortable: (_) => throw StateError('unexpected probe'),
      ),
      osRoot,
    );
  });

  test('opt-in follows the current executable across drives and names', () {
    for (final directory in [r'D:\FlClash test', r'E:\移动 数据']) {
      expect(
        resolveDataRoot(
          paths: windows,
          portable: true,
          executablePath: windows.join(directory, 'FlClash.exe'),
          osDataRoot: osRoot,
          inspectPortable: (candidate) {
            expect(candidate, windows.join(directory, 'portable-data'));
            return evidence(directory);
          },
        ),
        windows.join(directory, 'portable-data'),
      );
    }
  });

  test('opt-in must not use the existing Flutter asset bundle directory', () {
    const directory = r'D:\FlClash';
    expect(
      () => resolveDataRoot(
        paths: windows,
        portable: true,
        executablePath: windows.join(directory, 'FlClash.exe'),
        osDataRoot: osRoot,
        inspectPortable: (candidate) {
          expect(candidate, windows.join(directory, 'portable-data'));
          return evidence(directory, root: windows.join(directory, 'data'));
        },
      ),
      failsWith(PortableRootStatus.invalid),
    );
  });

  test('opt-in rejects missing validation or relative inputs', () {
    expect(
      () => resolveDataRoot(
        paths: windows,
        portable: true,
        executablePath: r'D:\FlClash\FlClash.exe',
        osDataRoot: osRoot,
      ),
      failsWith(PortableRootStatus.invalid),
    );
    expect(
      () => resolveDataRoot(
        paths: windows,
        portable: true,
        executablePath: r'FlClash.exe',
        osDataRoot: osRoot,
        inspectPortable: (_) => throw StateError('unexpected probe'),
      ),
      failsWith(PortableRootStatus.invalid),
    );
  });

  test('opt-in reports failed inspection instead of falling back', () {
    const directory = r'D:\FlClash';
    for (final status in [
      PortableRootStatus.readOnly,
      PortableRootStatus.invalid,
      PortableRootStatus.conflict,
    ]) {
      expect(
        () => resolveDataRoot(
          paths: windows,
          portable: true,
          executablePath: windows.join(directory, 'FlClash.exe'),
          osDataRoot: osRoot,
          inspectPortable: (_) => evidence(directory, status: status),
        ),
        failsWith(status),
      );
    }
  });

  test('opt-in rejects a canonical root outside the executable directory', () {
    const directory = r'D:\FlClash';
    expect(
      () => resolveDataRoot(
        paths: windows,
        portable: true,
        executablePath: windows.join(directory, 'FlClash.exe'),
        osDataRoot: osRoot,
        inspectPortable: (_) =>
            evidence(directory, root: r'E:\other\portable-data'),
      ),
      failsWith(PortableRootStatus.invalid),
    );
  });

  test('opt-in refuses an OS data root overlap in either direction', () {
    const directory = r'D:\FlClash';
    for (final conflicting in [
      r'D:\FlClash\portable-data',
      r'D:\FlClash\portable-data\installed',
      r'D:\FlClash',
    ]) {
      expect(
        () => resolveDataRoot(
          paths: windows,
          portable: true,
          executablePath: windows.join(directory, 'FlClash.exe'),
          osDataRoot: conflicting,
          inspectPortable: (_) => evidence(directory, os: conflicting),
        ),
        failsWith(PortableRootStatus.conflict),
      );
    }
  });

  test('opt-in honors supplied POSIX path semantics', () {
    final posix = p.Context(style: p.Style.posix);
    expect(
      resolveDataRoot(
        paths: posix,
        portable: true,
        executablePath: '/mnt/portable/FlClash',
        osDataRoot: '/home/local/.config/FlClash',
        inspectPortable: (candidate) => (
          canonicalExecutableDirectory: '/mnt/portable',
          canonicalOsDataRoot: '/home/local/.config/FlClash',
          canonicalPortableRoot: candidate,
          status: PortableRootStatus.ready,
        ),
      ),
      '/mnt/portable/portable-data',
    );
  });
}
