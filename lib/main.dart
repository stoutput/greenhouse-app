import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'accounts.dart';
import 'ambient_lighting.dart';
import 'app_lock.dart';
import 'companion_navigation.dart';
import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';
import 'onboarding.dart';
import 'overview.dart';
import 'planning.dart';
import 'plugin_pages.dart';
import 'settings.dart';
import 'transactions.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GreenHouseApp());
}

class GreenHouseApp extends StatefulWidget {
  const GreenHouseApp({super.key, this.client});
  final GreenhouseClient? client;

  @override
  State<GreenHouseApp> createState() => _GreenHouseAppState();
}

class _GreenHouseAppState extends State<GreenHouseApp>
    with WidgetsBindingObserver {
  final appLock = AppLock();
  bool locked = false;
  bool setupPin = false;
  bool setupRequiresAuthentication = false;
  bool biometricSetupFailed = false;
  bool checkingEnrollment = false;
  bool resumingSession = false;
  bool checkingBiometrics = false;
  bool wasBackgrounded = false;
  bool foreground = true;
  bool privacyCover = false;
  final navigation = GlobalKey<NavigatorState>();
  final messages = GlobalKey<ScaffoldMessengerState>();
  final notificationRevision = ValueNotifier(0);
  late final GreenhouseClient client;
  ThemeMode mode = ThemeMode.system;
  bool lightingEnabled = true;
  HouseholdIdentity? owner;
  bool ready = false;
  int entryRevision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    client =
        widget.client ??
        GreenhouseClient(
          onUnauthorized: () {
            if (!mounted || owner == null) return;
            endSession();
            notice(
              'Your session has expired or access was revoked. Sign in again.',
            );
          },
          onNotification: () {
            if (!mounted) return;
            notificationRevision.value++;
            if (owner != null) {
              notice('You have a new GreenHouse notification.');
            }
          },
        );
    initialize();
  }

  Future<void> initialize() async {
    await client.initialize();
    await appLock.initialize();
    if (!mounted) return;
    setState(() => ready = true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    notificationRevision.dispose();
    if (widget.client == null) client.dispose();
    super.dispose();
  }

  void notice(String text) {
    messages.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  void endSession() {
    navigation.currentState?.popUntil((route) => route.isFirst);
    unawaited(appLock.useIdentity(null));
    setState(() {
      owner = null;
      mode = ThemeMode.system;
      lightingEnabled = true;
      locked = false;
      setupPin = false;
      biometricSetupFailed = false;
      checkingBiometrics = false;
      checkingEnrollment = false;
      entryRevision++;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final cover = state != AppLifecycleState.resumed && appLock.enabled;
    if (cover != privacyCover) setState(() => privacyCover = cover);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      foreground = false;
    }
    if (state == AppLifecycleState.resumed) {
      foreground = true;
      if (owner != null) unawaited(resumeSession());
    }
    if ((state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) &&
        owner != null &&
        appLock.enabled) {
      wasBackgrounded = true;
      if (setupPin) setupRequiresAuthentication = true;
      if (!locked) setState(() => locked = true);
    } else if (state == AppLifecycleState.resumed && wasBackgrounded) {
      wasBackgrounded = false;
      if (owner != null && appLock.enabled && !locked) {
        setState(() => locked = true);
      }
    }
  }

  @override
  Future<bool> didPopRoute() async => owner != null && locked;

  Future<void> signedIn(HouseholdIdentity value) async {
    final scope = value.preferenceScope(client.origin);
    final appearanceKey = value.preferenceKey('appearance', client.origin);
    await appLock.useIdentity(scope);
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final restoredMode =
        ThemeMode.values
            .where((item) => item.name == prefs.getString(appearanceKey))
            .firstOrNull ??
        ThemeMode.system;
    setState(() {
      owner = value;
      mode = restoredMode;
      lightingEnabled =
          prefs.getBool(
            value.preferenceKey('ambient_lighting', client.origin),
          ) ??
          true;
      setupPin = appLock.enabled && !appLock.hasPin;
      setupRequiresAuthentication = !foreground;
      biometricSetupFailed = false;
      checkingBiometrics = false;
      locked = setupPin || (appLock.enabled && !foreground);
    });
    await enableBiometrics();
  }

  Future<void> enableBiometrics() async {
    // Secure storage can show its own prompt. Wait for the app lock to finish.
    final identity = owner;
    if (identity == null ||
        locked ||
        !foreground ||
        checkingBiometrics ||
        client.hasBiometricSession) {
      return;
    }
    setState(() {
      checkingBiometrics = true;
      biometricSetupFailed = false;
    });
    try {
      final supported = await client.canUseBiometrics();
      if (!mounted || owner != identity) return;
      if (await enforceBiometricEnrollment()) return;
      if (!mounted || owner != identity || locked || !foreground) return;
      final saved = !supported || await client.rememberWithBiometrics();
      if (saved && await enforceBiometricEnrollment()) return;
      if (mounted && owner == identity) {
        setState(() => biometricSetupFailed = !saved);
      }
    } catch (_) {
      if (mounted && owner == identity) {
        setState(() => biometricSetupFailed = true);
      }
    } finally {
      if (mounted && owner == identity) {
        setState(() => checkingBiometrics = false);
      }
    }
  }

  Future<bool> enforceBiometricEnrollment() async {
    final invalidated = await client.checkBiometricEnrollment(
      lockEnabled: appLock.enabled,
    );
    if (invalidated && mounted && !client.isSignedIn) {
      endSession();
      notice('Biometrics changed. Sign in with your password.');
    }
    return invalidated;
  }

  Future<void> resumeSession() async {
    if (owner == null || resumingSession || checkingBiometrics) return;
    resumingSession = true;
    setState(() => checkingEnrollment = true);
    try {
      if (await enforceBiometricEnrollment()) return;
      if (!mounted || owner == null) return;
      if (!locked) {
        await refreshIdentity();
        if (mounted && owner != null) await enableBiometrics();
      }
    } catch (_) {
      // Never expose a protected session when its enrollment cannot be checked.
      await client.signOut();
      if (mounted) {
        endSession();
        notice('Could not verify device security. Sign in with your password.');
      }
    } finally {
      resumingSession = false;
      if (mounted) setState(() => checkingEnrollment = false);
    }
  }

  Future<void> setLockEnabled(bool enabled) async {
    if (enabled && !appLock.hasPin) {
      setState(() {
        setupPin = true;
        setupRequiresAuthentication = !foreground;
        locked = true;
      });
      return;
    }
    await appLock.setEnabled(enabled);
    if (mounted) {
      setState(() {
        if (enabled && !foreground && owner != null) locked = true;
      });
    }
  }

  void changeTheme(ThemeMode value) {
    setState(() => mode = value);
    final key = owner?.preferenceKey('appearance', client.origin);
    if (key != null) {
      unawaited(
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setString(key, value.name),
        ),
      );
    }
  }

  void changeLighting(bool value) {
    setState(() => lightingEnabled = value);
    final key = owner?.preferenceKey('ambient_lighting', client.origin);
    if (key != null) {
      unawaited(
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setBool(key, value),
        ),
      );
    }
  }

  Future<void> refreshIdentity() async {
    final previousOwner = owner;
    try {
      await client.validateSession();
      final identity = client.identity;
      if (!mounted ||
          identity == null ||
          owner != previousOwner ||
          locked ||
          checkingBiometrics) {
        return;
      }
      final oldScope = owner?.preferenceScope(client.origin);
      final newScope = identity.preferenceScope(client.origin);
      ThemeMode nextMode = mode;
      bool nextLighting = lightingEnabled;
      if (oldScope != newScope) {
        await appLock.useIdentity(newScope);
        final prefs = await SharedPreferences.getInstance();
        nextLighting =
            prefs.getBool(
              identity.preferenceKey('ambient_lighting', client.origin),
            ) ??
            true;
        nextMode =
            ThemeMode.values
                .where(
                  (item) =>
                      item.name ==
                      prefs.getString(
                        identity.preferenceKey('appearance', client.origin),
                      ),
                )
                .firstOrNull ??
            ThemeMode.system;
      }
      if (mounted && owner == previousOwner && !locked && !checkingBiometrics) {
        setState(() {
          owner = identity;
          mode = nextMode;
          lightingEnabled = nextLighting;
        });
      }
    } catch (_) {
      // A temporary network error does not end a valid local session.
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'GreenHouse',
    debugShowCheckedModeBanner: false,
    navigatorKey: navigation,
    scaffoldMessengerKey: messages,
    themeMode: mode,
    theme: greenhouseTheme(Brightness.light),
    darkTheme: greenhouseTheme(Brightness.dark),
    builder: (context, child) => AmbientLightingScope(
      enabled: lightingEnabled,
      onChanged: changeLighting,
      child: Stack(
        children: [
          ExcludeSemantics(
            excluding: privacyCover,
            child: ExcludeFocus(
              // A password manager may make the app inactive to authenticate.
              // Keep its autofill connection alive until the credentials return.
              excluding: privacyCover && owner != null,
              child: IgnorePointer(
                ignoring: privacyCover,
                child: Stack(
                  children: [
                    if (child != null)
                      ExcludeSemantics(
                        excluding:
                            locked ||
                            biometricSetupFailed ||
                            checkingBiometrics ||
                            checkingEnrollment,
                        child: ExcludeFocus(
                          excluding:
                              locked ||
                              biometricSetupFailed ||
                              checkingBiometrics ||
                              checkingEnrollment,
                          child: IgnorePointer(
                            ignoring:
                                locked ||
                                biometricSetupFailed ||
                                checkingBiometrics ||
                                checkingEnrollment,
                            child: child,
                          ),
                        ),
                      ),
                    if (owner != null &&
                        lightingEnabled &&
                        !locked &&
                        !biometricSetupFailed &&
                        !checkingBiometrics &&
                        !checkingEnrollment &&
                        !privacyCover)
                      const Positioned.fill(child: AmbientLighting()),
                    if (owner != null && checkingBiometrics)
                      const AuthenticationScreen()
                    else if (owner != null && locked)
                      Overlay(
                        key: ValueKey(setupPin),
                        initialEntries: [
                          OverlayEntry(
                            builder: (_) => LockScreen(
                              lock: appLock,
                              client: client,
                              setup: setupPin,
                              initialUnlockRequired:
                                  setupRequiresAuthentication,
                              onUnlocked: () {
                                if (mounted) {
                                  setState(() {
                                    owner = client.identity ?? owner;
                                    locked = false;
                                    setupPin = false;
                                  });
                                  unawaited(enableBiometrics());
                                }
                              },
                              onSignOut: () async {
                                await client.signOut();
                                try {
                                  await appLock.clearPin();
                                } catch (_) {}
                                if (mounted) endSession();
                              },
                            ),
                          ),
                        ],
                      )
                    else if (owner != null && checkingEnrollment)
                      const AuthenticationScreen()
                    else if (owner != null && biometricSetupFailed)
                      AuthenticationScreen(onUnlock: enableBiometrics),
                  ],
                ),
              ),
            ),
          ),
          if (privacyCover)
            const Positioned.fill(child: ColoredBox(color: Colors.black)),
        ],
      ),
    ),
    home: !ready
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : owner == null
        ? EntryScreen(
            key: ValueKey(entryRevision),
            client: client,
            onSignedIn: signedIn,
          )
        : _ControlCenter(
            key: ValueKey((owner!.preferenceScope(client.origin), owner!.role)),
            client: client,
            owner: owner!,
            mode: mode,
            onTheme: changeTheme,
            appLock: appLock,
            onLockEnabled: setLockEnabled,
            notificationRevision: notificationRevision,
            onSessionEnded: (revoked) async {
              try {
                await appLock.clearPin();
              } catch (_) {}
              if (!mounted) return;
              endSession();
              if (!revoked) {
                notice(
                  'This phone was cleared. Revoke the old session from Known devices if it is still listed.',
                );
              }
            },
          ),
  );
}

class _ControlCenter extends StatefulWidget {
  const _ControlCenter({
    super.key,
    required this.client,
    required this.owner,
    required this.mode,
    required this.onTheme,
    required this.appLock,
    required this.onLockEnabled,
    required this.notificationRevision,
    required this.onSessionEnded,
  });
  final GreenhouseClient client;
  final HouseholdIdentity owner;
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onTheme;
  final AppLock appLock;
  final Future<void> Function(bool) onLockEnabled;
  final ValueListenable<int> notificationRevision;
  final ValueChanged<bool> onSessionEnded;

  @override
  State<_ControlCenter> createState() => _ControlCenterState();
}

class _ControlCenterState extends State<_ControlCenter>
    with WidgetsBindingObserver {
  String defaultOverviewTab = summaryTab;
  String? activeOverviewTab;
  String get overviewPreference =>
      widget.owner.preferenceKey('default_overview_tab', widget.client.origin);

  String page = CompanionPage.overview;
  String defaultPage = CompanionPage.overview;
  String savedDefaultPage = CompanionPage.overview;
  List<PluginPageEntry> pluginPages = const [];
  Map<String, Object> activityQuery = const {};
  List<String> launcherOrder = const [];
  int launcherRevision = 0;
  int navigationRevision = 0;
  int discoveryGeneration = 0;
  Timer? _discoveryTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startDiscoveryTimer();
    unawaited(_restoreNavigation());
  }

  void _startDiscoveryTimer() {
    _discoveryTimer?.cancel();
    _discoveryTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_discover());
    });
  }

  @override
  void dispose() {
    _discoveryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startDiscoveryTimer();
      unawaited(_discover());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _discoveryTimer?.cancel();
      _discoveryTimer = null;
    }
  }

  Future<void> _restoreNavigation() async {
    final initialRevision = navigationRevision;
    final initialLauncherRevision = launcherRevision;
    String? saved;
    List<String>? savedOrder;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(
        () => defaultOverviewTab =
            prefs.getString(overviewPreference) ?? summaryTab,
      );
      saved = prefs.getString(
        widget.owner.preferenceKey('default_page', widget.client.origin),
      );
      savedOrder = prefs.getStringList(
        widget.owner.preferenceKey('launcher_order', widget.client.origin),
      );
    } catch (_) {}
    if (!mounted) return;
    if (savedOrder != null && launcherRevision == initialLauncherRevision) {
      setState(() => launcherOrder = savedOrder!);
    }
    savedDefaultPage = saved ?? CompanionPage.overview;
    if (CompanionPage.isCore(saved) && navigationRevision == initialRevision) {
      setState(() {
        defaultPage = CompanionPage.resolveDefault(
          savedDefaultPage,
          pluginPages: pluginPages,
        );
        page = defaultPage;
      });
    }
    await _discover(initialRevision: initialRevision, initial: true);
  }

  Future<void> _discover({int? initialRevision, bool initial = false}) async {
    final startingRevision = initialRevision ?? navigationRevision;
    final generation = ++discoveryGeneration;
    PluginNavigation? navigation;
    try {
      navigation = await fetchPluginNavigation(widget.client);
    } catch (_) {
      // A failed discovery clears every previously actionable plugin page.
    }
    if (!mounted || generation != discoveryGeneration) return;
    final pages = navigation?.pages ?? const <PluginPageEntry>[];
    final currentEntry = PluginNavigation(pages).byPath(page);
    setState(() {
      pluginPages = pages;
      defaultPage = CompanionPage.resolveDefault(
        savedDefaultPage,
        pluginPages: pages,
      );
      if (navigationRevision != startingRevision) {
        // The member already opened a page while discovery was in flight.
        return;
      }
      if (initial) {
        page = defaultPage;
      } else if (!CompanionPage.isCore(page)) {
        if (currentEntry == null || !currentEntry.available) {
          page = defaultPage;
        }
      }
    });
  }

  void _reorderLauncher(String from, String to) {
    final order = {
      ...launcherOrder,
      ...CompanionPage.corePages,
      for (final plugin in pluginPages) plugin.path,
    }.toList();
    final targetIndex = order.indexOf(to);
    if (targetIndex < 0 || !order.remove(from)) return;
    order.insert(targetIndex, from);
    setState(() {
      launcherRevision++;
      launcherOrder = order;
    });
    final key = widget.owner.preferenceKey(
      'launcher_order',
      widget.client.origin,
    );
    unawaited(_saveLauncherOrder(key, order));
  }

  Future<void> _saveLauncherOrder(String key, List<String> order) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!identical(launcherOrder, order)) return;
      await prefs.setStringList(key, order);
    } catch (_) {
      // Keep the current layout usable when preferences are unavailable.
    }
  }

  void _setDefaultPage(String value) {
    setState(() {
      savedDefaultPage = value;
      defaultPage = CompanionPage.resolveDefault(
        value,
        pluginPages: pluginPages,
      );
    });
    unawaited(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setString(
          widget.owner.preferenceKey('default_page', widget.client.origin),
          value,
        ),
      ),
    );
  }

  void _openPage(String value) {
    final target = CompanionPage.route(value, pluginPages);
    if (target == null) return;
    navigationRevision++;
    setState(() {
      page = target.page;
      activityQuery = target.query;
    });
  }

  bool _pageStillAvailable(PluginPageEntry entry) =>
      mounted &&
      page == entry.path &&
      pluginPages.any(
        (candidate) => candidate.path == entry.path && candidate.available,
      );

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final pluginEntry = PluginNavigation(pluginPages).byPath(page);
    final Widget screen;
    if (pluginEntry != null &&
        pluginEntry.available &&
        !CompanionPage.isCore(page)) {
      screen = PluginPageScreen(
        key: ValueKey('${pluginEntry.path}:$navigationRevision'),
        client: client,
        entry: pluginEntry,
        allowedDestinations: CompanionPage.destinationsFor(pluginPages),
        onNavigate: _openPage,
        isCurrent: () => _pageStillAvailable(pluginEntry),
      );
    } else {
      screen = switch (page) {
        CompanionPage.activity => Activity(
          key: ValueKey(navigationRevision),
          client: client,
          initialQuery: activityQuery,
        ),
        CompanionPage.accounts => Accounts(client: client),
        CompanionPage.plan => Planning(client: client),
        CompanionPage.insights => Insights(client: client),
        _ => Overview(
          selectedTab: activeOverviewTab ?? defaultOverviewTab,
          onTabChanged: (value) => activeOverviewTab = value,
          client: client,
          onActivity: () => _openPage(CompanionPage.activity),
        ),
      };
    }
    return Scaffold(
      appBar: AppBar(
        title: const Brand(),
        actions: [
          IconButton(
            tooltip: 'Notifications',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _Notifications(
                  client: client,
                  revision: widget.notificationRevision,
                  onOpenPage: _openPage,
                ),
              ),
            ),
            icon: const Icon(Icons.notifications_none_rounded),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _SettingsRoute(
                  client: client,
                  owner: widget.owner,
                  mode: widget.mode,
                  onTheme: widget.onTheme,
                  defaultOverviewTab: defaultOverviewTab,
                  onDefaultOverviewTab: (value) async {
                    setState(() => defaultOverviewTab = value);
                    final prefs = await SharedPreferences.getInstance();
                    if (mounted) {
                      await prefs.setString(overviewPreference, value);
                    }
                  },
                  defaultPage: defaultPage,
                  defaultOptions: CompanionPage.defaultOptions(
                    pluginPages: pluginPages,
                  ),
                  onDefaultPage: _setDefaultPage,
                  appLock: widget.appLock,
                  onLockEnabled: widget.onLockEnabled,
                  onSessionEnded: widget.onSessionEnded,
                ),
              ),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: CompanionLauncher(
        selected: page,
        pluginPages: pluginPages,
        order: launcherOrder,
        onReorder: _reorderLauncher,
        onOpen: _openPage,
        child: SafeArea(top: false, bottom: false, child: screen),
      ),
    );
  }
}

