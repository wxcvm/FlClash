import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Preferences {
  static Preferences? _instance;
  var _store = ResolveOnce(_open);

  Future<bool> get isInit async => await _store.value != null;

  Preferences._internal();

  static Future<SharedPreferences?> _open() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  Future<void> rebind() async {
    _store = ResolveOnce(_open);
    await _store.value;
  }

  factory Preferences() {
    _instance ??= Preferences._internal();
    return _instance!;
  }

  Future<int> getVersion() async {
    final preferences = await _store.value;
    return preferences?.getInt('version') ?? 0;
  }

  Future<void> setVersion(int version) async {
    final preferences = await _store.value;
    await preferences?.setInt('version', version);
  }

  Future<int> getUpgradeVersion() async {
    final preferences = await _store.value;
    return preferences?.getInt('upgradeVersion') ?? 0;
  }

  Future<void> setUpgradeVersion(int version) async {
    final preferences = await _store.value;
    await preferences?.setInt('upgradeVersion', version);
  }

  Future<void> saveShareState(SharedState shareState) async {
    final preferences = await _store.value;
    await preferences?.setString('sharedState', json.encode(shareState));
  }

  /// The md5 of the config.yaml the Core last accepted, which is also what
  /// the Android service applies when it starts without Flutter.
  Future<String?> getAppliedConfigMd5() async {
    final preferences = await _store.value;
    return preferences?.getString(appliedConfigMd5Key);
  }

  Future<void> saveAppliedConfigMd5(String? md5) async {
    final preferences = await _store.value;
    if (md5 == null) {
      await preferences?.remove(appliedConfigMd5Key);
    } else {
      await preferences?.setString(appliedConfigMd5Key, md5);
    }
  }

  Future<Map<String, Object?>?> getConfigMap() async {
    try {
      final preferences = await _store.value;
      final configString = preferences?.getString(configKey);
      if (configString == null) return null;
      final Map<String, Object?>? configMap = json.decode(configString);
      return configMap;
    } catch (e) {
      commonPrint.log(
        'getConfigMap error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<Map<String, Object?>?> getClashConfigMap() async {
    try {
      final preferences = await _store.value;
      final clashConfigString = preferences?.getString(clashConfigKey);
      if (clashConfigString == null) return null;
      return json.decode(clashConfigString);
    } catch (e) {
      commonPrint.log(
        'getClashConfigMap error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearClashConfig() async {
    try {
      final preferences = await _store.value;
      await preferences?.remove(clashConfigKey);
      return;
    } catch (e) {
      commonPrint.log(
        'clearClashConfig error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return;
    }
  }

  Future<Config?> getConfig() async {
    final configMap = await getConfigMap();
    if (configMap == null) {
      return null;
    }
    return Config.fromJson(configMap);
  }

  Future<bool> saveConfig(Config config) async {
    final preferences = await _store.value;
    return preferences?.setString(configKey, json.encode(config)) ?? false;
  }

  /// This selects the OS resolver path in generated Mihomo configuration.
  /// AdGuard keeps ownership of its own DNS provider and private URL.
  Future<bool> getFollowWindowsSystemDns() async {
    final shared = await _store.value;
    return shared?.getBool('followWindowsSystemDns') ?? false;
  }

  Future<bool> setFollowWindowsSystemDns(bool value) async {
    final shared = await _store.value;
    return await shared?.setBool('followWindowsSystemDns', value) ?? false;
  }

  // One device-local value; neither the saved widget order nor the
  // configuration used by the service is touched.
  static const _dashboardStatusKey = 'dashboardStatusCard.v1';

  // SharedPreferences updates its in-process cache before the backing
  // store confirms a write. A remounted dashboard must not mistake a
  // rejected opt-in for permission to start the address probe.
  ({SharedPreferences store, Object? before, String attempted})?
  _rejectedStatus;
  Completer<void>? _savingStatus;

  Object? _dashboardStatusValue(SharedPreferences shared) {
    final current = shared.get(_dashboardStatusKey);
    final rejected = _rejectedStatus;
    if (rejected != null &&
        identical(rejected.store, shared) &&
        current == rejected.attempted) {
      return rejected.before;
    }
    return current;
  }

  Future<String?> getDashboardStatusCard() async {
    final shared = await _store.value;
    if (shared == null) throw StateError('Preferences unavailable');
    await _savingStatus?.future;
    return _dashboardStatusValue(shared) as String?;
  }

  Future<bool> setDashboardStatusCard(String value) async {
    final shared = await _store.value;
    if (shared == null || _savingStatus != null) return false;
    final before = _dashboardStatusValue(shared);
    final gate = _savingStatus = Completer<void>();
    var saved = false;
    try {
      saved = await shared.setString(_dashboardStatusKey, value);
      return saved;
    } finally {
      _rejectedStatus = saved
          ? null
          : (store: shared, before: before, attempted: value);
      _savingStatus = null;
      gate.complete();
    }
  }

  Future<SystemDnsRecord?> getSystemDnsRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(systemDnsRecordKey);
      if (raw == null) {
        return null;
      }
      return SystemDnsRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getSystemDnsRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearSystemDnsRecord() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.remove(systemDnsRecordKey);
  }

  Future<BootRecord?> getBootRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(bootRecordKey);
      if (raw == null) {
        return null;
      }
      return BootRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getBootRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> saveBootRecord(BootRecord record) async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.setString(bootRecordKey, json.encode(record));
  }

  // Bootstrap opens the store before navigation. Reading the cached value
  // avoids a first frame on the wrong tab or a late read undoing a new choice.
  String? requestsChoice(String key) {
    final value = _store.resolvedOrNull?.get('requests.v1.$key');
    return value is String ? value : null;
  }

  Future<void> saveRequestsChoice(String key, String value) async {
    final store = _store.resolvedOrNull;
    if (store == null) return;
    try {
      if (await store.setString('requests.v1.$key', value)) return;
    } catch (_) {
      // Keep this page usable even when the local store is unavailable.
    }
    commonPrint.log(
      'Cannot save requests view choice',
      logLevel: LogLevel.warning,
    );
  }

  Future<void> clearPreferences() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.clear();
  }
}

final preferences = Preferences();
