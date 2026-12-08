import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greenhouse/dashboard_widgets.dart';
import 'package:greenhouse/greenhouse_client.dart';

void main() {
  for (final kind in [
    'scatter',
    'radar',
    'radial-bar',
    'treemap',
    'funnel',
    'sunburst',
    'heatmap',
    'sankey',
  ]) {
    testWidgets('$kind renders selectable chart marks', (tester) async {
      final client = _ChartClient();
      addTearDown(client.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: savedDashboardWidgets(
                layout: {
                  'widgets': [
                    {
                      'widgetId': 'custom:chart',
                      'title': 'Example',
                      'composition': {
                        'filterId': 'system:all',
                        'range': 'month',
                        'x': 'category',
                        'gridY': 'account',
                        'y': 'amount',
                        'components': [
                          {'kind': kind, 'includeDataTable': false},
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
      final chart = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == '${kind.replaceAll('-', ' ')} chart',
      );
      expect(chart, findsOneWidget);
      final bounds = tester.getRect(chart);
      final point = switch (kind) {
        'scatter' => Offset(bounds.right - 8, bounds.top + 8),
        'radar' => Offset(bounds.center.dx, bounds.top + 5),
        'radial-bar' ||
        'sunburst' => Offset(bounds.center.dx + 25, bounds.top + 64),
        _ => Offset(bounds.center.dx, bounds.top + 64),
      };
      await tester.tapAt(point);
      await tester.pump();
      expect(find.textContaining('Food · Checking ·'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

class _ChartClient extends GreenhouseClient {
  @override
  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, Object>? query,
  }) async {
    if (path == '/dashboard/series') {
      const amount = {'amount': '4200', 'currency': 'USD'};
      return {
        'total': amount,
        'count': 2,
        'points': [
          {'key': 'Food', 'group': 'Checking', 'amount': amount, 'count': 2},
        ],
      };
    }
    return {};
  }
}
