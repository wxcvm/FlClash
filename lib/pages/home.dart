import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/android_concord.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/app_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/home_runtime_plan.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/views/config/android_native_dashboard.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/dashboard/concord_home.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasViewSize = ref.watch(
      viewSizeProvider.select((size) => !size.isEmpty),
    );
    // The window is revealed on this frame; under the Windows sidebar
    // material an unpainted body shows black until the next frame lands.
    if (!hasViewSize) {
      return ColoredBox(color: SurfaceLevel.page.colorOf(context.colorScheme));
    }
    final android = service;
    final normal = Consumer(
      builder: (_, ref, _) {
        final navigationItems = ref
            .watch(currentNavigationItemsStateProvider)
            .value;
        final isMobile = ref.watch(isMobileViewProvider);
        return _HomePageView(
          navigationItems: navigationItems,
          pageBuilder: (_, index) {
            final navigationItem = navigationItems[index];
            return _NavigationPage(
              key: ValueKey(navigationItem.label),
              item: navigationItem,
              isMobile: isMobile,
              view: navigationItem.builder(context),
            );
          },
        );
      },
    );
    if (android != null) {
      return AndroidRuntimeHome(
        status: android.nativeStatus,
        unavailable: android.nativeStatusUnavailable,
        child: normal,
      );
    }
    return _CanonicalHomeShell(child: normal);
  }
}

class _CanonicalHomeShell extends StatelessWidget {
  const _CanonicalHomeShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return HomeBackScopeContainer(
      child: AppSidebarContainer(child: _HomeShell(child: child)),
    );
  }
}

class AndroidRuntimeHome extends ConsumerWidget {
  const AndroidRuntimeHome({
    super.key,
    required this.status,
    required this.unavailable,
    required this.child,
  });

  final ValueListenable<AndroidNativeStatus?> status;
  final ValueListenable<bool> unavailable;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _CanonicalHomeShell(
      child: ListenableBuilder(
        listenable: Listenable.merge([status, unavailable]),
        builder: (context, normal) {
          final owner = status.value;
          final plan = HomeRuntimePlan.android(
            owner,
            unavailable: unavailable.value,
          );
          if (plan.owner == HomeRuntimeOwner.mihomo ||
              plan.phase == HomeRuntimePhase.stopped) {
            return normal!;
          }
          return _AndroidRuntimeContent(plan: plan);
        },
        child: child,
      ),
    );
  }
}

class _AndroidRuntimeContent extends ConsumerStatefulWidget {
  const _AndroidRuntimeContent({required this.plan});

  final HomeRuntimePlan plan;

  @override
  ConsumerState<_AndroidRuntimeContent> createState() =>
      _AndroidRuntimeContentState();
}

class _AndroidRuntimeContentState
    extends ConsumerState<_AndroidRuntimeContent> {
  AndroidNativeSection _lastSection = AndroidNativeSection.overview;
  final _concordPages = <PageLabel>{};

  @override
  void didUpdateWidget(_AndroidRuntimeContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plan.owner != widget.plan.owner ||
        oldWidget.plan.generation != widget.plan.generation) {
      _concordPages.clear();
      _lastSection = AndroidNativeSection.overview;
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = ref.watch(shownPageLabelProvider);
    final plan = widget.plan;
    if (plan.owner == HomeRuntimeOwner.singBox) {
      final section = switch (label) {
        PageLabel.dashboard => AndroidNativeSection.overview,
        PageLabel.proxies => AndroidNativeSection.proxies,
        PageLabel.tools => AndroidNativeSection.tools,
        PageLabel.logs => AndroidNativeSection.logs,
        _ => null,
      };
      if (section != null) _lastSection = section;
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: section == null,
            child: TickerMode(
              enabled: section != null,
              child: AndroidNativeDashboard(
                key: ValueKey(plan.generation),
                home: true,
                active: section != null,
                section: _lastSection,
              ),
            ),
          ),
          if (section == null)
            _UnavailableRuntimePage(label: label, plan: plan),
        ],
      );
    }
    if (plan.owner == HomeRuntimeOwner.concord) {
      if (label == PageLabel.dashboard || label == PageLabel.proxies) {
        _concordPages.add(label);
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          for (final page in _concordPages)
            Offstage(
              key: ValueKey((plan.generation, page)),
              offstage: label != page,
              child: TickerMode(
                enabled: label == page,
                child: ConcordRuntimePage(
                  startedAt: plan.generation!,
                  page: page,
                  active: label == page,
                ),
              ),
            ),
          if (label == PageLabel.tools)
            ToolsView(
              morePageBuilder: (context, item) => switch (item.label) {
                PageLabel.requests => AndroidConcordRequestsPage(
                  startedAt: plan.generation!,
                ),
                PageLabel.logs => BaseScaffold(
                  title: context.appLocalizations.logs,
                  body: NullStatus(
                    label: context.appLocalizations.serviceUnavailable,
                    illustration: NullStatusIllustration.data,
                  ),
                ),
                _ => item.builder(context),
              },
            )
          else if (label == PageLabel.requests)
            AndroidConcordRequestsPage(startedAt: plan.generation!)
          else if (!_concordPages.contains(label))
            _UnavailableRuntimePage(label: label, plan: plan),
        ],
      );
    }
    return label == PageLabel.dashboard || label == PageLabel.tools
        ? AndroidCoreView(
            readOnly: false,
            showAppAppearanceSettings: label == PageLabel.tools,
          )
        : _UnavailableRuntimePage(label: label, plan: plan);
  }
}