class _SettingsRoute extends StatefulWidget {
  const _SettingsRoute({
    required this.client,
    required this.owner,
    required this.mode,
    required this.onTheme,
    required this.defaultOverviewTab,
    required this.onDefaultOverviewTab,
    required this.defaultPage,
    required this.defaultOptions,
    required this.onDefaultPage,
    required this.appLock,
    required this.onLockEnabled,
    required this.onSessionEnded,
  });
  final GreenhouseClient client;
  final HouseholdIdentity owner;
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onTheme;
  final String defaultOverviewTab;
  final ValueChanged<String> onDefaultOverviewTab;
  final String defaultPage;
  final List<(String, String)> defaultOptions;
  final ValueChanged<String> onDefaultPage;
  final AppLock appLock;
  final Future<void> Function(bool) onLockEnabled;
  final ValueChanged<bool> onSessionEnded;

  @override
  State<_SettingsRoute> createState() => _SettingsRouteState();
}

class _SettingsRouteState extends State<_SettingsRoute> {
  late ThemeMode mode = widget.mode;
  late String defaultPage = widget.defaultPage;

  @override
  Widget build(BuildContext context) => CompanionSettings(
    client: widget.client,
    owner: widget.owner,
    appLock: widget.appLock,
    onLockEnabled: widget.onLockEnabled,
    mode: mode,
    onSessionEnded: widget.onSessionEnded,
    defaultPage: defaultPage,
    defaultOverviewTab: widget.defaultOverviewTab,
    onDefaultOverviewTab: widget.onDefaultOverviewTab,
    defaultOptions: widget.defaultOptions,
    onDefaultPage: (value) {
      setState(() => defaultPage = value);
      widget.onDefaultPage(value);
    },
    onTheme: (value) {
      setState(() => mode = value);
      widget.onTheme(value);
    },
  );
}

