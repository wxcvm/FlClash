import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('no navigation view carries a global key of its own', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox();
        },
      ),
    );

    final items = navigation.getItems(openLogs: true, hasProxies: true);

    for (final item in items) {
      expect(item.builder(context).key, isNot(isA<GlobalKey>()));
    }
    final dashboard = items.singleWhere(
      (item) => item.label == PageLabel.dashboard,
    );
    expect(
      (dashboard.builder(context) as DashboardView).canonicalProfilesAvailable,
      isTrue,
    );
    final tools = items.singleWhere((item) => item.label == PageLabel.tools);
    expect(
      (tools.builder(context) as ToolsView).canonicalProfilesAvailable,
      isTrue,
    );
    expect(const ToolsView().canonicalProfilesAvailable, isFalse);
    final profiles = items.singleWhere(
      (item) => item.label == PageLabel.profiles,
    );
    expect(
      profiles.modes,
      containsAll([NavigationItemMode.mobile, NavigationItemMode.desktop]),
    );
  });

  List<PageLabel> labelsFor(
    NavigationItemMode mode, {
    bool capturing = false,
    bool hasProxies = true,
  }) => [
    for (final item in navigation.getItems(
      openLogs: true,
      hasProxies: hasProxies,
      capturing: capturing,
    ))
      if (item.modes.contains(mode)) item.label,
  ];

  test('the desktop sidebar keeps connections right after proxies', () {
    for (final capturing in [false, true]) {
      expect(labelsFor(NavigationItemMode.desktop, capturing: capturing), [
        PageLabel.dashboard,
        PageLabel.proxies,
        PageLabel.requests,
        PageLabel.profiles,
        PageLabel.tools,
      ]);
    }
  });

  test('destinations stay stable with no current proxy groups', () {
    for (final capturing in [false, true]) {
      for (final mode in NavigationItemMode.values) {
        expect(
          labelsFor(mode, capturing: capturing, hasProxies: false),
          labelsFor(mode, capturing: capturing),
          reason: '$mode, capturing: $capturing',
        );
      }
    }
  });
  test('logs open from the tools list alone', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.logs),
        mode == NavigationItemMode.more,
        reason: '$mode',
      );
    }
  });

  test('requests leaves the tools list for the mobile bar only while HTTP '
      'is captured', () {
    expect(labelsFor(NavigationItemMode.mobile), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull),
      contains(PageLabel.requests),
    );

    expect(labelsFor(NavigationItemMode.mobile, capturing: true), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.requests,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull, capturing: true),
      isNot(contains(PageLabel.requests)),
    );
  });
}
