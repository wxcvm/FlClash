import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

bool proxyLaunchHasAuthentication(WidgetRef ref) =>
    ref.read(networkSettingProvider).authentication.credentials.isNotEmpty;

bool proxyLaunchIsCurrent(WidgetRef ref, int port) =>
    !ref.read(safeModeProvider) &&
    ref.read(isStartProvider) &&
    !ref.read(suspendProvider) &&
    ref.read(coreStatusProvider) == CoreStatus.connected &&
    ref.read(patchClashConfigProvider).mixedPort == port &&
    !proxyLaunchHasAuthentication(ref);
