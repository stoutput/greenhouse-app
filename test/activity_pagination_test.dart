import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greenhouse/companion_navigation.dart';
import 'package:greenhouse/greenhouse_client.dart';
import 'package:greenhouse/transactions.dart';

void main() {
  testWidgets('prefetches once and retries the failed cursor in place', (
    tester,
  ) async {
    final client = _ActivityClient();
    addTearDown(client.dispose);
    final first = Completer<Json>();
    final next = Completer<Json>();
    client.responses.addAll([first, next]);
    await tester.pumpWidget(_app(client));
    first.complete({
      'items': [for (var i = 1; i <= 15; i++) _transaction(i)],
      'nextCursor': 'page-2',
    });
    await tester.pumpAndSettle();
    expect(client.queries, hasLength(1));
    expect(find.text('NOV 27'), findsOneWidget);
    expect(find.textContaining('Nov 27 ·'), findsNothing);
    expect(find.text('Load more'), findsNothing);

    final scrollable = find.byType(Scrollable).first;
    await tester.drag(scrollable, const Offset(0, -530));
    await tester.pump(const Duration(milliseconds: 300));
    expect(client.queries.last['cursor'], 'page-2');
    await tester.drag(scrollable, const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 300));
    expect(client.queries, hasLength(2));

    next.completeError(const GreenhouseException('Connection lost.'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Try again').hitTestable(),
      300,
      scrollable: scrollable,
    );
    final retry = Completer<Json>();
    client.responses.add(retry);
    await tester.tap(find.text('Try again'));
    retry.complete({
      'items': [_transaction(16)],
      'nextCursor': null,
    });
    await tester.pumpAndSettle();
    expect(client.queries.last['cursor'], 'page-2');
    await tester.scrollUntilVisible(
      find.text('Merchant 16'),
      200,
      scrollable: scrollable,
    );
    expect(find.text('Merchant 15'), findsOneWidget);
    expect(client.queries, hasLength(3));
  });

  testWidgets('a new search discards a late page from the old search', (
    tester,
  ) async {
    final client = _ActivityClient();
    addTearDown(client.dispose);
    final first = Completer<Json>();
    final next = Completer<Json>();
    final searched = Completer<Json>();
    client.responses.addAll([first, next, searched]);
    await tester.pumpWidget(_app(client));
    first.complete({
      'items': [_transaction(1)],
      'nextCursor': 'page-2',
    });
    await tester.pump();
    await tester.pump();
    expect(client.queries.last['cursor'], 'page-2');

    await tester.enterText(find.byType(TextField), 'Merchant 3');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    searched.complete({
      'items': [_transaction(3)],
    });
    next.complete({
      'items': [_transaction(2)],
    });
    await tester.pumpAndSettle();

    expect(client.queries.last, {'search': 'Merchant 3', 'limit': '40'});
    expect(find.text('Merchant 1'), findsNothing);
    expect(find.text('Merchant 2'), findsNothing);
    expect(find.text('Merchant 3'), findsWidgets);
  });

  testWidgets('applies multiple account and category selections', (
    tester,
  ) async {
    final client = _ActivityClient();
    addTearDown(client.dispose);
    final first = Completer<Json>()..complete({'items': []});
    final filtered = Completer<Json>()..complete({'items': []});
    client.responses.addAll([first, filtered]);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filters and sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Checking'));
    await tester.tap(find.text('Savings'));
    await tester.scrollUntilVisible(
      find.text('Groceries'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Groceries'));
    await tester.tap(find.text('Apply filters'));
    await tester.pumpAndSettle();

    expect(find.text('2'), findsOneWidget);
    expect(client.queries.last, {
      'limit': '40',
      'accountIds': ['checking', 'savings'],
      'categoryIds': ['groceries'],
    });
  });

  test('converts a web Activity deep link to backend query parameters', () {
    final route = CompanionPage.route(
      '/transactions?accountIds=a&accountIds=b&categoryIds=c&statuses=posted'
      '&statuses=pending&review=reviewed&recurrence=recurring'
      '&recurringTransactionId=txn&direction=outgoing&expensesOnly=true'
      '&accountName=Checking&categoryName=Food&from=2025-01-01&to=2025-02-01'
      '&minAmount=-123.45&maxAmount=.03&sortBy=amount&sortDirection=asc'
      '&q=ice+cream&cursor=ignored',
      [],
    );
    expect(route?.query, {
      'accountIds': ['a', 'b'],
      'categoryIds': 'c',
      'statuses': ['posted', 'pending'],
      'reviewStates': ['reviewed'],
      'recurrence': 'recurring',
      'recurringTransactionId': 'txn',
      'direction': 'outgoing',
      'expensesOnly': 'true',
      'accountName': 'Checking',
      'categoryName': 'Food',
      'from': '2025-01-01',
      'to': '2025-02-01',
      'minAmountMinor': '-12345',
      'maxAmountMinor': '3',
      'sortBy': 'amount',
      'sortDirection': 'asc',
      'search': 'ice cream',
    });
  });
}

Widget _app(GreenhouseClient client) => MaterialApp(
  home: Scaffold(body: Activity(client: client)),
);

Json _transaction(int index) => {
  'transaction': {
    'id': 'tx-$index',
    'merchantName': 'Merchant $index',
    'amount': {'amount': '-1000', 'currency': 'USD'},
    'date': '2026-11-27',
  },
};

class _ActivityClient extends GreenhouseClient {
  final responses = <Completer<Json>>[];
  final queries = <Map<String, Object>>[];

  @override
  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, Object>? query,
  }) async {
    if (path == '/accounts') {
      return {
        'items': [
          {
            'account': {'id': 'checking', 'displayName': 'Checking'},
          },
          {
            'account': {'id': 'savings', 'displayName': 'Savings'},
          },
        ],
      };
    }
    if (path == '/categories') {
      return {
        'data': [
          {'id': 'groceries', 'name': 'Groceries'},
        ],
      };
    }
    queries.add({...?query});
    return responses.removeAt(0).future;
  }
}
