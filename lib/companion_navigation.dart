import 'package:flutter/material.dart';

import 'plugin_pages.dart';
import 'transaction_filters.dart';

@immutable
class CompanionRoute {
  const CompanionRoute(this.page, [this.query = const {}]);

  final String page;
  final Map<String, Object> query;
}

abstract final class CompanionPage {
  static const overview = 'overview';
  static const activity = 'activity';
  static const accounts = 'accounts';
  static const plan = 'plan';
  static const insights = 'insights';

  static const corePages = {overview, activity, accounts, plan, insights};

  /// Host-owned compatibility destinations. A dynamic link can only navigate
  /// to a target the app already knows how to show.
  static const destinationAliases = {
    '/': overview,
    'overview': overview,
    'activity': activity,
    'accounts': accounts,
    'plan': plan,
    'insights': insights,
    '/transactions': activity,
    '/budgets': plan,
    '/accounts': accounts,
    '/insights': insights,
  };

  static bool isCore(String? value) => corePages.contains(value);

  static PluginPageEntry? pluginEntry(
    String? value,
    List<PluginPageEntry> pluginPages,
  ) {
    final navigation = PluginNavigation(pluginPages);
    return navigation.byPath(value) ?? navigation.byLegacyPath(value);
  }

  static String resolveDefault(
    String? value, {
    required List<PluginPageEntry> pluginPages,
  }) {
    if (isCore(value)) return value!;
    final entry = pluginEntry(value, pluginPages);
    if (entry != null && entry.available) return entry.path;
    return overview;
  }

  static String restorePage({
    required String? savedPage,
    required String currentPage,
    required List<PluginPageEntry> pluginPages,
    required int startingRevision,
    required int currentRevision,
  }) => startingRevision == currentRevision
      ? resolveDefault(savedPage, pluginPages: pluginPages)
      : currentPage;

  static List<(String, String)> defaultOptions({
    required List<PluginPageEntry> pluginPages,
  }) => [
    (overview, 'Overview'),
    (activity, 'Activity'),
    (accounts, 'Accounts'),
    (plan, 'Plan'),
    (insights, 'Insights'),
    for (final page in pluginPages)
      if (page.available) (page.path, page.title),
  ];

  /// Maps a declared host destination to a companion page, if known.
  static String? destination(String? value) {
    if (value == null) return null;
    return destinationAliases[normalizePluginPath(value)];
  }

  /// Maps known host pages and supported Activity filters to native routes.
  static CompanionRoute? route(
    String? value,
    List<PluginPageEntry> pluginPages,
  ) {
    final raw = value?.trim();
    if (raw == null || raw.isEmpty || raw.contains('..')) return null;
    if (isCore(raw)) return CompanionRoute(raw);
    final navigation = PluginNavigation(pluginPages);
    final plugin = navigation.byPath(raw) ?? navigation.byLegacyPath(raw);
    if (plugin != null && plugin.available) return CompanionRoute(plugin.path);
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.hasScheme || uri.host.isNotEmpty) return null;
    final path = uri.path.startsWith('/') ? uri.path : '/${uri.path}';
    final aliased = destinationAliases[path];
    if (aliased == null) return null;
    if (aliased != activity) return CompanionRoute(aliased);
    return CompanionRoute(
      activity,
      transactionRouteQuery(uri.queryParametersAll),
    );
  }

  static Map<String, String> destinationsFor(List<PluginPageEntry> pages) => {
    ...destinationAliases,
    for (final page in pages)
      if (page.available) page.path: page.path,
  };
}

class CompanionLauncher extends StatefulWidget {
  const CompanionLauncher({
    required this.child,
    required this.selected,
    required this.pluginPages,
    required this.order,
    required this.onReorder,
    required this.onOpen,
    super.key,
  });

  final Widget child;
  final String selected;
  final List<PluginPageEntry> pluginPages;
  final List<String> order;
  final void Function(String from, String to) onReorder;
  final ValueChanged<String> onOpen;

  @override
  State<CompanionLauncher> createState() => _CompanionLauncherState();
}

typedef _Destination = ({
  String id,
  String label,
  IconData icon,
  bool available,
});

