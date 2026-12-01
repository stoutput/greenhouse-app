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
      await tester.scrollUntilVisible(
        find.text('Shared household note'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Shared household note'), findsOneWidget);
      expect(find.text('Only in the library'), findsNothing);
      expect(client.requests, contains('/dashboard/layout'));
    },
  );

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
}

class _DashboardClient extends GreenhouseClient {
  bool failSeries = false;
  final requests = <String>[];
  final seriesBodies = <Json>[];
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
    if (path == '/dashboard/layout') return layout;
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
          {'key': 'Food', 'amount': total, 'count': 2},
        ],
      };
    }
    return {};
  }
}
