import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String section(String source, String start, String end) {
  final begin = source.indexOf(start);
  expect(begin, greaterThanOrEqualTo(0));
  final finish = source.indexOf(end, begin + start.length);
  expect(finish, greaterThan(begin));
  return source.substring(begin, finish);
}

void before(String source, String guard, String action) {
  final guardIndex = source.indexOf(guard);
  final actionIndex = source.indexOf(action);
  expect(guardIndex, greaterThanOrEqualTo(0));
  expect(actionIndex, greaterThan(guardIndex));
}

void main() {
  final installer = File(
    'windows/packaging/exe/inno_setup.iss',
  ).readAsStringSync();
  final runner = File('windows/runner/main.cpp').readAsStringSync();

  test(
    'installer rejects portable destination before shutdown or service actions',
    () {
      final prepare = section(
        installer,
        'function PrepareToInstall',
        'procedure CurStepChanged',
      );
      before(
        prepare,
        'Result := PortableDestinationError;',
        'WaitForUpdatingApp',
      );
      before(
        prepare,
        'Result := PortableDestinationError;',
        'WaitForInteractiveExit',
      );
      before(
        prepare,
        'Result := PortableDestinationError;',
        'UnregisterHelperService',
      );
      final guard = section(
        installer,
        'function PortablePathExistsOrUnknown',
        'procedure ClearStaleProxy',
      );
      expect(
        guard,
        contains("PortableArtifactExistsOrUnknown('FlClash.portable')"),
      );
      expect(
        guard,
        contains("PortableArtifactExistsOrUnknown('portable-data')"),
      );
      expect(guard, contains('(Error <> 2) and (Error <> 3)'));
      expect(guard, contains('PortablePathExistsOrUnknown(Parent)'));
      expect(guard, contains('FindFirst(AddBackslash(Parent)'));
      expect(guard, contains('Error := DLLGetLastError'));
      before(
        guard,
        'until not FindNext(Entry)',
        'Attributes := FIC_GetFileAttributes(Path);\n    Result',
      );
      expect(guard, contains(r'Local\flclash.portable.active.v1'));
      final install = section(
        installer,
        'procedure CurStepChanged',
        'function InitializeUninstall',
      );
      before(
        install,
        'Error := PortableDestinationError;',
        'RaiseException(Error)',
      );
      final cleanup = section(
        installer,
        'procedure ClearStaleProxy',
        'function PointsIntoApp',
      );
      before(
        cleanup,
        "if PortableDestinationError <> '' then Exit;",
        'Exec(AppPath',
      );
    },
  );

  test('new uninstall guard precedes resource and installed data actions', () {
    final init = section(
      installer,
      'function InitializeUninstall',
      'procedure RemoveUserData',
    );
    before(
      init,
      'Error := PortableDestinationError;',
      'WaitForInteractiveExit',
    );
    before(
      init,
      'Error := PortableDestinationError;',
      'UnregisterHelperService',
    );
    final post = section(
      installer,
      'procedure CurUninstallStepChanged',
      '[Languages]',
    );
    before(
      post,
      "if PortableDestinationError <> '' then Exit;",
      'RemoveUserRegistrations',
    );
    before(
      post,
      "if PortableDestinationError <> '' then Exit;",
      'RemoveUserData;',
    );
  });

  test(
    'native cleanup does not load Rust cleanup until verified unmarked and inactive',
    () {
      final artifact = section(
        runner,
        'ArtifactState BundleArtifact',
        'bool PortableFamilyInactive',
      );
      expect(
        artifact,
        contains('ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND'),
      );
      expect(artifact, contains('FindFirstFileW'));
      expect(artifact, contains('ERROR_NO_MORE_FILES'));
      expect(artifact, contains('ArtifactState::unknown'));
      final guard = section(
        runner,
        'bool CanRunInstalledCleanup',
        'bool NoOtherKnownFlClashProcess',
      );
      expect(guard, contains('L"FlClash.portable"'));
      expect(guard, contains('L"portable-data"'));
      expect(guard, contains('PortableFamilyInactive()'));
      final cleanup = section(
        runner,
        'bool ClearStaleProxy',
        'HWND FindRunningWindow',
      );
      before(
        cleanup,
        'if (!CanRunInstalledCleanup()) return false;',
        'RustApiFunction',
      );
    },
  );

  test('same-executable forwarding remains before portable family gate', () {
    final entry = runner.substring(runner.indexOf('int APIENTRY wWinMain'));
    before(
      entry,
      'if (HWND running = FindRunningWindow())',
      'if (!ClaimPortableFamilyIfNeeded())',
    );
    before(
      entry,
      'if (!ClaimPortableFamilyIfNeeded())',
      'flutter::DartProject project',
    );
    final gate = section(
      runner,
      'bool ClaimPortableFamilyIfNeeded',
      'bool ClearStaleProxy',
    );
    expect(gate, contains('marker == ArtifactState::unknown'));
    expect(
      gate,
      contains(
        'marker == ArtifactState::absent) return PortableFamilyInactive()',
      ),
    );
    before(gate, 'CreateMutexW', 'NoOtherKnownFlClashProcess()');
    final scan = section(
      runner,
      'bool NoOtherKnownFlClashProcess',
      'bool ClaimPortableFamilyIfNeeded',
    );
    expect(scan, contains('CreateToolhelp32Snapshot'));
    expect(scan, contains('L"FlClash.exe"'));
    expect(scan, contains('L"FlClashCore.exe"'));
    expect(scan, contains('ERROR_NO_MORE_FILES'));
    expect(scan, isNot(contains('TerminateProcess')));
  });
}
