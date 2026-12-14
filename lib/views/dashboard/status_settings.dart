import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'layout.dart';
import 'status_options.dart';
import 'style.dart';
import 'widgets/card.dart';
import 'widgets/status_card.dart';
import 'widgets/status_metrics.dart';

// Ported from the seven upstream locales while the generated FIC model
// does not yet ship these keys.
typedef _Labels = ({
  String settings,
  String exit,
  String description,
  String classic,
  String bloom,
});

_Labels _labels(BuildContext context) => switch (Localizations.localeOf(
  context,
).languageCode) {
  'zh' => (
    settings: '状态卡设置',
    exit: '出口 IP 检测',
    description: '关闭后显示时长、配置和出站模式',
    classic: '经典',
    bloom: '盛开',
  ),
  'ja' => (
    settings: 'ステータスカードの設定',
    exit: '出口 IP の確認',
    description: 'オフにすると稼働時間、プロファイル、アウトバウンドモードを表示します',
    classic: 'クラシック',
    bloom: '開花',
  ),
  'ko' => (
    settings: '상태 카드 설정',
    exit: '출구 IP 확인',
    description: '끄면 카드에 실행 시간, 프로필, 아웃바운드 모드가 표시됩니다',
    classic: '클래식',
    bloom: '개화',
  ),
  'es' => (
    settings: 'Ajustes de la tarjeta de estado',
    exit: 'Comprobación de la IP de salida',
    description:
        'Si se desactiva, la tarjeta muestra el tiempo de actividad, el perfil y el modo de salida',
    classic: 'Clásico',
    bloom: 'Floración',
  ),
  'fr' => (
    settings: 'Réglages de la carte d’état',
    exit: 'Vérification de l’IP de sortie',
    description:
        'Désactivée, la carte affiche la durée d’exécution, le profil et le mode de sortie',
    classic: 'Classique',
    bloom: 'Éclosion',
  ),
  'ru' => (
    settings: 'Настройки карточки статуса',
    exit: 'Проверка выходного IP',
    description:
        'Если выключено, карточка показывает время работы, профиль и режим исходящего трафика',
    classic: 'Классический',
    bloom: 'Цветение',
  ),
  _ => (
    settings: 'Status card settings',
    exit: 'Exit IP check',
    description:
        'When off, the card shows the run time, profile and outbound mode',
    classic: 'Classic',
    bloom: 'Bloom',
  ),
};
String statusCardSettingsTitle(BuildContext context) =>
    _labels(context).settings;

Future<void> showStatusSettingsSheet(
  BuildContext context,
  StatusCardController controller,
) {
  return showSheet<void>(
    context: context,
    props: SheetProps(backgroundColor: DashboardColors.of(context).page),
    builder: (_) => StatusSettingsSheet(controller: controller),
  );
}

class StatusSettingsSheet extends StatelessWidget {
  const StatusSettingsSheet({super.key, required this.controller});

  final StatusCardController controller;

  @override
  Widget build(BuildContext context) {
    final labels = _labels(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final scale = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final strings = context.appLocalizations;
    return Scaffold(
      backgroundColor: DashboardColors.of(context).page,
      title: labels.settings,
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final options = controller.value;
          return SingleChildScrollView(
            padding: context.listInsets.page().copyWith(
              top: context.contentTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            child: DashboardDensityScope(
              density: DashboardDensity.mobile,
              scale: scale,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  if (controller.loadFailed || controller.writeFailed)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        controller.writeFailed
                            ? (zh
                                  ? '保存失败，原设置未更改。请重试。'
                                  : 'Could not save. Your previous choice is still active. Try again.')
                            : (zh
                                  ? '读取失败，状态卡暂不检测出口 IP。请选择设置。'
                                  : 'Could not read your choice. The card will not check your exit IP until you choose a setting.'),
                        style: DashboardText.label(
                          context,
                          color: context.colorScheme.error,
                        ),
                      ),
                    ),
                  DashboardBlock(
                    radius: DashboardCorner.mobileBlock,
                    color: DashboardColors.of(context).card,
                    child: ListItem.toggle(
                      title: Text(labels.exit),
                      subtitle: Text(labels.description),
                      value: options.exitAddress,
                      onChanged: controller.busy
                          ? null
                          : (enabled) {
                              unawaited(
                                controller.select(
                                  StatusCardOptions(
                                    style: options.style,
                                    exitAddress: enabled,
                                  ),
                                ),
                              );
                            },
                    ),
                  ),
                  Text(strings.style, style: DashboardText.rowTitle(context)),
                  for (final style in StatusCardStyle.values)
                    _StyleChoice(
                      style: style,
                      label: style == StatusCardStyle.classic
                          ? labels.classic
                          : labels.bloom,
                      selected: style == options.style,
                      exitAddress: options.exitAddress,
                      onPressed: controller.busy
                          ? null
                          : () {
                              unawaited(
                                controller.select(
                                  StatusCardOptions(
                                    style: style,
                                    exitAddress: options.exitAddress,
                                  ),
                                ),
                              );
                            },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Neither preview can see a real address, observe a provider or start a
/// tunnel. Only the overlaid selector is interactive, including by keyboard.
class _StyleChoice extends StatelessWidget {
  const _StyleChoice({
    required this.style,
    required this.label,
    required this.selected,
    required this.exitAddress,
    required this.onPressed,
  });

  final StatusCardStyle style;
  final String label;
  final bool selected;
  final bool exitAddress;
  final VoidCallback? onPressed;

  static void _preview() {}

  @override
  Widget build(BuildContext context) {
    final metrics = statusMetricsOf(DashboardDensity.mobile);
    final strings = context.appLocalizations;
    return Stack(
      children: [
        ExcludeSemantics(
          child: ExcludeFocus(
            child: AbsorbPointer(
              child: RepaintBoundary(
                child: StatusCardSurface(
                  style: style,
                  running: true,
                  suspended: false,
                  rootAccess: false,
                  onPressed: _preview,
                  child: Padding(
                    padding: metrics.padding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        Text(label, style: DashboardText.rowTitle(context)),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            exitAddress ? '*****' : '01:23:45',
                            style: DashboardText.figure(
                              context,
                              metrics.figure,
                            ),
                          ),
                        ),
                        Text(
                          exitAddress ? strings.outboundIp : strings.runTime,
                          style: DashboardText.label(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: PressSurface(
            key: ValueKey(style),
            fill: Colors.transparent,
            shape: AppShape.all(DashboardCorner.mobileCard),
            onPressed: onPressed,
            childFills: true,
            child: Semantics(
              selected: selected,
              label: label,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        if (selected)
          const PositionedDirectional(
            top: 8,
            end: 8,
            child: IgnorePointer(child: SelectionBadge()),
          ),
      ],
    );
  }
}
