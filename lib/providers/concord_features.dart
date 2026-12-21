import 'dart:async';

import 'package:fl_clash/core/android_concord.dart';
import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/desktop/concord_usage.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final concordFeaturesProvider = Provider<ConcordFeatures?>((ref) {
  final android = service;
  if (android == null) {
    final subscription = nativeCoreRuntime.sessions.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(subscription.cancel);
    return nativeCoreRuntime.concord?.api;
  }
  final owner = android.nativeStatus;
  int? current() {
    final status = owner.value;
    return status?.engine == 'concord' && status?.state == 'STARTED'
        ? status?.startedAt
        : null;
  }

  final id = current();
  void changed() {
    if (current() != id) ref.invalidateSelf();
  }

  owner.addListener(changed);
  ref.onDispose(() => owner.removeListener(changed));
  return id == null ? null : AndroidConcord(android, id);
});

final androidConcordProvider = Provider<AndroidConcord?>((ref) {
  final api = ref.watch(concordFeaturesProvider);
  return api is AndroidConcord ? api : null;
});

final concordUsageProvider = Provider<ConcordUsage?>((ref) {
  final api = ref.watch(concordFeaturesProvider);
  if (api == null) return null;
  if (api is! AndroidConcord) return nativeCoreRuntime.concord?.usage;
  final recorder = ConcordUsage(api, usageDatabase);
  ref.onDispose(() => unawaited(recorder.close().catchError((Object _) {})));
  return recorder;
});

final activeTailnetProfileProvider = FutureProvider<int?>((ref) async {
  final api = ref.watch(concordFeaturesProvider);
  if (api == null) return null;
  if (api is AndroidConcord) {
    final state = await Service().getNativeStatusSnapshot();
    if (api.readySession == null || state['tailscale'] != true) return null;
    return state['profileId'] as int?;
  }
  final spec = nativeCoreRuntime.activeSpec;
  return spec?.tailnetHome != null ? spec?.profileId : null;
});
