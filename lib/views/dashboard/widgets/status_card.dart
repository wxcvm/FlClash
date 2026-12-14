import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'card.dart';
import '../status_options.dart';
import 'current_outbound_toggle.dart';
import 'status_backdrop.dart';
import 'status_metrics.dart';

typedef _Button = ({double size, double slot, double end});

_Button _buttonOf(StatusCardStyle style, DashboardDensity density) =>
    switch ((density, style)) {
      (DashboardDensity.standard, _) => (size: 104, slot: 120, end: 22),
      (DashboardDensity.compact, _) => (size: 84, slot: 100, end: 20),
      (DashboardDensity.mobile, StatusCardStyle.classic) => (
        size: 88,
        slot: 88,
        end: 16,
      ),
      (DashboardDensity.mobile, StatusCardStyle.bloom) => (
        size: 100,
        slot: 100,
        end: 18,
      ),
    };

CookieBackdrop _cookieOf(DashboardDensity density, {required bool running}) {
  final (size, end, top) = switch (density) {
    DashboardDensity.standard => (290.0, -64.0, -87.0),
    DashboardDensity.compact => (250.0, -64.0, -75.0),
    DashboardDensity.mobile => (240.0, -60.0, -66.0),
  };
  return CookieBackdrop(running: running, size: size, end: end, top: top);
}

/// Shared between the real dashboard and the inert style previews.
class StatusCardSurface extends StatelessWidget {
  const StatusCardSurface({
    super.key,
    required this.style,
    required this.running,
    required this.suspended,
    required this.rootAccess,
    required this.onPressed,
    required this.child,
  });

  final StatusCardStyle style;
  final bool running;
  final bool suspended;
  final bool rootAccess;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final density = DashboardDensityScope.of(context);
    final appLocalizations = context.appLocalizations;
    final metrics = statusMetricsOf(density);
    final button = _buttonOf(style, density);
    final content = Stack(
      children: [
        Positioned.fill(
          child: ClipRSuperellipse(
            borderRadius: AppRadius.all(dashboardCardRadius(density)),
            child: switch (style) {
              StatusCardStyle.classic => _cookieOf(density, running: running),
              StatusCardStyle.bloom => GlowBackdrop(
                running: running,
                centerFromEnd: button.end + button.slot / 2,
                buttonSize: button.size,
              ),
            },
          ),
        ),
        Row(
          spacing: metrics.gap,
          children: [
            Expanded(child: child),
            Padding(
              padding: EdgeInsetsDirectional.only(end: button.end),
              child: SizedBox(
                width: button.slot,
                child: Center(
                  child: switch (style) {
                    StatusCardStyle.classic => OutboundStartToggle(
                      size: button.size,
                      onPressed: onPressed,
                      running: running,
                      suspended: suspended,
                    ),
                    StatusCardStyle.bloom => BloomStartToggle(
                      size: button.size,
                      onPressed: onPressed,
                      running: running,
                      suspended: suspended,
                    ),
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: rootAccess ? 1 : 0),
      duration: context.motionDuration(commonDuration),
      builder: (context, root, child) => DashboardCard(
        padding: EdgeInsets.zero,
        semanticLabel: rootAccess
            ? '${appLocalizations.status} ${appLocalizations.root}'
            : appLocalizations.status,
        side: root == 0
            ? BorderSide.none
            : BorderSide(
                color: context.colorScheme.primary.withValues(alpha: root),
                width: 1.5,
              ),
        child: child!,
      ),
      child: content,
    );
  }
}

/// The title the status card opens with, beside the tunnel's state.
class StatusCardHeader extends StatelessWidget {
  const StatusCardHeader({
    super.key,
    required this.running,
    required this.suspended,
  });

  final bool running;
  final bool suspended;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final (label, tone) = suspended
        ? (appLocalizations.suspended, DashboardChipTone.warn)
        : running
        ? (appLocalizations.running, DashboardChipTone.ok)
        : (appLocalizations.notRunning, DashboardChipTone.idle);
    return DashboardCardHeader(
      glyph: AppGlyphs.status,
      title: appLocalizations.status,
      leading: [
        DashboardChip(
          label: label,
          tone: tone,
          dot: running,
          scaleHeight: true,
        ),
      ],
      scalesDown: true,
    );
  }
}
