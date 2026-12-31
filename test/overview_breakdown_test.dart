import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greenhouse/finance_widgets.dart';
import 'package:greenhouse/greenhouse_client.dart';
import 'package:greenhouse/greenhouse_theme.dart';
import 'package:greenhouse/overview.dart';
import 'package:greenhouse/segmented_bar.dart';
import 'package:greenhouse/transactions.dart';
import 'package:intl/intl.dart';

void main() {
  testWidgets('shows tabs, totals, and categorized account drilldowns', (
    tester,
  ) async {
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    expect(find.text('Assets'), findsOneWidget);
    expect(find.text('Liabilities'), findsOneWidget);
    expect(find.text(r'$1,000.00'), findsWidgets);
    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();
    expect(find.text('Checking'), findsOneWidget);
    expect(find.text('Savings'), findsOneWidget);
    expect(find.text('Investments'), findsOneWidget);
    expect(find.text('Other assets'), findsOneWidget);
    expect(find.text('Loans'), findsNothing);
    expect(find.text('Credit cards'), findsNothing);
    expect(client.requests, isNot(contains('/accounts')));

    await tester.tap(find.text('Investments'));
    await tester.pumpAndSettle();
    expect(client.requests, contains('/accounts'));
    expect(find.text('Brokerage'), findsOneWidget);
    expect(find.text(r'$975.00'), findsOneWidget);
    expect(find.text(r'$500.00'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Liabilities'));
    await tester.pumpAndSettle();
    expect(find.text('Loans'), findsOneWidget);
    expect(find.text('Credit cards'), findsOneWidget);
    expect(find.text('Checking'), findsNothing);

    await tester.tap(find.text('Loans'));
    await tester.pumpAndSettle();
    expect(find.text('Garden Loan'), findsOneWidget);
    expect(find.text(r'-$2,500.00'), findsOneWidget);
    expect(find.text('Closed loan'), findsNothing);
    expect(find.text('Garden Bank · ••4321'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garden Loan'));
    await tester.pumpAndSettle();
    expect(find.text('Account activity'), findsOneWidget);
    expect(find.text('Search transactions'), findsOneWidget);
    expect(client.transactionQueries.last['accountIds'], 'loan-1');
  });

  testWidgets('swipes between balances without resizing the chart or card', (
    tester,
  ) async {
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('growth-trajectory'));
    final chart = find.byType(TrendChart);
    final cardSize = tester.getSize(card);
    final chartSize = tester.getSize(chart);
    final assets = tester.getTopLeft(find.text('Assets')).dx;
    final liabilities = tester.getTopLeft(find.text('Liabilities')).dx;
    expect(liabilities - assets, greaterThan(cardSize.width / 2));
    expect(find.text('NET WORTH'), findsOneWidget);
    await tester.drag(chart, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('NET BALANCE'), findsOneWidget);
    expect(find.text(r'$300.00'), findsWidgets);
    expect(find.text('Loans'), findsOneWidget);
    expect(tester.getSize(card), cardSize);
    expect(tester.getSize(chart), chartSize);
    final liabilitiesPoints = tester.widget<TrendChart>(chart).points;
    expect(liabilitiesPoints.last.value, 30000);
    await tester.drag(chart, const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(find.text('NET WORTH'), findsOneWidget);
    await tester.drag(chart, const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(find.text('NET BALANCE'), findsOneWidget);
    expect(find.text(r'$1,000.00'), findsWidgets);
    expect(find.text('Checking'), findsOneWidget);
    expect(tester.getSize(card), cardSize);
    expect(tester.getSize(chart), chartSize);
    final assetsPoints = tester.widget<TrendChart>(chart).points;
    expect(assetsPoints.last.value, 195000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holding and dragging the balance bar inspects each segment', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SegmentedBar(
                segments: [
                  BalanceSegment(
                    id: 'in',
                    label: 'Assets',
                    value: BigInt.one,
                    amount: r'$1.00',
                  ),
                  BalanceSegment(
                    id: 'out',
                    label: 'Liabilities',
                    value: BigInt.one,
                    amount: r'$1.00',
                  ),
                ],
                onSelect: (_) =>
                    fail('Inspection must preserve the current view'),
              ),
              const SizedBox(height: 1000),
            ],
          ),
        ),
      ),
    );
    final bar = tester.getRect(find.byType(SegmentedBar));
    final drag = await tester.startGesture(bar.topLeft + const Offset(24, 22));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(r'Assets · $1.00'), findsOneWidget);
    await drag.moveTo(bar.topRight + const Offset(-24, 22));
    await tester.pump();
    expect(find.text(r'Liabilities · $1.00'), findsOneWidget);
    await drag.up();
    await tester.pump();
    expect(find.text(r'Liabilities · $1.00'), findsOneWidget);

    final marker = find.byKey(const ValueKey('chart-value-marker'));
    final tooltip = tester.getRect(find.text(r'Liabilities · $1.00'));
    expect(tooltip.left, greaterThanOrEqualTo(bar.left));
    expect(tooltip.right, lessThanOrEqualTo(bar.right));
    await tester.drag(marker, const Offset(-250, 0));
    await tester.pump();
    expect(find.text(r'Assets · $1.00'), findsOneWidget);

    await tester.drag(marker, const Offset(0, -120));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.pixels, greaterThan(0));
  });

  testWidgets('cash flow identifies the month, directions and posted net', (
    tester,
  ) async {
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Net cash flow'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.text(DateFormat.yMMMM().format(DateTime.now())),
      findsOneWidget,
    );
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('Expenses'), findsOneWidget);
    expect(find.text('Posted spending'), findsNothing);
    expect(find.text('Net cash flow'), findsOneWidget);
    final net = find.text(r'+$4,000.00');
    expect(net, findsOneWidget);
    expect(
      tester.widget<Text>(net).style?.color,
      greenhouseTheme(Brightness.light).colorScheme.primary,
    );
    expect(find.byIcon(Icons.south_east_rounded), findsOneWidget);
    expect(find.byIcon(Icons.north_east_rounded), findsOneWidget);
  });

  testWidgets('cash flow shows negative and zero net amounts', (tester) async {
    for (final (income, expenses, expected, negative) in [
      ('100000', '150000', r'-$500.00', true),
      ('100000', '100000', r'$0.00', false),
    ]) {
      final client = _MockClient(
        summary: {'income': _usd(income), 'postedSpending': _usd(expenses)},
      );
      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Net cash flow'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final net = find.text(expected);
      expect(net, findsOneWidget);
      final colors = greenhouseTheme(Brightness.light).colorScheme;
      expect(
        tester.widget<Text>(net).style?.color,
        negative ? colors.error : colors.onSurface,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      client.dispose();
    }
  });

  testWidgets('balance panels slide and honor reduced motion', (tester) async {
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(TrendChart), const Offset(-180, 0));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey('combined')), findsOneWidget);
    expect(find.byKey(const ValueKey('liabilities')), findsOneWidget);
    final during = tester
        .getTopLeft(find.byKey(const ValueKey('liabilities')))
        .dx;
    await tester.pumpAndSettle();
    expect(
      during,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('liabilities'))).dx,
      ),
    );
    expect(find.byKey(const ValueKey('combined')), findsNothing);

    await tester.pumpWidget(
      _app(
        client,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(TrendChart), const Offset(180, 0));
    final switcher = tester.widget<AnimatedSwitcher>(
      find.descendant(
        of: find.byKey(const ValueKey('growth-trajectory')),
        matching: find.byType(AnimatedSwitcher),
      ),
    );
    expect(switcher.duration, Duration.zero);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('combined')), findsOneWidget);
    expect(find.byKey(const ValueKey('liabilities')), findsNothing);
  });

  testWidgets('cash flow does not invent a net when income is unknown', (
    tester,
  ) async {
    final client = _MockClient(
      summary: {
        'income': null,
        'postedSpending': _usd('100000'),
        'pendingForecast': _usd('5000'),
        'incomeUnavailableReason': 'No posted income',
      },
    );
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Pending expenses'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Net cash flow'), findsNothing);
    expect(find.text('Pending expenses'), findsOneWidget);
    expect(find.text(r'$50.00'), findsOneWidget);
    expect(find.text('No posted income'), findsOneWidget);
  });

  testWidgets('incoming transactions use the downward-right arrow', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransactionTile(
            row: {
              'transaction': {'amount': _usd('123'), 'date': '2026-01-01'},
            },
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.south_east_rounded), findsOneWidget);
    expect(find.byIcon(Icons.south_west_rounded), findsNothing);
  });

  testWidgets('latest unknown balance never falls back to an older value', (
    tester,
  ) async {
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Checking'));
    await tester.pumpAndSettle();
    expect(find.text('Everyday checking'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.text('Unavailable'),
      ),
      findsOneWidget,
    );
    expect(find.text(r'$123.45'), findsNothing);
    await tester.tap(find.text('Checking'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Investments'));
    await tester.pumpAndSettle();
    expect(find.text(r'$975.00'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.text('Unavailable'),
      ),
      findsNWidgets(2),
    );
    expect(find.text(r'$500.00'), findsNothing);
  });

  testWidgets('unknownBalanceTypes suppresses the investment fallback', (
    tester,
  ) async {
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Investments'));
    await tester.pumpAndSettle();
    final wire = find.widgetWithText(ListTile, 'Wire brokerage');
    expect(wire, findsOneWidget);
    expect(
      find.descendant(of: wire, matching: find.text('Unavailable')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: wire, matching: find.text(r'$500.00')),
      findsNothing,
    );
  });

  testWidgets('keeps the summary when an older server has no breakdown', (
    tester,
  ) async {
    final client = _MockClient(
      picture: {
        'netWorth': _usd('70000'),
        'cash': _usd('40000'),
        'investments': _usd('30000'),
        'debt': _usd('0'),
        'history': [
          {'month': '2026-09', 'netWorth': _usd('65000')},
          {'month': '2026-10', 'netWorth': _usd('70000')},
        ],
      },
    );
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    expect(find.text('Cash'), findsOneWidget);
    expect(find.text('Investments'), findsOneWidget);
    expect(find.text('Debt'), findsOneWidget);
    expect(find.text('Assets'), findsNothing);
    expect(find.text('Liabilities'), findsNothing);
    expect(client.requests, isNot(contains('/accounts')));
  });

  testWidgets('daily history preserves gaps and uses plotted dates', (
    tester,
  ) async {
    final client = _MockClient(
      picture: {
        ..._defaultPicture,
        'dailyHistory': [
          {'date': '2026-10-01', 'netWorth': _usd('65000')},
          {'date': '2026-10-02', 'netWorth': null},
          {'date': '2026-10-03', 'netWorth': _usd('70000')},
        ],
      },
    );
    addTearDown(client.dispose);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    final chart = tester.widget<TrendChart>(find.byType(TrendChart));
    expect(chart.points, hasLength(3));
    expect(chart.points[1].value, isNull);
    expect(find.text('Oct 1, 2026'), findsOneWidget);
    expect(find.text('Oct 3, 2026'), findsOneWidget);
  });

  testWidgets('fits a narrow screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _MockClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(
      _app(
        client,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('growth-trajectory')), findsOneWidget);
    expect(find.text('Assets'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Widget _app(
  GreenhouseClient client, {
  Widget Function(BuildContext context, Widget child)? builder,
}) => MaterialApp(
  theme: greenhouseTheme(Brightness.light),
  builder: builder == null
      ? null
      : (context, child) => builder(context, child ?? const SizedBox.shrink()),
  home: Scaffold(
    body: Overview(client: client, onActivity: () {}),
  ),
);

Json _usd(String amount) => {'amount': amount, 'currency': 'USD'};

Json _point(
  String date,
  String? amount, {
  String currency = 'USD',
  bool estimated = false,
}) => {
  'date': date,
  'total': amount == null ? null : {'amount': amount, 'currency': currency},
  if (estimated) 'estimated': true,
};

Json _account(
  String id,
  String name,
  String kind,
  List<Json> balances, {
  bool closed = false,
  String connection = 'Garden Bank',
  List<String>? unknownBalanceTypes,
}) => {
  'account': {
    'id': id,
    'displayName': name,
    'kind': kind,
    'currency': 'USD',
    'mask': '4321',
    'isClosed': closed,
  },
  'kind': kind,
  'balances': balances,
  'connectionName': connection,
  'unknownBalanceTypes': ?unknownBalanceTypes,
};

Json _balance(
  String type,
  String? amount,
  String observedAt, {
  String currency = 'USD',
}) => {
  'balanceType': type,
  'amount': amount == null ? null : {'amount': amount, 'currency': currency},
  'observedAt': observedAt,
};

class _MockClient extends GreenhouseClient {
  _MockClient({Json? picture, List<Json>? accounts, Json? summary})
    : picture = picture ?? _defaultPicture,
      accounts = accounts ?? _defaultAccounts,
      summary =
          summary ??
          {'income': _usd('500000'), 'postedSpending': _usd('100000')};

  final Json picture;
  final Json summary;
  final List<Json> accounts;
  final requests = <String>[];
  final transactionQueries = <Map<String, Object>>[];

  @override
  Uri? get origin => Uri.parse('https://garden.test');

  @override
  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    Map<String, Object>? query,
  }) async {
    requests.add(path);
    if (path == '/financial-picture') {
      return {
        'data': picture,
        'freshness': {'asOf': '2026-11-01T12:00:00.000Z'},
      };
    }
    if (path.startsWith('/months/')) {
      return {'data': summary};
    }
    if (path == '/transactions') {
      transactionQueries.add({...?query});
      return {'items': <Json>[]};
    }
    if (path == '/accounts') return {'items': accounts};
    return <String, dynamic>{};
  }
}

final _defaultPicture = <String, dynamic>{
  'netWorth': _usd('70000'),
  'cash': _usd('100000'),
  'investments': _usd('95000'),
  'debt': _usd('30000'),
  'history': [
    {'month': '2026-09', 'netWorth': _usd('65000')},
    {'month': '2026-10', 'netWorth': _usd('70000')},
  ],
  'breakdown': {
    'assets': _usd('100000'),
    'liabilities': _usd('30000'),
    'categories': [
      {
        'id': 'checking',
        'label': 'Checking',
        'side': 'assets',
        'total': _usd('40000'),
        'accountIds': ['checking-1'],
        'history': [
          _point('2026-10-01', '30000'),
          _point('2026-10-02', '40000'),
        ],
      },
      {
        'id': 'savings',
        'label': 'Savings',
        'side': 'assets',
        'total': _usd('60000'),
        'accountIds': ['savings-1'],
        'history': [
          _point('2026-10-01', '55000', currency: 'EUR', estimated: true),
          _point('2026-10-02', null),
          _point('2026-10-03', '60000', currency: 'EUR'),
        ],
      },
      {
        'id': 'investments',
        'label': 'Investments',
        'side': 'assets',
        'total': _usd('95000'),
        'accountIds': ['invest-1', 'invest-unknown', 'invest-wire'],
        'history': [
          _point('2026-10-01', '90000'),
          _point('2026-10-02', '95000'),
        ],
      },
      {
        'id': 'other-assets',
        'label': 'Other assets',
        'side': 'assets',
        'total': null,
        'accountIds': ['other-1'],
        'history': [_point('2026-10-01', null)],
      },
      {
        'id': 'loans',
        'label': 'Loans',
        'side': 'liabilities',
        'total': _usd('25000'),
        'accountIds': ['loan-1', 'loan-closed'],
        'history': [_point('2026-10-01', '25000')],
      },
      {
        'id': 'credit-cards',
        'label': 'Credit cards',
        'side': 'liabilities',
        'total': _usd('5000'),
        'accountIds': ['card-1'],
        'history': [_point('2026-10-01', '4500'), _point('2026-10-02', '5000')],
      },
    ],
  },
};

final _defaultAccounts = <Json>[
  _account('checking-1', 'Everyday checking', 'depository', [
    _balance('current', '12345', '2026-10-01T12:00:00.000Z'),
    _balance('current', null, '2026-10-03T12:00:00.000Z'),
  ]),
  _account('savings-1', 'Rainy day savings', 'depository', [
    _balance('current', '60000', '2026-10-02T12:00:00.000Z', currency: 'EUR'),
  ]),
  _account('invest-1', 'Brokerage', 'investment', [
    _balance('current', '50000', '2026-10-02T12:00:00.000Z'),
    _balance('investment-value', '90000', '2026-10-01T12:00:00.000Z'),
    _balance('investment-value', '97500', '2026-10-03T12:00:00.000Z'),
  ]),
  _account('invest-unknown', 'Unknown brokerage', 'investment', [
    _balance('investment-value', null, '2026-10-03T12:00:00.000Z'),
    _balance('current', '50000', '2026-10-02T12:00:00.000Z'),
  ]),
  _account(
    'invest-wire',
    'Wire brokerage',
    'investment',
    [_balance('current', '50000', '2026-10-03T12:00:00.000Z')],
    unknownBalanceTypes: ['investment-value'],
  ),
  _account('loan-1', 'Garden Loan', 'loan', [
    _balance('current', '-250000', '2026-10-02T12:00:00.000Z'),
  ]),
  _account('loan-closed', 'Closed loan', 'loan', [
    _balance('current', '-1000', '2026-10-02T12:00:00.000Z'),
  ], closed: true),
  _account('card-1', 'Garden Card', 'credit-card', [
    _balance('current', '-5000', '2026-10-02T12:00:00.000Z'),
  ]),
];