class AndroidConcordRequestsPage extends StatefulWidget {
  const AndroidConcordRequestsPage({super.key, required this.startedAt});

  final int startedAt;

  @override
  State<AndroidConcordRequestsPage> createState() =>
      _AndroidConcordRequestsPageState();
}

class _AndroidConcordRequestsPageState
    extends State<AndroidConcordRequestsPage> {
  final _service = Service();
  late AndroidConcord _owner = AndroidConcord(_service, widget.startedAt);

  @override
  void didUpdateWidget(AndroidConcordRequestsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startedAt != widget.startedAt) {
      _owner = AndroidConcord(_service, widget.startedAt);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _service.nativeStatus,
        _service.nativeStatusUnavailable,
      ]),
      builder: (context, _) => _owner.readySession != null
          ? RequestsView(key: ValueKey(widget.startedAt), boundAndroid: _owner)
          : BaseScaffold(
              title: context.appLocalizations.requests,
              body: NullStatus(
                label: context.appLocalizations.serviceUnavailable,
                illustration: NullStatusIllustration.data,
              ),
            ),
    );
  }
}

class _UnavailableRuntimePage extends ConsumerWidget {
  const _UnavailableRuntimePage({required this.label, required this.plan});

  final PageLabel label;
  final HomeRuntimePlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final profile = label == PageLabel.profiles
        ? ref.watch(currentProfileProvider)
        : null;
    return BaseScaffold(
      title: label.label,
      body: ListView(
        padding: context.listInsets.page(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          generateSection(
            items: [
              if (label == PageLabel.profiles)
                ListItem(
                  title: Text(l.profile),
                  subtitle: Text(profile?.realLabel ?? '—'),
                ),
              ListItem(
                title: Text(l.serviceUnavailable),
                subtitle: Text(switch (plan.phase) {
                  HomeRuntimePhase.running =>
                    '${l.core}: ${plan.owner?.name ?? l.unknown}',
                  HomeRuntimePhase.changing => l.connecting,
                  HomeRuntimePhase.stopped => l.disconnected,
                  HomeRuntimePhase.unavailable => l.engineReading,
                }),
              ),
              ListItem(
                title: Text(l.dashboard),
                onTap: () => ref
                    .read(currentPageLabelProvider.notifier)
                    .toPage(PageLabel.dashboard),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HomeShell extends ConsumerWidget {
  const _HomeShell({required this.child});

  final Widget child;

  void _handleToPage(PageLabel pageLabel, WidgetRef ref) {
    ref.read(currentPageLabelProvider.notifier).toPage(pageLabel);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(navigationStateProvider);
    final isMobile = state.viewMode == ViewMode.mobile;
    final navigationItems = state.navigationItems;
    final floating = ref.watch(
      appSettingProvider.select((state) => state.floatingNavigationBar),
    );
    return Surface(
      color: SurfaceLevel.page.colorOf(context.colorScheme),
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: FocusTraversalGroup(
                    policy: PageTraversalPolicy(),
                    child: BottomInsetScope(
                      inset: isMobile && floating
                          ? NavigationDock.insetOf(context)
                          : 0,
                      child: _BodyPadding(isMobile: isMobile, child: child),
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 0,
                  child: AnimatedVisibility.bottomNavigation(
                    visible: isMobile && floating,
                    child: BarItemPresence.held(
                      child: _NavigationPadding(
                        child: NavigationDock(
                          destinations: [
                            for (final item in navigationItems)
                              NavigationDockDestination(
                                glyph: item.glyph,
                                label: item.label.label,
                              ),
                          ],
                          selectedIndex: state.currentIndex,
                          onSelected: (index) {
                            _handleToPage(navigationItems[index].label, ref);
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          AnimatedVisibility.bottomNavigation(
            visible: isMobile && !floating,
            child: _NavigationPadding(
              child: NavigationBar(
                destinations: [
                  for (final (index, item) in navigationItems.indexed)
                    NavigationDestination(
                      icon: AnimatedGlyph(
                        glyph: item.glyph,
                        filled: index == state.currentIndex,
                      ),
                      label: item.label.label,
                    ),
                ],
                selectedIndex: state.currentIndex,
                onDestinationSelected: (index) {
                  _handleToPage(navigationItems[index].label, ref);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BodyPadding extends StatelessWidget {
  const _BodyPadding({required this.isMobile, required this.child});

  final bool isMobile;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.removePadding(
      removeTop: false,
      removeBottom: isMobile,
      removeLeft: isMobile,
      removeRight: isMobile,
      context: context,
      child: child,
    );
  }
}

class _NavigationPadding extends StatelessWidget {
  const _NavigationPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.removePadding(
      removeTop: true,
      removeBottom: false,
      removeLeft: true,
      removeRight: true,
      context: context,
      child: child,
    );
  }
}

class _NavigationPage extends StatelessWidget {
  const _NavigationPage({
    super.key,
    required this.item,
    required this.isMobile,
    required this.view,
  });

  final NavigationItem item;
  final bool isMobile;
  final Widget view;

  @override
  Widget build(BuildContext context) {
    // The global key lives here, not on the view: the same view also opens as
    // a pushed page, which may overlap a pop of itself.
    final scopedView = PageFocusScope(
      child: KeyedSubtree(key: GlobalObjectKey(item.label), child: view),
    );
    final keptView = KeepScope(
      key: ValueKey(item.label),
      child: isMobile
          ? scopedView
          : Navigator(
              key: ValueKey('${item.label.name}_navigator'),
              pages: [RootPage(child: scopedView)],
              onDidRemovePage: (_) {},
            ),
    );
    return Consumer(
      builder: (_, ref, child) {
        final isActive = ref.watch(
          shownPageLabelProvider.select((label) => label == item.label),
        );
        // A kept-alive page off screen still ticks its animations, and
        // each tick asks for a frame.
        return PageActivityScope(
          isActive: isActive,
          child: TickerMode(
            enabled: isActive,
            child: ExcludeFocus(
              excluding: !isActive,
              child: KeyboardInsetHold(child: child!),
            ),
          ),
        );
      },
      child: keptView,
    );
  }
}

class _HomePageView extends ConsumerStatefulWidget {
  final IndexedWidgetBuilder pageBuilder;
  final List<NavigationItem> navigationItems;

  const _HomePageView({
    required this.pageBuilder,
    required this.navigationItems,
  });

  @override
  ConsumerState createState() => _HomePageViewState();
}

class _HomePageViewState extends ConsumerState<_HomePageView> {
  late PageController _pageController;
  bool _disableAnimations = false;
  final _switching = ValueNotifier(false);

  List<int>? _order;
  int _slide = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _pageIndex);
    ref.listenManual(currentPageLabelProvider, (prev, next) {
      if (prev != next) {
        _toPage(next);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = context.disableAnimations;
    // If the OS setting changes mid-transition, settle on the selected page.
    if (disableAnimations &&
        !_disableAnimations &&
        _pageController.hasClients) {
      final index = _pageIndex;
      if (index != -1) {
        _order = null;
        _pageController.jumpToPage(index);
      }
    }
    _disableAnimations = disableAnimations;
  }

  @override
  void didUpdateWidget(covariant _HomePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(
      _labelsOf(oldWidget.navigationItems),
      _labelsOf(widget.navigationItems),
    )) {
      _order = null;
      _updatePageController();
    }
  }

  static List<PageLabel> _labelsOf(List<NavigationItem> items) => [
    for (final item in items) item.label,
  ];

  int get _pageIndex => _indexOf(ref.read(currentPageLabelProvider));

  int _indexOf(PageLabel pageLabel) {
    final shown = shownPageLabelOf(pageLabel, widget.navigationItems);
    return widget.navigationItems.indexWhere((item) => item.label == shown);
  }

  Future<void> _toPage(
    PageLabel pageLabel, [
    bool ignoreAnimateTo = false,
  ]) async {
    if (!mounted) {
      return;
    }
    final index = _indexOf(pageLabel);
    if (index == -1) {
      return;
    }
    final tabAnimation = ref.read(appSettingProvider).tabAnimation;
    final isMobile = ref.read(isMobileViewProvider);
    final slide = ++_slide;
    final page = _pageController.hasClients
        ? _pageController.page?.round() ?? index
        : index;
    final current = _order?[page] ?? page;
    if (_order != null) {
      setState(() => _order = null);
      _pageController.jumpToPage(current);
    }
    if (!isMobile || ignoreAnimateTo || _disableAnimations) {
      _switching.value = false;
      _pageController.jumpToPage(index);
      return;
    }
    // As TabBarView does, so no page between is built and painted on the way.
    if ((index - current).abs() > 1) {
      final adjacent = index > current ? index - 1 : index + 1;
      setState(() {
        _order = List.generate(widget.navigationItems.length, (item) => item)
          ..[adjacent] = current
          ..[current] = adjacent;
      });
      _pageController.jumpToPage(adjacent);
    }
    final fade = tabAnimation == TabAnimation.fade;
    _switching.value = true;
    await _pageController.animateToPage(
      index,
      duration: fade ? fadeTabDuration : kTabScrollDuration,
      curve: fade ? fadeTabCurve : Curves.easeOut,
    );
    if (!mounted || slide != _slide) {
      return;
    }
    _switching.value = false;
    if (_order != null) {
      setState(() => _order = null);
    }
  }

  void _updatePageController() {
    final pageLabel = ref.read(currentPageLabelProvider);
    _toPage(pageLabel, true);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _switching.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final itemCount = ref.watch(
      currentNavigationItemsStateProvider.select((state) => state.value.length),
    );
    final fade = ref.watch(
      appSettingProvider.select(
        (state) => state.tabAnimation == TabAnimation.fade,
      ),
    );
    return PageView.builder(
      controller: _pageController,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: itemCount,
      findChildIndexCallback: (key) {
        if (key is! ValueKey<PageLabel>) {
          return null;
        }
        final index = widget.navigationItems.indexWhere(
          (item) => item.label == key.value,
        );
        if (index == -1) {
          return null;
        }
        return _order?.indexOf(index) ?? index;
      },
      itemBuilder: (context, index) {
        final page = widget.pageBuilder(context, _order?[index] ?? index);
        return _FadeTabPage(
          key: page.key,
          controller: _pageController,
          switching: _switching,
          position: index,
          enabled: fade,
          child: page,
        );
      },
    );
  }
}

const _restingDelta = 0.001;

/// Cancels the page view's slide so a tab switch cross-fades in place, and
/// wraps every page even when off so switching the setting keeps their state.
/// A page off its resting place is drawn from a snapshot, as a moving route is.
class _FadeTabPage extends StatefulWidget {
  const _FadeTabPage({
    super.key,
    required this.controller,
    required this.switching,
    required this.position,
    required this.enabled,
    required this.child,
  });

  final PageController controller;

  /// While set, the page at rest also draws from its snapshot.
  final ValueListenable<bool> switching;
  final int position;
  final bool enabled;
  final Widget child;

  @override
  State<_FadeTabPage> createState() => _FadeTabPageState();
}

class _FadeTabPageState extends State<_FadeTabPage> {
  final _snapshot = SnapshotController();

  @override
  void dispose() {
    _snapshot.dispose();
    super.dispose();
  }

  // Not controller.page: it clamps to the extent of the last layout, which a
  // page inserted before the current one outgrows before the next layout.
  double get _delta {
    final controller = widget.controller;
    if (!controller.hasClients) {
      return 0;
    }
    final metrics = controller.position;
    if (!metrics.hasContentDimensions || metrics.viewportDimension == 0) {
      return 0;
    }
    final page = metrics.pixels / metrics.viewportDimension;
    return (widget.position - page).clamp(-1.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, widget.switching]),
      builder: (_, child) {
        final offset = _delta;
        _snapshot.allowSnapshotting =
            widget.switching.value || offset.abs() > _restingDelta;
        final delta = widget.enabled ? offset : 0.0;
        return FractionalTranslation(
          translation: Offset(-delta, 0),
          child: Opacity(opacity: 1 - delta.abs(), child: child),
        );
      },
      child: SnapshotWidget(
        controller: _snapshot,
        mode: SnapshotMode.permissive,
        autoresize: true,
        child: LiquidGlassHost(
          enabled: LiquidGlassScope.of(context),
          child: widget.child,
        ),
      ),
    );
  }
}

class HomeBackScopeContainer extends ConsumerWidget {
  final Widget child;

  const HomeBackScopeContainer({super.key, required this.child});

  @override
  Widget build(BuildContext context, ref) {
    return PopGuard(
      onPop: (context) async {
        final pageLabel = ref.read(shownPageLabelProvider);
        final realContext =
            GlobalObjectKey(pageLabel).currentContext ?? context;
        final canPop = Navigator.canPop(realContext);
        if (canPop) {
          Navigator.of(realContext).pop();
        } else if (system.isTV && pageLabel != PageLabel.dashboard) {
          ref
              .read(currentPageLabelProvider.notifier)
              .toPage(PageLabel.dashboard);
        } else {
          await ref.read(systemActionProvider.notifier).handleClose();
        }
        return false;
      },
      child: child,
    );
  }
}
