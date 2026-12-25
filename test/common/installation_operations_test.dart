import 'package:fl_clash/common/installation_operations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('installed mode invokes each existing operation exactly once', () async {
    const operations = InstallationOperations(portable: false);
    final writes = <InstallationOperation>[];
    for (final operation in InstallationOperation.values) {
      expect(
        await operations.run(operation, () async {
          writes.add(operation);
          return true;
        }, skipped: false),
        isTrue,
      );
    }
    expect(writes, InstallationOperation.values);
  });

  test('portable mode skips installer and registration callbacks', () async {
    const operations = InstallationOperations(portable: true);
    final writes = <InstallationOperation>[];
    for (final operation in InstallationOperation.values) {
      expect(
        await operations.run(operation, () async {
          writes.add(operation);
          return true;
        }, skipped: false),
        isFalse,
      );
    }
    expect(writes, isEmpty);
  });

  test(
    'default mode preserves operation failure instead of swallowing it',
    () async {
      const operations = InstallationOperations(portable: false);
      await expectLater(
        operations.run(
          InstallationOperation.installerUpdate,
          () async => throw StateError('existing failure'),
          skipped: false,
        ),
        throwsStateError,
      );
    },
  );
}
