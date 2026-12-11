import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greenhouse/accounts.dart';
import 'package:greenhouse/greenhouse_client.dart';
import 'package:greenhouse/planning.dart';

void main() {
  testWidgets(
    'the institution scroll thumb stays visible when more fit offscreen',
    (tester) async {
      final client = _Client()..extraInstitution = true;
      addTearDown(client.dispose);
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Accounts(client: client)),
        ),
      );
      await tester.pumpAndSettle();

      final scrollbar = find.byType(RawScrollbar);
      final paint = find.descendant(
        of: scrollbar,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.foregroundPainter is ScrollbarPainter,
        ),
      );
      final painter =
          tester.widget<CustomPaint>(paint).foregroundPainter!
              as ScrollbarPainter;
      final bounds = tester.getRect(scrollbar);
      expect(
        painter.hitTestOnlyThumbInteractive(
          Offset(5, bounds.height - 2),
          PointerDeviceKind.mouse,
        ),
        isTrue,
      );
      expect(find.text('Third bank').hitTestable(), findsNothing);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(-140, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Third bank').hitTestable(), findsOneWidget);
      expect(
        painter.hitTestOnlyThumbInteractive(
          Offset(bounds.width - 5, bounds.height - 2),
          PointerDeviceKind.mouse,
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'selecting an institution shows its accounts, sync time, and action',
    (tester) async {
      final client = _Client();
      addTearDown(client.dispose);
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Accounts(client: client)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Checking'), findsOneWidget);
      expect(find.text('Savings'), findsNothing);
      expect(find.text('Up to date'), findsOneWidget);
      expect(find.textContaining('Last synced'), findsOneWidget);
      expect(find.text('Sync now'), findsOneWidget);
      await tester.tap(find.text('Second bank'));
      await tester.pumpAndSettle();
      expect(find.text('Checking'), findsNothing);
      expect(find.text('Savings'), findsOneWidget);
      expect(find.text('Reconnect needed'), findsOneWidget);
      expect(find.text('Reconnect in browser'), findsOneWidget);
      expect(find.text('Sync now'), findsNothing);
      expect(find.text('Your bank needs a new sign-in.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'budget edits save the chosen month with the existing group settings',
    (tester) async {
      final client = _Client();
      addTearDown(client.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Planning(client: client)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Manage budget'), 200);
      await tester.tap(find.text('Manage budget'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Adjust budget'));
      await tester.tap(find.text('Adjust budget'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Allowance'),
        '125.50',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final saved = client.saved!;
      expect(saved['expectedRevision'], 3);
      expect(saved['month'], isNotNull);
      expect(
        (saved['groups'] as List).single,
        containsPair('amountMinor', '12550'),
      );
      expect(
        (saved['groups'] as List).single,
        containsPair('categoryIds', ['food']),
      );
    },
  );
  testWidgets('move allowance writes a month override', (tester) async {
    final client = _Client()..twoGroups = true;
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Planning(client: client)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Manage budget'), 200);
    await tester.tap(find.text('Manage budget'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Move allowance'));
    await tester.tap(find.text('Move allowance'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '25.00');
    await tester.tap(find.widgetWithText(FilledButton, 'Move allowance'));
    await tester.pumpAndSettle();
    final groups = client.saved!['groups'] as List;
    expect(groups[0]['amountMinor'], '7500');
    expect(groups[1]['amountMinor'], '7500');
    expect(client.saved!['month'], isNotNull);
    expect(client.saved!['expectedRevision'], 3);
  });

  testWidgets('creates a budget with an assigned category', (tester) async {
    final client = _Client();
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Planning(client: client)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Manage budget'), 200);
    await tester.tap(find.text('Manage budget'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Build a budget'));
    await tester.tap(find.text('Build a budget'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Budget name'),
      'New budget',
    );
    await tester.tap(find.text('Add group'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Group name'),
      'Food',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Allowance'),
      '20.00',
    );
    await tester.ensureVisible(find.text('Categories (0)'));
    await tester.tap(find.text('Categories (0)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(client.saved!['name'], 'New budget');
    expect(
      (client.saved!['groups'] as List).single,
      containsPair('categoryIds', ['food']),
    );
    expect(
      (client.saved!['groups'] as List).single,
      containsPair('amountMinor', '2000'),
    );
    expect(client.saved!.containsKey('expectedRevision'), isFalse);
  });
}

class _Client extends GreenhouseClient {
  bool extraInstitution = false;
  Json? saved;
  bool twoGroups = false;
  final _owner = HouseholdIdentity.fromJson({
    'id': 'owner',
    'email': 'owner@example.test',
    'displayName': 'Owner',
    'householdId': 'household',
    'role': 'owner',
  })!;
  @override
  HouseholdIdentity? get identity => _owner;
  @override
  HouseholdPermissions get permissions => _owner.permissions;
  @override
  Uri? get origin => Uri.parse('https://garden.example');
  @override
  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, Object>? query,
  }) async {
    if (method == 'PUT' || method == 'POST') {
      saved = body;
      return {};
    }
    if (path == '/categories') {
      return {
        'data': [
          {
            'id': 'food',
            'name': 'Groceries',
            'kind': 'expense',
            'isArchived': false,
          },
        ],
      };
    }
    if (path == '/accounts') {
      return {
        'items': [
          {
            'account': {'id': 'a', 'displayName': 'Checking'},
            'balances': [],
          },
          {
            'account': {'id': 'b', 'displayName': 'Savings'},
            'balances': [],
          },
        ],
      };
    }
    if (path == '/connections') {
      return {
        'items': [
          {
            'id': 'one',
            'institutionName': 'First bank',
            'health': 'healthy',
            'lastSuccessfulSyncAt': '2026-12-08T15:30:00Z',
            'accountIds': ['a'],
          },
          {
            'id': 'two',
            'institutionName': 'Second bank',
            'health': 'needs_auth',
            'lastErrorMessage': 'Your bank needs a new sign-in.',
            'accountIds': ['b'],
          },
          if (extraInstitution)
            {
              'id': 'three',
              'institutionName': 'Third bank',
              'health': 'healthy',
              'accountIds': <String>[],
            },
        ],
      };
    }
    if (path == '/budget-plans') {
      return {
        'items': [
          {
            'id': 'plan',
            'name': 'Household',
            'startMonth': '2020-01',
            'revision': 3,
            'incomeMinor': '500000',
            'groups': [
              {
                'id': 'food',
                'name': 'Food',
                'kind': 'everyday',
                'amountMinor': '10000',
                'categoryIds': ['food'],
                'rollover': 'balance',
              },
              if (twoGroups)
                {
                  'id': 'other',
                  'name': 'Other',
                  'kind': 'everyday',
                  'amountMinor': '5000',
                  'categoryIds': <String>[],
                  'rollover': 'none',
                },
            ],
            'overrides': [],
          },
        ],
      };
    }
    if (path.startsWith('/budget-plans/plan/months/')) {
      return {
        'data': {
          'everydayRemaining': {'amount': '10000', 'currency': 'USD'},
          'rows': twoGroups
              ? [
                  {
                    'group': {
                      'id': 'food',
                      'name': 'Food',
                      'kind': 'everyday',
                      'categoryIds': <String>[],
                    },
                  },
                  {
                    'group': {
                      'id': 'other',
                      'name': 'Other',
                      'kind': 'everyday',
                      'categoryIds': <String>[],
                    },
                  },
                ]
              : [],
        },
      };
    }
    return {};
  }
}
