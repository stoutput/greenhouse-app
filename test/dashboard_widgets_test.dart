import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greenhouse/greenhouse_client.dart';
import 'package:greenhouse/dashboard_widgets.dart';
import 'package:greenhouse/overview.dart';

void main() {
  testWidgets(
    'Overview displays server placements and keeps the widget library hidden',
    (tester) async {
      final client = _DashboardClient();
      addTearDown(client.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Overview(client: client, onActivity: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Shared household note'), findsNothing);
      await tester.tap(find.text('Dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('Shared household note'), findsOneWidget);
      expect(find.text('Only in the library'), findsNothing);
      expect(client.requests, contains('/dashboard/layout'));
    },
  );

  testWidgets('places native cards once with their saved dashboard neighbors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(480, 1650));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = _DashboardClient();
    addTearDown(client.dispose);
    client.layout['widgets'] = [
      {'widgetId': 'net-worth', 'title': 'Growth Trajectory', 'position': 0},
      {
        'widgetId': 'custom:composition',
        'title': 'Household Notes',
        'position': 1,
        'composition': {
          'components': [
            {'kind': 'text', 'text': 'Household note'},
          ],
        },
      },
      {'widgetId': 'month-summary', 'title': 'This Month', 'position': 2},
      {
        'widgetId': 'custom:composition',
        'title': 'Duplicate Growth',
        'position': 3,
        'composition': {
          'components': [
            {'kind': 'template', 'templateId': 'net-worth'},
          ],
        },
      },
      {
        'widgetId': 'month-summary',
        'title': 'Last 30 Days',
        'position': 4,
        'config': {'range': 'last-30-days'},
      },
      {
        'widgetId': 'recent-transactions',
        'title': 'Household Activity',
        'tabId': 'food',
        'position': 5,
      },
      {
        'widgetId': 'custom:composition',
        'title': 'Activity and Notes',
        'tabId': 'food',
        'position': 6,
        'composition': {
          'components': [
            {'kind': 'template', 'templateId': 'recent-transactions'},
            {'kind': 'text', 'text': 'Activity notes'},
          ],
        },
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Overview(client: client, onActivity: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cash flow'), findsOneWidget);
    await tester.drag(find.byType(TabBarView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('growth-trajectory')), findsOneWidget);
    expect(find.text('Duplicate Growth'), findsNothing);
    expect(find.text('Cash flow'), findsNothing);
    expect(find.text('Recent activity'), findsNothing);
    expect(find.text('Custom widgets'), findsNothing);
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Activity notes'), findsNothing);
    for (final (before, after) in [
      ('Growth Trajectory', 'Household Notes'),
      ('Household Notes', 'This Month'),
      ('This Month', 'Last 30 Days'),
    ]) {
      expect(
        tester.getTopLeft(find.text(before)).dy,
        lessThan(tester.getTopLeft(find.text(after)).dy),
      );
    }
    await tester.tap(find.text('Food'));
    await tester.pumpAndSettle();
    expect(find.text('Household Activity'), findsOneWidget);
    expect(find.text('Activity notes'), findsOneWidget);
    expect(find.text('Growth Trajectory'), findsNothing);
  });

  testWidgets(
    'uses a saved filter and shows an isolated retry for series data',
    (tester) async {
      final client = _DashboardClient()..failSeries = true;
      addTearDown(client.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: savedDashboardWidgets(
                layout: client.layout,
                client: client,
                now: DateTime(2026, 11, 28),
                renderTemplate: (_) => null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Food spending'), findsOneWidget);
      expect(find.text('Could not retrieve widget data.'), findsNWidgets(2));
      expect(find.text('Shared household note'), findsOneWidget);

      expect(client.seriesBodies.single, {
        'query': {
          'accountIds': ['account-a', 'account-b'],
          'expensesOnly': true,
          'from': '2026-09-01',
          'to': '2026-11-28',
        },
        'x': 'category',
        'gridY': 'none',
      });
      client.failSeries = false;
      await tester.tap(find.text('Try again').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(client.seriesBodies, hasLength(2));
      expect(find.text(r'$42.12'), findsWidgets);
      expect(find.bySemanticsLabel('bar chart'), findsOneWidget);
    },
  );
  testWidgets('Sankey uses series points and supports tap and held drag', (
    tester,
  ) async {
    final client = _DashboardClient();
    addTearDown(client.dispose);
    final layout = <String, dynamic>{
      'widgets': [
        {
          'widgetId': 'custom:composition',
          'title': 'Flow',
          'composition': {
            'filterId': 'system:all',
            'range': 'month',
            'x': 'category',
            'gridY': 'account',
            'y': 'amount',
            'components': [
              {'kind': 'sankey', 'includeDataTable': false},
            ],
          },
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: savedDashboardWidgets(
              layout: layout,
              client: client,
              now: DateTime(2026, 11, 28),
              renderTemplate: (_) => null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chart = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'sankey chart',
    );
    expect(chart, findsOneWidget);
    await tester.tap(chart);
    await tester.pump();
    expect(find.textContaining('Food · Checking ·'), findsOneWidget);
    final gesture = await tester.startGesture(tester.getCenter(chart));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(find.textContaining('Food · Checking ·'), findsOneWidget);
    await gesture.up();
  });

  testWidgets('recurring calendar reads dashboard view model items', (
    tester,
  ) async {
    final client = _DashboardClient();
    addTearDown(client.dispose);
    final layout = <String, dynamic>{
      'widgets': [
        {
          'widgetId': 'recurring-calendar',
          'title': 'Recurring Calendar',
          'config': {'showBankHolidays': true},
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: savedDashboardWidgets(
              layout: layout,
              client: client,
              now: DateTime(2026, 11, 28),
              renderTemplate: (_) => null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(client.requests, contains('/dashboard'));
    await tester.tap(find.text('30').first);
    await tester.pumpAndSettle();
    expect(find.text('Example payment'), findsOneWidget);
    expect(find.text('Expected'), findsOneWidget);
    expect(find.text('Pending series'), findsNothing);
    await tester.tap(find.text('27').first);
    await tester.pumpAndSettle();
    expect(find.text('Pending fact'), findsOneWidget);
    await tester.tap(find.text('15').first);
    await tester.pumpAndSettle();
    expect(find.text('Historical deposit'), findsOneWidget);
    await tester.tap(find.text('26 •'));
    await tester.pumpAndSettle();
    expect(find.text('Thanksgiving Day'), findsOneWidget);
  });
  testWidgets(
    'renders server calendar entries and honors the deposit setting',
    (tester) async {
      final client = _DashboardClient()..hasCalendarApi = true;
      addTearDown(client.dispose);

      Future<void> showCalendar({required bool showDeposits}) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                children: savedDashboardWidgets(
                  layout: {
                    'widgets': [
                      {
                        'widgetId': 'recurring-calendar',
                        'title': 'Recurring Calendar',
                        'config': {'showDeposits': showDeposits},
                      },
                    ],
                  },
                  client: client,
                  now: DateTime(2026, 11, 28),
                  renderTemplate: (_) => null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await showCalendar(showDeposits: true);
      expect(client.calendarQueries, [
        {'from': '2026-11-01', 'to': '2026-11-30'},
      ]);
      expect(client.requests, isNot(contains('/dashboard')));
      expect(client.requests, isNot(contains('/transactions')));
      await tester.tap(find.text('29').first);
      await tester.pumpAndSettle();
      expect(find.text('Employer payroll'), findsOneWidget);
      expect(find.text('Expected deposit'), findsOneWidget);
      expect(find.text(r'$2,500.00'), findsOneWidget);
      expect(find.text('Studio Music'), findsOneWidget);

      await showCalendar(showDeposits: false);
      await tester.tap(find.text('29').first);
      await tester.pumpAndSettle();
      expect(find.text('Employer payroll'), findsNothing);
      expect(find.text('Studio Music'), findsOneWidget);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(client.calendarQueries.last, {
        'from': '2026-12-01',
        'to': '2026-12-31',
      });
    },
  );
  testWidgets('loads standalone and composed recurring transaction lists', (
    tester,
  ) async {
    final client = _DashboardClient()..hasCalendarApi = true;
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: savedDashboardWidgets(
              layout: {
                'widgets': [
                  {
                    'widgetId': 'recurring-transactions',
                    'title': 'Recurring Transactions',
                  },
                  {
                    'widgetId': 'custom:recurring',
                    'title': 'Recurring expenses',
                    'composition': {
                      'components': [
                        {
                          'kind': 'template',
                          'templateId': 'recurring-transactions',
                          'templateConfig': {'showDeposits': false},
                        },
                      ],
                    },
                  },
                ],
              },
              client: client,
              now: DateTime(2026, 11, 28),
              renderTemplate: (_) => null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Recurring Transactions'), findsOneWidget);
    expect(find.text('Recurring expenses'), findsOneWidget);
    expect(find.text('Studio Music'), findsNWidgets(2));
    expect(find.text('Monthly expense · Next Nov 29'), findsNWidgets(2));
    expect(find.text('Employer payroll'), findsOneWidget);
    expect(find.text('Recurring deposit · Next Nov 29'), findsOneWidget);
    expect(client.calendarQueries, hasLength(1));
    await tester.tap(find.text('Employer payroll'));
    await tester.pumpAndSettle();
    expect(client.activityQueries.last?['recurringTransactionId'], 'deposit');
  });
}

class _DashboardClient extends GreenhouseClient {
  bool failSeries = false;
  final requests = <String>[];
  final seriesBodies = <Json>[];
  bool hasCalendarApi = false;
  final calendarQueries = <Map<String, Object>?>[];
  final activityQueries = <Map<String, Object>?>[];
  final layout = <String, dynamic>{
    'tabs': [
      {'id': 'food', 'title': 'Food'},
    ],
    'customFilters': [
      {
        'id': 'food-filter',
        'name': 'Food filter',
        'query': {
          'accountIds': ['account-a', 'account-b'],
          'expensesOnly': true,
        },
      },
    ],
    'savedWidgets': [
      {'title': 'Only in the library'},
    ],
    'widgets': [
      {
        'id': 'chart',
        'widgetId': 'custom:composition',
        'title': 'Food spending',
        'tabId': 'food',
        'position': 2,
        'composition': {
          'filterId': 'food-filter',
          'range': '3-months',
          'x': 'category',
          'gridY': 'none',
          'y': 'amount',
          'components': [
            {'kind': 'bar'},
            {'kind': 'value'},
          ],
        },
      },
      {
        'id': 'note',
        'widgetId': 'custom:composition',
        'title': 'Notes',
        'position': 1,
        'composition': {
          'components': [
            {'kind': 'text', 'text': 'Shared household note'},
          ],
        },
      },
    ],
  };

  @override
  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, Object>? query,
  }) async {
    requests.add(path);
    if (path == '/transactions') activityQueries.add(query);
    if (path == '/insights') {
      return {
        'insights': {
          'recurringPayments': [
            {
              'merchant': 'Studio Music',
              'cadence': 'monthly',
              'nextExpectedDate': '2026-11-29',
              'latestAmount': {'amount': '1299', 'currency': 'USD'},
              'evidenceTransactionIds': ['music'],
            },
          ],
        },
      };
    }
    if (path == '/insights/recurring-calendar') {
      if (!hasCalendarApi) {
        throw const GreenhouseException('Not found', statusCode: 404);
      }
      calendarQueries.add(query);
      return {
        'items': [
          {
            'seriesId': 'music',
            'date': '2026-11-29',
            'merchant': 'Studio Music',
            'amount': {'amount': '-1299', 'currency': 'USD'},
            'transactionId': 'music',
            'direction': 'outgoing',
            'status': 'expected',
          },
          {
            'seriesId': 'deposit:payroll',
            'date': '2026-11-29',
            'merchant': 'Employer payroll',
            'amount': {'amount': '250000', 'currency': 'USD'},
            'transactionId': 'deposit',
            'direction': 'incoming',
            'status': 'expected',
          },
        ],
      };
    }
    if (path == '/dashboard/layout') return layout;
    if (path == '/transactions' && query?['recurrence'] == 'recurring') {
      return {
        'items': [
          {
            'recurrence': 'recurring',
            'recurringSeriesId': 'pending-series',
            'transaction': {
              'id': 'pending-fact',
              'date': '2026-11-27',
              'merchantName': 'Pending fact',
              'status': 'pending',
              'amount': {'amount': '-1000', 'currency': 'USD'},
            },
          },
          {
            'transaction': {
              'id': 'deposit',
              'date': '2026-11-15',
              'merchantName': 'Historical deposit',
              'status': 'posted',
              'amount': {'amount': '25000', 'currency': 'USD'},
            },
          },
        ],
        'nextCursor': null,
      };
    }
    if (path == '/dashboard') {
      return {
        'widgets': [
          {
            'widgetId': 'recurring-calendar',
            'data': {
              'items': [
                {
                  'merchant': 'Example payment',
                  'nextExpectedDate': '2026-11-30',
                  'latestAmount': {'amount': '4212', 'currency': 'USD'},
                },
                {
                  'id': 'pending-series',
                  'merchant': 'Pending series',
                  'nextExpectedDate': '2026-11-30',
                  'latestAmount': {'amount': '1000', 'currency': 'USD'},
                },
              ],
            },
          },
        ],
      };
    }
    if (path == '/dashboard/series') {
      expect(method, 'POST');
      seriesBodies.add(body!);
      if (failSeries) {
        throw const GreenhouseException('Could not retrieve widget data.');
      }
      const total = {'amount': '4212', 'currency': 'USD'};
      return {
        'total': total,
        'points': [
          {'key': 'Food', 'group': 'Checking', 'amount': total, 'count': 2},
        ],
      };
    }
    return {};
  }
}
