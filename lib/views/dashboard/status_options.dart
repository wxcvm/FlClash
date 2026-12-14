import 'package:flutter/widgets.dart';

enum StatusCardStyle { classic, bloom }

/// The two choices are persisted atomically. Absent means FIC's original
/// presentation; unreadable must not silently reactivate the exit probe.
class StatusCardOptions {
  const StatusCardOptions({
    this.style = StatusCardStyle.classic,
    this.exitAddress = true,
  });

  static const privateFallback = StatusCardOptions(exitAddress: false);

  final StatusCardStyle style;
  final bool exitAddress;

  String get encoded => '${style.name}:${exitAddress ? 'exit' : 'runtime'}';

  static StatusCardOptions decode(String? value) {
    if (value == null) return const StatusCardOptions();
    for (final style in StatusCardStyle.values) {
      for (final enabled in [true, false]) {
        final options = StatusCardOptions(style: style, exitAddress: enabled);
        if (value == options.encoded) return options;
      }
    }
    throw const FormatException('Unknown status card choice');
  }
}

/// Owned by one DashboardView, including its editor and the settings sheet.
/// Never start a probe or commit a new choice on a partial read/write.
class StatusCardController extends ChangeNotifier {
  StatusCardController({required this.read, required this.write});

  final Future<String?> Function() read;
  final Future<bool> Function(String) write;

  StatusCardOptions _value = StatusCardOptions.privateFallback;
  StatusCardOptions get value => _value;
  bool _disposed = false;
  bool _busy = false;
  bool _loadFailed = false;
  bool _writeFailed = false;
  bool get busy => _busy;
  bool get loadFailed => _loadFailed;
  bool get writeFailed => _writeFailed;

  Future<void> load() async {
    if (_busy || _disposed) return;
    _busy = true;
    _value = StatusCardOptions.privateFallback;
    _writeFailed = false;
    notifyListeners();
    try {
      final options = StatusCardOptions.decode(await read());
      if (_disposed) return;
      _value = options;
      _loadFailed = false;
    } catch (_) {
      _loadFailed = true;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> select(StatusCardOptions next) async {
    if (_busy || _disposed) return;
    if (!_loadFailed && !_writeFailed && next.encoded == _value.encoded) {
      return;
    }
    _busy = true;
    notifyListeners();
    try {
      final ok = await write(next.encoded);
      if (_disposed) return;
      if (ok) {
        _value = next;
        _loadFailed = false;
      }
      _writeFailed = !ok;
    } catch (_) {
      _writeFailed = true;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class StatusCardScope extends InheritedNotifier<StatusCardController> {
  const StatusCardScope({
    super.key,
    required super.notifier,
    required super.child,
  });

  static StatusCardController? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StatusCardScope>()?.notifier;
}
