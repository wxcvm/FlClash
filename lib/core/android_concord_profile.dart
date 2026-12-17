import 'dart:io';

const maxConcordProfileBytes = 16 * 1024 * 1024;

Future<T> withConcordProfile<T>({
  required Directory cache,
  required Stream<List<int>> bytes,
  required Future<T> Function(String path) submit,
  required void Function() onCleanupFailure,
}) async {
  final directory = await cache.createTemp('concord-ui-');
  try {
    final profile = File('${directory.path}/config.yaml');
    final handle = await profile.open(mode: FileMode.writeOnly);
    try {
      var total = 0;
      await for (final chunk in bytes) {
        total += chunk.length;
        if (total > maxConcordProfileBytes) {
          throw const FormatException('Profile too large');
        }
        await handle.writeFrom(chunk);
      }
      if (total == 0) throw const FormatException('Empty profile');
      await handle.flush();
    } finally {
      await handle.close();
    }
    return await submit(profile.path);
  } finally {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      onCleanupFailure();
    }
  }
}
