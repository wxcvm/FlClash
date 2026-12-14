import 'package:flutter/widgets.dart';

// The upstream grids follow names when a refresh reorders nodes. A FIC
// response may contain duplicate names, so only unambiguous names can follow
// across snapshots. Duplicate rows keep distinct keys within one snapshot.
final class ProxyCardKeys {
  ProxyCardKeys(Iterable<String> names) {
    for (final (index, name) in names.indexed) {
      _names.add(name);
      final previous = _unique[name];
      if (previous == null) {
        _unique[name] = index;
      } else {
        if (previous >= 0) {
          _unique[name] = -1;
          _markDuplicate(previous);
        }
        _markDuplicate(index);
      }
    }
  }

  final _names = <String>[];
  final _unique = <String, int>{};
  final _duplicateKeys = <int, ObjectKey>{};
  final _duplicateIndices = <ObjectKey, int>{};

  void _markDuplicate(int index) {
    final key = ObjectKey(Object());
    _duplicateKeys[index] = key;
    _duplicateIndices[key] = index;
  }

  LocalKey keyAt(int index) => _duplicateKeys[index] ?? ValueKey(_names[index]);

  int? findIndex(Key key) {
    if (key case ValueKey<String>(:final value)) {
      final index = _unique[value];
      return index != null && index >= 0 ? index : null;
    }
    return key is ObjectKey ? _duplicateIndices[key] : null;
  }
}