class _Notifications extends StatefulWidget {
  const _Notifications({
    required this.client,
    required this.revision,
    required this.onOpenPage,
  });
  final GreenhouseClient client;
  final ValueListenable<int> revision;
  final ValueChanged<String> onOpenPage;

  @override
  State<_Notifications> createState() => _NotificationsState();
}

class _NotificationsState extends State<_Notifications> {
  String? acknowledging;

  Future<void> acknowledge(
    Json notification,
    Future<void> Function() reload,
  ) async {
    if (acknowledging != null) return;
    final id = endpoint(notification['id']);
    setState(() => acknowledging = id);
    try {
      await widget.client.request('/alerts/$id/acknowledge', method: 'POST');
      if (mounted) await reload();
    } catch (e) {
      if (mounted) showMessage(context, errorMessage(e));
    } finally {
      if (mounted) setState(() => acknowledging = null);
    }
  }

  bool openingTransaction = false;

  void _openPage(String page) {
    Navigator.of(context).pop();
    widget.onOpenPage(page);
  }

  Future<void> _openTransaction(String id) async {
    if (openingTransaction) return;
    setState(() => openingTransaction = true);
    try {
      final response = await widget.client.request(
        '/transactions/${endpoint(id)}',
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final row = object(response['view']);
      if (object(row['transaction']).isEmpty) {
        showMessage(context, 'This transaction is no longer available.');
        return;
      }
      await openTransaction(context, widget.client, row);
    } catch (error) {
      if (mounted) showMessage(context, errorMessage(error));
    } finally {
      if (mounted) setState(() => openingTransaction = false);
    }
  }

  Future<void> _openWeb(String path, {String? accountId}) async {
    final origin = widget.client.origin;
    if (origin == null) return;
    final url = origin.replace(
      path: path,
      queryParameters: accountId == null ? null : {'accountId': accountId},
    );
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Report an unavailable browser and a failed launch the same way.
    }
    if (mounted) {
      showMessage(context, 'Could not open GreenHouse in your browser.');
    }
  }

