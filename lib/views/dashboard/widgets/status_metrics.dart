import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// What either content of the status card lays out by, so that both stand
/// equally tall.
typedef StatusMetrics = ({
  EdgeInsetsDirectional padding,
  double gap,
  double heroTop,
  double cellGap,
  double badgeSize,
  AppTextStyle ip,
  AppTextStyle figure,
});

StatusMetrics statusMetricsOf(DashboardDensity density) => switch (density) {
  DashboardDensity.standard => (
    padding: const EdgeInsetsDirectional.fromSTEB(22, 20, 0, 20),
    gap: 16,
    heroTop: 10,
    cellGap: 28,
    badgeSize: 48,
    ip: AppTextStyle.title1,
    figure: AppTextStyle.largeTitle,
  ),
  DashboardDensity.compact => (
    padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 0, 16),
    gap: 16,
    heroTop: 8,
    cellGap: 22,
    badgeSize: 40,
    ip: AppTextStyle.title2,
    figure: AppTextStyle.title1,
  ),
  DashboardDensity.mobile => (
    padding: const EdgeInsetsDirectional.fromSTEB(20, 18, 0, 18),
    gap: 10,
    heroTop: 12,
    cellGap: 24,
    badgeSize: 48,
    ip: AppTextStyle.title2,
    figure: AppTextStyle.largeTitle,
  ),
};

/// A phone can grow vertically. At large text sizes, two narrow columns
/// would sometimes show just the picker arrows, without either value.
class StatusCells extends StatelessWidget {
  const StatusCells({
    super.key,
    required this.gap,
    required this.first,
    required this.second,
  });
  final double gap;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final mobile = !DashboardDensityScope.of(context).isDesktop;
    final scale = DashboardDensityScope.scaleOf(context);
    return LayoutBuilder(
      builder: (_, constraints) {
        if (mobile && constraints.maxWidth < 156 * scale) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [first, second],
          );
        }
        return Row(
          spacing: gap,
          children: [
            Flexible(child: first),
            Flexible(child: second),
          ],
        );
      },
    );
  }
}
