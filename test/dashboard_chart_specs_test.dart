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
      final client = _ChartClient(kind);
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
      if (kind == 'sankey') {
        for (final label in ['Checking', 'Food']) {
          expect(
            find.descendant(of: chart, matching: find.text(label)),
            findsOneWidget,
          );
        }
      }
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
      final marker = find.byKey(const ValueKey('chart-value-marker'));
      expect(marker, findsOneWidget);
      if (kind == 'sankey') {
        double y(String name) => tester
            .getCenter(find.descendant(of: chart, matching: find.text(name)))
            .dy;
        expect(y('Travel'), lessThan(y('Food')));
        expect(y('Auto'), greaterThan(y('Food')));
        expect(y('Checking'), closeTo(y('Food'), 0.5));
        final tooltip = find.byKey(const ValueKey('chart-value-tooltip'));
        final start = tester.getCenter(marker).dx;
        final drag = await tester.startGesture(tester.getCenter(tooltip));
        await drag.moveBy(const Offset(100, 0));
        await drag.moveBy(const Offset(50, 0));
        await tester.pump();
        expect(tester.getCenter(marker).dx, greaterThan(start));
        await drag.up();
      }
      if (kind == 'scatter') {
        final selectedPosition = tester.getRect(marker);
        await tester.drag(marker, const Offset(-60, 0));
        await tester.pump();
        expect(tester.getRect(marker), selectedPosition);
        expect(find.textContaining('Food · Checking ·'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}

class _ChartClient extends GreenhouseClient {
  _ChartClient(this.kind);
  final String kind;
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
        if (kind == 'sankey')
          'flowNodes': [
            {'side': 'source', 'key': 'Checking'},
            for (final key in ['Travel', 'Food', 'Auto'])
              {'side': 'target', 'key': key},
          ],
        'points': [
          if (kind == 'sankey')
            for (final key in ['Auto', 'Travel'])
              {'key': key, 'group': 'Checking', 'amount': amount, 'count': 2},
          {'key': 'Food', 'group': 'Checking', 'amount': amount, 'count': 2},
        ],
      };
    }
    return {};
  }
}