class _CompanionLauncherState extends State<CompanionLauncher>
    with SingleTickerProviderStateMixin {
  static const _dockHeight = 90.0;
  static const _core = <_Destination>[
    (
      id: CompanionPage.overview,
      label: 'Overview',
      icon: Icons.space_dashboard_outlined,
      available: true,
    ),
    (
      id: CompanionPage.activity,
      label: 'Activity',
      icon: Icons.receipt_long_outlined,
      available: true,
    ),
    (
      id: CompanionPage.accounts,
      label: 'Accounts',
      icon: Icons.account_balance_wallet_outlined,
      available: true,
    ),
    (
      id: CompanionPage.plan,
      label: 'Plan',
      icon: Icons.pie_chart_outline,
      available: true,
    ),
    (
      id: CompanionPage.insights,
      label: 'Insights',
      icon: Icons.auto_graph_outlined,
      available: true,
    ),
  ];

  late final _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  bool _expanded = false;

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  List<_Destination> get _items {
    final destinations = {
      for (final item in _core) item.id: item,
      for (final page in widget.pluginPages)
        if (!CompanionPage.isCore(page.path))
          page.path: (
            id: page.path,
            label: page.title,
            icon: _iconFor(page.icon),
            available: page.available,
          ),
    };
    return [
      for (final id in {...widget.order, ...destinations.keys})
        ?destinations[id],
    ];
  }

  void _setExpanded(bool expanded) {
    setState(() => _expanded = expanded);
    if (expanded) {
      _slide.animateTo(1, curve: Curves.easeOutCubic);
    } else {
      _slide.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  Widget _tile(_Destination item, {bool feedback = false}) {
    final selected = widget.selected == item.id;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: feedback ? null : ValueKey('launcher:${item.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: item.available && !feedback
            ? () {
                _setExpanded(false);
                widget.onOpen(item.id);
              }
            : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Ink(
              width: 50,
              height: 32,
              decoration: ShapeDecoration(
                color: selected ? colors.primaryContainer : Colors.transparent,
                shape: const StadiumBorder(),
              ),
              child: Icon(
                item.icon,
                size: 22,
                color: !item.available
                    ? colors.onSurface.withValues(alpha: 0.38)
                    : selected
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                item.label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: !item.available
                      ? colors.onSurface.withValues(alpha: 0.38)
                      : selected
                      ? colors.primary
                      : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gridTile(_Destination item) {
    if (!item.available) {
      return Tooltip(
        message: 'Update GreenHouse to open this page.',
        child: _tile(item),
      );
    }
    return DragTarget<String>(
      key: ValueKey(item.id),
      onWillAcceptWithDetails: (details) => details.data != item.id,
      onAcceptWithDetails: (details) => widget.onReorder(details.data, item.id),
      builder: (context, candidates, rejected) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? Colors.transparent
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: LongPressDraggable<String>(
          data: item.id,
          maxSimultaneousDrags: 1,
          feedback: Material(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            elevation: 6,
            child: SizedBox(
              width: 80,
              height: 64,
              child: _tile(item, feedback: true),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: IgnorePointer(child: _tile(item)),
          ),
          child: _tile(item),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final colors = Theme.of(context).colorScheme;
    final items = _items;
    final visibleItems = items.where((item) => item.available).take(4).toList();
    final selectedBeyondDock = items
        .where((item) => item.available)
        .skip(4)
        .any((item) => item.id == widget.selected);
    return LayoutBuilder(
      builder: (context, constraints) {
        final dock = _dockHeight + bottom;
        final expanded = (MediaQuery.sizeOf(context).height / 2).clamp(
          dock,
          constraints.maxHeight.clamp(dock, double.infinity),
        );
        final travel = expanded - dock;
        return PopScope(
          canPop: !_expanded,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _expanded) _setExpanded(false);
          },
          child: AnimatedBuilder(
            animation: _slide,
            child: Padding(
              padding: EdgeInsets.only(bottom: dock),
              child: widget.child,
            ),
            builder: (context, content) {
              final open = _slide.value > 0 || _expanded;
              return Stack(
                fit: StackFit.expand,
                children: [
                  content!,
                  if (open)
                    ModalBarrier(
                      color: Colors.black.withValues(
                        alpha: 0.32 * _slide.value,
                      ),
                      onDismiss: () => _setExpanded(false),
                      semanticsLabel: 'Close navigation menu',
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: dock + travel * _slide.value,
                    child: Material(
                      color: colors.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(22),
                        ),
                        side: BorderSide(color: colors.outlineVariant),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (details) {
                          if (travel > 0) {
                            _slide.value -= details.primaryDelta! / travel;
                          }
                        },
                        onVerticalDragEnd: (details) {
                          final velocity = details.primaryVelocity ?? 0;
                          final threshold = _expanded ? 0.84 : 0.16;
                          _setExpanded(
                            velocity.abs() > 300
                                ? velocity < 0
                                : _slide.value >= threshold,
                          );
                        },
                        onVerticalDragCancel: () => _setExpanded(_expanded),
                        child: Padding(
                          padding: EdgeInsets.only(bottom: bottom),
                          child: Column(
                            children: [
                              SizedBox(
                                width: double.infinity,
                                height: 26,
                                child: InkWell(
                                  onTap: () => _setExpanded(!_expanded),
                                  child: Tooltip(
                                    message: _expanded
                                        ? 'Hide pages'
                                        : 'Show all pages',
                                    child: Center(
                                      child: Container(
                                        width: 34,
                                        height: 4,
                                        decoration: BoxDecoration(
                                          color: selectedBeyondDock
                                              ? colors.primary
                                              : colors.outline,
                                          borderRadius: BorderRadius.circular(
                                            2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: open
                                    ? GridView.builder(
                                        padding: const EdgeInsets.fromLTRB(
                                          8,
                                          0,
                                          8,
                                          8,
                                        ),
                                        gridDelegate:
                                            const SliverGridDelegateWithMaxCrossAxisExtent(
                                              maxCrossAxisExtent: 110,
                                              mainAxisExtent: 68,
                                            ),
                                        itemCount: items.length,
                                        itemBuilder: (context, index) =>
                                            _gridTile(items[index]),
                                      )
                                    : Row(
                                        children: [
                                          for (final item in visibleItems)
                                            Expanded(child: _tile(item)),
                                        ],
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

IconData _iconFor(String token) => switch (token) {
  'wallet' || 'credit-card' => Icons.credit_card_outlined,
  'chart' || 'insights' => Icons.insights_outlined,
  'book' || 'list' => Icons.menu_book_outlined,
  'settings' => Icons.tune,
  'home' => Icons.home_outlined,
  _ => Icons.extension_outlined,
};
