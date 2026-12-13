import 'dart:io';

import 'package:path/path.dart' as p;

String sourcePath(FileSystemEntity file) =>
    p.split(p.relative(file.path)).join('/');

const sourceRoots = ['lib'];

List<FileSystemEntity> sourceEntities() => [
  for (final root in sourceRoots) ...Directory(root).listSync(recursive: true),
];
