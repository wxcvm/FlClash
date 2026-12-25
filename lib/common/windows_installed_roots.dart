import 'package:path/path.dart' as p;

const windowsKnownFolderDefaultFlags = 0;
const windowsRoamingAppDataId = '{3EB685DB-65F9-4CF6-A03A-E3EF65729F3D}';
const windowsLocalAppDataId = '{F1B32785-6FBA-4FCF-9D55-7B8E7F157091}';

typedef InstalledWindowsRoots = ({String support, String cache});
typedef KnownFolderReader = Future<String?> Function(String id, int flags);
typedef VersionStringReader = String? Function(String key, String translation);

Future<InstalledWindowsRoots> resolveInstalledWindowsRoots({
  required String modulePath,
  required KnownFolderReader readKnownFolder,
  required VersionStringReader readVersionString,
}) async {
  if (!p.windows.isAbsolute(modulePath)) {
    throw const FormatException('Invalid Windows module path');
  }
  String? read(String key) =>
      readVersionString(key, '040904e4') ?? readVersionString(key, '040904b0');
  final company = _sanitize(read('CompanyName'));
  final product =
      _sanitize(read('ProductName')) ??
      p.windows.basenameWithoutExtension(modulePath);
  if (!_safeComponent(product) ||
      (company != null && !_safeComponent(company))) {
    throw const FormatException('Invalid Windows application metadata');
  }

  Future<String> root(String id) async {
    final base = await readKnownFolder(id, windowsKnownFolderDefaultFlags);
    if (base == null || !p.windows.isAbsolute(base)) {
      throw const FormatException('Unavailable Windows known folder');
    }
    return p.windows.joinAll([base, if (company != null) company, product]);
  }

  return (
    support: await root(windowsRoamingAppDataId),
    cache: await root(windowsLocalAppDataId),
  );
}

String? _sanitize(String? value) {
  if (value == null) return null;
  var name = value
      .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
      .trimRight()
      .replaceAll(RegExp(r'[.]+$'), '');
  if (name.length > 255) name = name.substring(0, 255);
  return name.isEmpty ? null : name;
}

bool _safeComponent(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    name.length <= 255 &&
    !name.endsWith('.') &&
    name == name.trimRight() &&
    !RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(name) &&
    !RegExp(
      r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)',
      caseSensitive: false,
    ).hasMatch(name);
