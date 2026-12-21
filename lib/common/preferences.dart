import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum StartupCore { automatic, concord, mihomo, singBox }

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

  static const _preferConcordKey = 'preferConcordOnStart';
  static const _startupKey = 'startupCore';
  final startupCore = ValueNotifier(StartupCore.mihomo);
  final tailnetProfiles = ValueNotifier<Set<int>>(const {});
  static const _tailnetKey = 'concordTailnetProfiles';
  bool get preferConcord =>
      startupCore.value == StartupCore.automatic ||
      startupCore.value == StartupCore.concord;

  Future<void> initCorePreference({required bool hasDatabase}) async {
    final store = await _store.value;
    startupCore.value = StartupCore.mihomo;
    tailnetProfiles.value = const {};
    if (store == null) return;
    final profiles = store.get(_tailnetKey);
    if (profiles is List) {
      tailnetProfiles.value = profiles
          .whereType<String>()
          .map(int.tryParse)
          .whereType<int>()
          .toSet();
    }
    final chosen = store.get(_startupKey);
    if (chosen != null) {
      startupCore.value = StartupCore.values.firstWhere(
        (core) => core.name == chosen,
        orElse: () => StartupCore.mihomo,
      );
      return;
    }
    final saved = store.get(_preferConcordKey);
    final fresh =
        !hasDatabase &&
        ![
          configKey,
          clashConfigKey,
          'version',
          'upgradeVersion',
          'sharedState',
          appliedConfigMd5Key,
        ].any(store.containsKey);
    final automatic = saved == null ? fresh : saved == true;
    await setStartupCore(
      automatic ? StartupCore.automatic : StartupCore.mihomo,
    );
  }

  Future<void> setStartupCore(StartupCore core) async {
    final store = await _store.value;
    if (store == null || !await store.setString(_startupKey, core.name)) {
      throw StateError('Failed to save the startup core');
    }
    startupCore.value = core;
  }

  Future<void> setTailnet(int profile, bool enable) async {
    final store = await _store.value;
    final ids = {...tailnetProfiles.value};
    if (enable) {
      ids.add(profile);
    } else {
      ids.remove(profile);
    }
    if (store == null ||
        !await store.setStringList(
          _tailnetKey,
          ids.map((id) => id.toString()).toList(),
        )) {
      throw StateError('Failed to save Tailscale settings');
    }
    tailnetProfiles.value = ids;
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

  Future<void> clearPreferences() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.clear();
  }
}

final preferences = Preferences();
