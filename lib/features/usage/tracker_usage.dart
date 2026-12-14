import 'dart:io';

import 'package:fl_clash/models/models.dart';

import 'request_usage.dart';

const recentUsageLimit = 2000;

UsageSnapshot recentTrackerUsage(List<TrackerInfo> recent) {
  final first = recent.length > recentUsageLimit
      ? recent.length - recentUsageLimit
      : 0;
  return trackerUsage(recent.skip(first));
}

/// Use the existing Requests counters; do not blend in the dashboard totals, which may
/// be proxy-only and have their own reset lifecycle.
UsageSnapshot trackerUsage(Iterable<TrackerInfo> requests) => UsageSnapshot(
  requests.map(
    (item) => UsageObservation(
      id: item.id,
      start: item.start,
      up: item.upload,
      down: item.download,
      process: _processName(item.metadata.process),
      uid: item.metadata.uid,
      host: _safeHost(item.metadata.host),
      destinationIP: _safeIP(item.metadata.destinationIP),
      chains: item.chains,
    ),
  ),
);

String _processName(String value) {
  final name = value.trim().split(RegExp(r'[/\\]')).last;
  return name.length <= 255 ? name : '';
}

String _safeIP(String value) {
  final clean = value.trim();
  return clean.length <= 64 &&
          !clean.contains('%') &&
          InternetAddress.tryParse(clean) != null
      ? clean
      : '';
}

String _safeHost(String value) {
  final host = value.trim();
  if (host.contains(':')) return _safeIP(host);
  return host.length <= 253 && !RegExp(r'[\s/@?#\\]').hasMatch(host)
      ? host
      : '';
}