  List<(String, VoidCallback?)> _actions(Json item) {
    final actions = <(String, VoidCallback?)>[];
    final canOpenWeb = widget.client.origin != null;
    var hasUpdateAction = false;
    for (final action in objects(item['actions'])) {
      final kind = action['kind'];
      if (kind == 'open_software_update' ||
          kind == 'ignore_software_version' ||
          kind == 'retry_update_check') {
        if (canOpenWeb &&
            !hasUpdateAction &&
            widget.client.permissions.canManageSharedFinances) {
          actions.add(('Open updates in browser', () => _openWeb('/settings')));
          hasUpdateAction = true;
        }
        continue;
      }
      if (kind != 'navigate') continue;
      final raw = label(action['path'], '');
      final title = label(action['label'], '');
      final uri = Uri.tryParse(raw);
      if (title.isEmpty ||
          uri == null ||
          !raw.startsWith('/') ||
          uri.hasAuthority ||
          uri.hasScheme ||
          uri.hasFragment) {
        continue;
      }
      if (!uri.hasQuery) {
        switch (uri.pathSegments) {
          case ['transactions']:
            actions.add((title, () => _openPage(CompanionPage.activity)));
          case ['transactions', final id]
              when id.isNotEmpty &&
                  id != '.' &&
                  id != '..' &&
                  !id.contains('/'):
            actions.add((
              title,
              openingTransaction ? null : () => _openTransaction(id),
            ));
          case ['accounts']:
            actions.add((title, () => _openPage(CompanionPage.accounts)));
          case ['plugins'] || ['settings'] when canOpenWeb:
            actions.add((title, () => _openWeb(uri.path)));
        }
      } else if (uri.path == '/accounts' &&
          uri.queryParametersAll.length == 1) {
        final accountId = uri.queryParametersAll['accountId']?.singleOrNull;
        if (accountId != null && accountId.isNotEmpty) {
          actions.add(
            canOpenWeb && widget.client.permissions.canManageSharedFinances
                ? (title, () => _openWeb('/accounts', accountId: accountId))
                : ('Open Accounts', () => _openPage(CompanionPage.accounts)),
          );
        }
      }
    }
    return actions;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications')),
    body: ValueListenableBuilder<int>(
      valueListenable: widget.revision,
      builder: (context, revision, _) => LoadScreen<Json>(
        key: ValueKey(revision),
        load: () => widget.client.request('/notifications'),
        content: (data, reload) {
          final items = objects(data['items']);
          return [
            Eyebrow('${data['unreadCount'] ?? items.length} unread'),
            const SizedBox(height: 12),
            if (items.isEmpty)
              Panel(
                child: Row(
                  children: [
                    Icon(
                      Icons.notifications_none_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('You’re all caught up.')),
                  ],
                ),
              ),
            for (final item in items) ...[
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          item['isPersistent'] == true
                              ? Icons.info_outline_rounded
                              : Icons.notifications_active_outlined,
                          size: 20,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label(item['title'], 'Notification'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                humanDate(item['createdAt']),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (item['explanation'] != null) ...[
                      const SizedBox(height: 5),
                      Text(label(item['explanation'])),
                    ],
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final (title, run) in _actions(item))
                          FilledButton.tonal(
                            onPressed: run,
                            child: Text(title),
                          ),
                        if (item['isPersistent'] != true &&
                            widget
                                .client
                                .permissions
                                .canAcknowledgeNotifications)
                          TextButton(
                            onPressed: acknowledging == null
                                ? () => acknowledge(item, reload)
                                : null,
                            child: const Text('Mark as read'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),
            ],
          ];
        },
      ),
    ),
  );
}
