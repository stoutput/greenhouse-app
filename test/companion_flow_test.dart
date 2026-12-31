import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:greenhouse/companion_navigation.dart';
import 'package:greenhouse/greenhouse_client.dart';
import 'package:greenhouse/ambient_lighting.dart';
import 'package:greenhouse/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'password-manager authentication keeps the login autofill connection',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final client = _FixtureClient();
      addTearDown(client.dispose);
      await tester.pumpWidget(GreenHouseApp(client: client));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search local network'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Garden server'));
      await tester.pumpAndSettle();
      final fields = find.byType(EditableText);
      await tester.showKeyboard(find.byType(TextFormField).first);
      final email = tester.widget<EditableText>(fields.first);
      final password = tester.widget<EditableText>(fields.last);
      expect(email.focusNode.hasFocus, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(email.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/textinput',
        const JSONMethodCodec().encodeMethodCall(
          MethodCall('TextInputClient.updateEditingStateWithTag', [
            0,
            {
              tester.state<EditableTextState>(fields.first).autofillId:
                  const TextEditingValue(text: 'saved@example.test').toJSON(),
              tester.state<EditableTextState>(fields.last).autofillId:
                  const TextEditingValue(text: 'saved-password').toJSON(),
            },
          ]),
        ),
        (_) {},
      );
      await tester.pump();
      expect(email.controller.text, 'saved@example.test');
      expect(password.controller.text, 'saved-password');
    },
  );

  testWidgets('sign-in prompts for and submits an MFA recovery code', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final client = _FixtureClient()
      ..selected = Uri.parse('https://garden.example')
      ..requiresMfa = true;
    addTearDown(client.dispose);
    await tester.pumpWidget(GreenHouseApp(client: client));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'owner@example.test',
    );
    await tester.enterText(find.byType(TextFormField).last, 'example-password');
    await tester.ensureVisible(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    final code = find.widgetWithText(
      TextFormField,
      'Authenticator or recovery code',
    );
    await tester.ensureVisible(code);
    const recoveryCode = '0123456789abcdef01234567';
    await tester.enterText(code, recoveryCode);
    await tester.ensureVisible(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(client.submittedMfaCode, recoveryCode);
    expect(client.identity?.email, 'owner@example.test');
  });

  testWidgets('device lock finishes before saving biometric sign-in', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final validation = Completer<void>();
    final client = _FixtureClient()
      ..selected = Uri.parse('https://garden.example')
      ..deviceLockValidation = validation;
    addTearDown(client.dispose);
    await tester.pumpWidget(GreenHouseApp(client: client));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'owner@example.test',
    );
    await tester.enterText(find.byType(TextFormField).last, 'example-password');
    await tester.ensureVisible(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(client.hasBiometricSession, isFalse);
    validation.complete();
    await tester.pumpAndSettle();

    expect(client.hasBiometricSession, isTrue);
    expect(find.byKey(const ValueKey('growth-trajectory')), findsOneWidget);
  });

  testWidgets(
    'notification actions open native details and trusted repair links',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final client = _FixtureClient()
        ..selected = Uri.parse('https://garden.example')
        ..deviceLockValidation = (Completer<void>()..complete());
      addTearDown(client.dispose);
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final launches = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
        call,
      ) async {
        launches.add(call);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          launcher,
          null,
        ),
      );
      await tester.pumpWidget(GreenHouseApp(client: client));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'owner@example.test',
      );
      await tester.enterText(
        find.byType(TextFormField).last,
        'example-password',
      );
      await tester.ensureVisible(find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Notifications'));
      await tester.pumpAndSettle();
      expect(find.text('Untrusted destination'), findsNothing);
      expect(find.text('Mark as read'), findsOneWidget);
      await tester.tap(find.text('View transaction'));
      await tester.pumpAndSettle();
      expect(client.requests, contains('/transactions/txn-1'));
      expect(find.text('Garden supplies'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Fix account'));
      await tester.tap(find.text('Fix account'));
      await tester.pumpAndSettle();
      expect(launches.single.method, 'launch');
      final url = Uri.parse(launches.single.arguments['url'] as String);
      expect(url.origin, 'https://garden.example');
      expect(url.path, '/accounts');
      expect(url.queryParameters, {'accountId': 'bank 1'});
      await tester.tap(find.text('Open transactions'));
      await tester.pumpAndSettle();
      expect(find.text('Search transactions'), findsOneWidget);
      expect(
        client.requests.where((path) => path.contains('acknowledge')),
        isEmpty,
      );
    },
  );

  testWidgets('a delayed Cards lookup does not override a selected page', (
    tester,
  ) async {
    final identity = HouseholdIdentity.fromJson({
      'id': 'owner-id',
      'email': 'owner@example.test',
      'displayName': 'Garden Owner',
      'householdId': 'household-1',
      'role': 'owner',
    })!;
    SharedPreferences.setMockInitialValues({
      identity.preferenceKey(
        'default_page',
        Uri.parse('https://garden.example'),
      ): '/cards',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final navigationResponse = Completer<Json>();
    final client = _FixtureClient(navigationResponse: navigationResponse);
    addTearDown(client.dispose);
    await tester.pumpWidget(GreenHouseApp(client: client));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search local network'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garden server'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'owner@example.test',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'example-password',
    );
    await tester.ensureVisible(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('growth-trajectory')), findsOneWidget);
    await tester.tap(find.text('Activity').last);
    await tester.pumpAndSettle();
    expect(find.text('Search transactions'), findsOneWidget);
    navigationResponse.complete({
      'pages': [
        {
          'installationId': 'install-1',
          'pageId': 'wallet',
          'title': 'Cards',
          'description': 'Compare card benefits',
          'path': '/plugins/install-1/pages/wallet',
          'icon': 'wallet',
          'version': 2,
          'availability': 'available',
          'requiredCapabilities': [],
          'legacyPaths': ['/cards'],
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('Search transactions'), findsOneWidget);
    expect(
      tester.widget<CompanionLauncher>(find.byType(CompanionLauncher)).selected,
      CompanionPage.activity,
    );
    await tester.tap(find.byTooltip('Show all pages'));
    await tester.pumpAndSettle();
    expect(find.text('Cards'), findsOneWidget);
    final drag = await tester.startGesture(
      tester.getCenter(find.text('Cards')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(
      tester.getCenter(find.byKey(const ValueKey('launcher:overview'))),
    );
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences
          .getStringList(
            identity.preferenceKey('launcher_order', client.origin),
          )
          ?.first,
      '/plugins/install-1/pages/wallet',
    );
    expect(client.requests, contains('/ui/navigation'));
    expect(client.requests, isNot(contains('/cards')));
  });

  testWidgets('connect, sign in and unlink to choose another instance', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'appearance': 'dark'});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(392, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = _FixtureClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(GreenHouseApp(client: client));
    await tester.pumpAndSettle();

    expect(find.text('Search local network'), findsOneWidget);
    await tester.tap(find.text('Search local network'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garden server'));
    await tester.pumpAndSettle();
    expect(client.origin?.host, 'garden.example');

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'owner@example.test',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'example-password',
    );
    await tester.ensureVisible(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(
      tester.testTextInput.log.any(
        (call) =>
            call.method == 'TextInput.finishAutofillContext' &&
            call.arguments == true,
      ),
      isTrue,
    );
    expect(find.text('Set an unlock PIN'), findsOneWidget);
    expect(client.hasBiometricSession, isFalse);
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(client.hasBiometricSession, isTrue);
    expect(find.text('Enable biometrics?'), findsNothing);

    expect(find.byKey(const ValueKey('growth-trajectory')), findsOneWidget);
    await tester.tap(find.byTooltip('Show all pages'));
    await tester.pumpAndSettle();
    expect(find.text('Insights'), findsOneWidget);
    expect(find.text('Cards'), findsNothing);
    await tester.tap(find.text('Overview').last);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == Colors.black,
      ),
      findsOneWidget,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('GreenHouse is locked'), findsNothing);
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('growth-trajectory')), findsOneWidget);
    expect(find.text(r'$12,345.67'), findsOneWidget);
    await tester.tap(find.text('Household'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activity').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overview').last);
    await tester.pumpAndSettle();
    expect(find.text('No widgets on this tab.'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Default page'));
    await tester.tap(find.text('Overview').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activity').last);
    await tester.pumpAndSettle();
    expect(find.byType(AmbientLighting), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString(
        client.identity!.preferenceKey('default_page', client.origin),
      ),
      'activity',
    );
    await tester.ensureVisible(find.text('Default overview tab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Summary').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals').last);
    await tester.pumpAndSettle();
    expect(
      preferences.getString(
        client.identity!.preferenceKey('default_overview_tab', client.origin),
      ),
      'tab:goals',
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final lightingSwitch = find.widgetWithText(
      SwitchListTile,
      'Ambient daylight and moonlight',
    );
    await tester.ensureVisible(lightingSwitch);
    await tester.tap(lightingSwitch);
    await tester.pumpAndSettle();
    expect(find.byType(AmbientLighting), findsNothing);
    expect(
      preferences.getBool(
        client.identity!.preferenceKey('ambient_lighting', client.origin),
      ),
      isFalse,
    );
    await tester.tap(lightingSwitch);
    await tester.pumpAndSettle();
    expect(find.byType(AmbientLighting), findsOneWidget);
    expect(
      preferences.getBool(
        client.identity!.preferenceKey('ambient_lighting', client.origin),
      ),
      isTrue,
    );
    await tester.scrollUntilVisible(
      find.text('Unlink device'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Unlink device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unlink device'));
    await tester.pumpAndSettle();
    expect(find.text('Unlink this device?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Unlink'));
    await tester.pumpAndSettle();

    expect(client.didUnlink, isTrue);
    expect(client.origin, isNull);
    expect(find.text('Search local network'), findsOneWidget);
    expect(find.text(r'$12,345.67'), findsNothing);
    await tester.enterText(find.byType(TextField), 'https://other.example');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(client.origin?.host, 'other.example');
    expect(find.text('Welcome back'), findsOneWidget);
  });
}

class _FixtureClient extends GreenhouseClient {
  _FixtureClient({this.navigationResponse});

  final Completer<Json>? navigationResponse;
  final requests = <String>[];
  Uri? selected;
  bool didUnlink = false;
  bool savedBiometrics = false;
  bool requiresMfa = false;
  String? submittedMfaCode;
  Completer<void>? deviceLockValidation;
  @override
  bool get hasBiometricSession => savedBiometrics;
  @override
  Future<bool> rememberWithBiometrics() async => savedBiometrics = true;
  @override
  Future<bool> checkBiometricEnrollment({required bool lockEnabled}) async =>
      false;
  HouseholdIdentity? selectedIdentity;

  @override
  Uri? get origin => selected;

  @override
  Future<void> initialize() async {}

  @override
  Future<List<DiscoveredGreenhouse>> discover() async => [
    DiscoveredGreenhouse(
      origin: Uri.parse('https://garden.example'),
      name: 'Garden server',
    ),
  ];

  @override
  Future<String> connect(String address) async {
    selected = Uri.parse(address);
    return 'Garden server';
  }

  @override
  HouseholdIdentity? get identity => selectedIdentity;

  @override
  HouseholdPermissions get permissions =>
      identity?.permissions ?? super.permissions;

  @override
  Future<HouseholdIdentity> signIn(
    String email,
    String password, {
    Future<String?> Function(Uri challengeUrl)? verifyChallenge,
    String? mfaCode,
  }) async {
    if (requiresMfa && mfaCode == null) {
      throw const GreenhouseException(
        'Enter an authenticator or recovery code',
        code: 'INTERACTION_REQUIRED',
      );
    }
    submittedMfaCode = mfaCode;
    return selectedIdentity = HouseholdIdentity.fromJson({
      'id': 'owner-id',
      'email': email,
      'displayName': 'Garden Owner',
      'householdId': 'household-1',
      'role': 'owner',
    })!;
  }

  @override
  Future<void> validateSession() async {
    await deviceLockValidation?.future;
  }

  @override
  Future<bool> canUseBiometrics() async => true;

  @override
  Future<bool> hasDeviceLock() async => deviceLockValidation != null;

  @override
  Future<bool> disconnect() async {
    didUnlink = true;
    savedBiometrics = false;
    selected = null;
    selectedIdentity = null;
    return true;
  }

  @override
  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, Object>? query,
  }) async {
    requests.add(path);
    if (path == '/dashboard/layout') {
      return {
        'tabs': [
          {'id': 'house', 'title': 'Household'},
          {'id': 'goals', 'title': 'Goals'},
        ],
      };
    }
    if (path == '/ui/navigation') {
      return navigationResponse?.future ?? {'pages': []};
    }
    if (path == '/notifications') {
      return {
        'unreadCount': 2,
        'items': [
          {
            'id': 'alert-1',
            'title': 'New spending alert',
            'createdAt': '2026-12-11',
            'isPersistent': false,
            'actions': [
              {
                'kind': 'navigate',
                'label': 'View transaction',
                'path': '/transactions/txn-1',
              },
              {
                'kind': 'navigate',
                'label': 'Open transactions',
                'path': '/transactions',
              },
              {
                'kind': 'navigate',
                'label': 'Untrusted destination',
                'path': '//other.example/accounts',
              },
            ],
          },
          {
            'id': 'alert-2',
            'title': 'Connection needs attention',
            'createdAt': '2026-12-11',
            'isPersistent': true,
            'actions': [
              {
                'kind': 'navigate',
                'label': 'Fix account',
                'path': '/accounts?accountId=bank%201',
              },
            ],
          },
        ],
      };
    }
    if (path == '/transactions/txn-1') {
      return {
        'view': {
          'transaction': {
            'id': 'txn-1',
            'description': 'Garden supplies',
            'postedDate': '2026-12-11',
            'amount': {'amount': '-1000', 'currency': 'USD'},
          },
        },
      };
    }
    if (path == '/financial-picture') {
      return {
        'data': {
          'netWorth': {'amount': '1234567', 'currency': 'USD'},
          'history': [
            {
              'month': '2026-08',
              'netWorth': {'amount': '650000', 'currency': 'USD'},
            },
            {
              'month': '2026-09',
              'netWorth': {'amount': '720000', 'currency': 'USD'},
            },
            {
              'month': '2026-10',
              'netWorth': {'amount': '1234567', 'currency': 'USD'},
            },
          ],
        },
      };
    }
    return {};
  }
}
