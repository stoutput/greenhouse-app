import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'chart_cursor.dart';
import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';
import 'transactions.dart';

part 'dashboard_chart_shapes.dart';

const _systemFilters = <String, Json>{
  'system:all': {},
  'system:expenses': {'expensesOnly': true},
  'system:income': {'direction': 'incoming', 'status': 'posted'},
  'system:review': {'reviewState': 'needs_review'},
};

Json _dateBounds(Json settings, DateTime now, {String defaultRange = 'all'}) {
  final range = label(settings['range'], defaultRange);
  final start = switch (range) {
    '1-week' => DateTime(now.year, now.month, now.day - 6),
    'month' => DateTime(now.year, now.month),
    '3-months' => DateTime(now.year, now.month - 2),
    '6-months' => DateTime(now.year, now.month - 5),
    '12-months' => DateTime(now.year, now.month - 11),
    'ytd' => DateTime(now.year),
    _ => null,
  };
  if (range == 'all') return {};
  if (range == 'custom') {
    return {
      for (final key in ['from', 'to'])
        if (label(settings[key], '').isNotEmpty) key: settings[key],
    };
  }
  return {if (start != null) 'from': isoDay(start), 'to': isoDay(now)};
}

List<Widget> savedDashboardWidgets({
  required Json layout,
  required GreenhouseClient client,
  required DateTime now,
  required Widget? Function(Json definition) renderTemplate,
}) {
  const defaultIds = {'net-worth', 'month-summary', 'recent-transactions'};
  final widgets =
      objects(layout['widgets']).where((widget) {
        final id = label(widget['widgetId'], '');
        return defaultIds.contains(id) ||
            widget['composition'] is Json ||
            widget['pluginId'] != null ||
            id.startsWith('custom:') ||
            id == 'account-balances' ||
            id == 'recurring-transactions' ||
            id == 'recurring-calendar';
      }).toList()..sort(
        (left, right) => (left['position'] as int? ?? 0).compareTo(
          right['position'] as int? ?? 0,
        ),
      );
  Iterable<Object?> nativeTemplates(Json widget) sync* {
    final composition = object(widget['composition']);
    if (composition.isEmpty) {
      yield widget['widgetId'];
    } else {
      for (final component in objects(composition['components'])) {
        if (component['kind'] == 'template') yield component['templateId'];
      }
    }
  }

  final seenStandalone = <(Object, bool)>{};
  final unique = <Json>[];
  for (final widget in widgets) {
    final equivalents = nativeTemplates(widget).where(defaultIds.contains);
    if (widget['unavailable'] != true) {
      final components = objects(object(widget['composition'])['components']);
      final standalone = components.length <= 1
          ? equivalents.firstOrNull
          : null;
      if (standalone != null) {
        final config = object(
          components.firstOrNull?['templateConfig'] ?? widget['config'],
        );
        final last30Days =
            standalone == 'month-summary' && config['range'] == 'last-30-days';
        if (!seenStandalone.add((standalone, last30Days))) continue;
      }
    }
    unique.add(widget);
  }

  Widget card(Json widget) => _SavedWidget(
    key: ObjectKey(widget),
    client: client,
    definition: widget,
    customFilters: objects(layout['customFilters']),
    now: now,
    renderTemplate: renderTemplate,
  );
  return widgets.isEmpty
      ? [const Center(child: Text('No widgets on this tab.'))]
      : unique.map(card).toList();
}

class _SavedWidget extends StatelessWidget {
  const _SavedWidget({
    required this.client,
    required this.definition,
    required this.customFilters,
    required this.now,
    required this.renderTemplate,
    super.key,
  });

  final GreenhouseClient client;
  final Json definition;
  final List<Json> customFilters;
  final DateTime now;
  final Widget? Function(Json) renderTemplate;

  Widget component(
    Json spec,
    Json composition,
    _WidgetData source,
    Json? query,
  ) {
    final kind = label(spec['kind'], '');
    if (kind == 'text') return Text(label(spec['text'], ''));
    if (kind == 'template') {
      final template = <String, dynamic>{
        ...definition,
        'widgetId': spec['templateId'],
        'title': '',
        'config': {
          ...object(spec['templateConfig'] ?? definition['config']),
          'includeDataTable': spec['includeDataTable'] != false,
        },
        if (spec['templateConfig'] != null) 'filters': <String, dynamic>{},
      };
      if (renderTemplate(template) case final native?) return native;
      if (recurringTemplate(template, source) case final recurring?) {
        return recurring;
      }
      return _WidgetContent(
        load: () => source.legacy(template),
        content: _Visualization.new,
      );
    }
    return _WidgetContent(
      load: () => source.component(spec, composition, query),
      content: _Visualization.new,
    );
  }

  Widget? recurringTemplate(Json template, _WidgetData source) {
    final config = object(template['config']);
    final showDeposits = config['showDeposits'] != false;
    return switch (template['widgetId']) {
      'recurring-calendar' => _RecurringCalendar(
        client: client,
        now: now,
        showDeposits: showDeposits,
        showBankHolidays: config['showBankHolidays'] == true,
      ),
      'recurring-transactions' => _RecurringTransactions(
        client: client,
        load: () => source.recurringTransactions(showDeposits: showDeposits),
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final source = _WidgetData(client, now);
    final composition = object(definition['composition']);
    final filterId = composition['filterId'];
    final filter =
        _systemFilters[filterId] ??
        customFilters
            .where((entry) => entry['id'] == filterId)
            .map((entry) => object(entry['query']))
            .firstOrNull;
    final query = filter == null
        ? null
        : <String, dynamic>{...filter, ..._dateBounds(composition, now)};
    final specs = objects(composition['components']);
    if (composition.isEmpty && definition['unavailable'] != true) {
      if (renderTemplate(definition) case final native?) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: native,
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (label(definition['title'], '').isNotEmpty) ...[
              Text(
                label(definition['title']),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
            ],
            if (definition['unavailable'] == true)
              const Text('This widget is currently unavailable.')
            else if (composition.isEmpty)
              recurringTemplate(definition, source) ??
                  _WidgetContent(
                    load: () => source.legacy(definition),
                    content: _Visualization.new,
                  )
            else if (specs.isEmpty)
              const Text('This widget has no components.')
            else
              for (final spec in specs) ...[
                if (label(spec['label'], '').isNotEmpty &&
                    spec['label'] != definition['title'])
                  Text(
                    spec['label'] as String,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                component(spec, composition, source, query),
                if (spec != specs.last) const Divider(height: 24),
              ],
          ],
        ),
      ),
    );
  }
}

typedef _Datum = ({String key, String group, Object? value});

class _WidgetValues {
  const _WidgetValues(
    this.kind, {
    this.rows = const [],
    this.seriesPoints = const [],
    this.flowNodes = const [],
    this.showBankHolidays = false,
    this.total,
    this.hasOtherCurrencies = false,
    this.color,
    this.seriesColors = const {},
    this.xLabel = '',
    this.yLabel = '',
    this.includeDataTable = true,
    this.valueAppearance = const {},
    this.plant = const {},
  });

  final String kind;
  final List<_Datum> rows;
  final List<Json> seriesPoints;
  final List<({bool source, String key})> flowNodes;
  final bool showBankHolidays;
  final Object? total;
  final bool hasOtherCurrencies;
  final Color? color;
  final Map<String, Color> seriesColors;
  final String xLabel;
  final String yLabel;
  final bool includeDataTable;
  final Json valueAppearance;
  final Json plant;
}

List<String> _ids(Object? value) =>
    value is List ? value.whereType<String>().toList() : [];

Color? _color(Object? value) {
  if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    return null;
  }
  return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
}

class _WidgetData {
  _WidgetData(this.client, this.now);
  final GreenhouseClient client;
  final DateTime now;
  final _requests = <String, Future<Json>>{};

  Future<Json> cached(String key, Future<Json> Function() request) =>
      _requests.putIfAbsent(key, () async {
        try {
          return await request();
        } catch (_) {
          _requests.remove(key);
          rethrow;
        }
      });

  Future<Json> get(String path) => cached(path, () => client.request(path));

  Future<List<_RecurringSchedule>> recurringTransactions({
    required bool showDeposits,
  }) async {
    final today = isoDay(now);
    final results = await Future.wait([
      cached(
        'recurring-insights:$today',
        () => client.request(
          '/insights',
          query: {'from': '0001-01-01', 'to': today},
        ),
      ),
      if (showDeposits) upcomingRecurringEntries(),
    ]);

    final insights = object(results.first['insights']);
    final schedules = [
      for (final payment in objects(insights['recurringPayments']))
        if (payment['nextExpectedDate'] case final String date)
          (
            merchant: label(payment['merchant'], 'Recurring expense'),
            date: date,
            schedule: '${_cadenceLabel(payment['cadence'])} expense',
            amount: payment['latestAmount'],
            transactionId: _ids(payment['evidenceTransactionIds']).lastOrNull,
          ),
    ];
    if (showDeposits) {
      final upcoming =
          objects(results.last['items'])
              .where(
                (entry) =>
                    entry['direction'] == 'incoming' &&
                    entry['status'] == 'expected',
              )
              .toList()
            ..sort((a, b) => label(a['date']).compareTo(label(b['date'])));
      final seen = <String>{};
      for (final entry in upcoming) {
        if (entry['seriesId'] case final String id when seen.add(id)) {
          schedules.add((
            merchant: label(entry['merchant'], 'Recurring deposit'),
            date: label(entry['date']),
            schedule: 'Recurring deposit',
            amount: entry['amount'],
            transactionId: entry['transactionId'] is String
                ? entry['transactionId'] as String
                : null,
          ));
        }
      }
    }
    return schedules..sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate == 0 ? a.merchant.compareTo(b.merchant) : byDate;
    });
  }

  Future<Json> upcomingRecurringEntries() async {
    final today = isoDay(now);
    try {
      return await cached(
        'recurring-upcoming:$today',
        () => client.request(
          '/insights/recurring-calendar',
          query: {
            'from': today,
            'to': isoDay(DateTime(now.year, now.month, now.day + 365)),
          },
        ),
      );
    } on GreenhouseException catch (error) {
      if (error.statusCode == 404) return {};
      rethrow;
    }
  }

  Future<Json> series(Json query, Object? x, Object? gridY) {
    final body = {'query': query, 'x': x, 'gridY': gridY};
    return cached(
      jsonEncode(body),
      () => client.request('/dashboard/series', method: 'POST', body: body),
    );
  }

  Future<_WidgetValues> component(
    Json spec,
    Json composition,
    Json? query,
  ) async {
    final kind = label(spec['kind'], '');
    final settings = object(spec[kind == 'plant' ? 'plant' : 'value']);
    final usesBalances =
        settings['source'] == 'account-balance' ||
        (kind == 'plant' && settings.isEmpty);
    final overlay = {'line', 'area', 'bar', 'composed'}.contains(kind);
    var definitions = overlay ? objects(spec['series']) : <Json>[];
    if (overlay &&
        definitions.isEmpty &&
        settings['source'] == 'transactions') {
      definitions = [settings];
    }
    final rows = <_Datum>[];
    final seriesPoints = <Json>[];
    final flowNodes = <({bool source, String key})>[];
    Object? total;
    var hasOtherCurrencies = false;
    if (usesBalances) {
      final type = label(settings['balanceType'], 'current');
      if (kind == 'value' || kind == 'plant') {
        final ids = _ids(settings['accountIds']);
        final response = await client.request(
          '/account-balance-total',
          query: {'balanceType': type, if (ids.isNotEmpty) 'accountIds': ids},
        );
        total = object(response['data'])['total'];
      } else {
        final results = await Future.wait([
          for (final scope in definitions.isEmpty ? [settings] : definitions)
            balances(
              settings,
              _ids(scope['accountIds']),
              type,
              label(scope['label'], ''),
            ),
        ]);
        rows.addAll(results.expand((items) => items));
      }
    } else {
      if (query == null) {
        throw const GreenhouseException(
          'The saved transaction filter is unavailable.',
        );
      }
      final scopes = definitions.isEmpty
          ? [const <String, dynamic>{}]
          : definitions;
      final results = await Future.wait([
        for (final scope in scopes)
          series(
            scope.isEmpty
                ? query
                : ({...query, 'accountIds': _ids(scope['accountIds'])}
                    ..removeWhere(
                      (key, value) =>
                          key == 'accountIds' && value is List && value.isEmpty,
                    )),
            kind == 'monthly-calendar' ? 'day' : composition['x'],
            kind == 'monthly-calendar' ? 'none' : composition['gridY'],
          ),
      ]);
      final count = composition['y'] == 'count' && kind != 'plant';
      for (var i = 0; i < results.length; i++) {
        final result = results[i];
        total = result[count ? 'count' : 'total'];
        hasOtherCurrencies |= result['unsupportedCurrencies'] == true;
        final seriesLabel = label(scopes[i]['label'], '');
        String groupName(Json item, String field) => [
          seriesLabel,
          if (kind != 'monthly-calendar' && composition['gridY'] != 'none')
            label(item[field], ''),
        ].where((name) => name.isNotEmpty).join(' · ');
        if (kind == 'sankey') {
          for (final node in objects(result['flowNodes'])) {
            final source = node['side'] == 'source';
            final key = source ? groupName(node, 'key') : label(node['key']);
            flowNodes.add((source: source, key: key.isEmpty ? 'Total' : key));
          }
        }
        for (final point in objects(result['points'])) {
          seriesPoints.add(point);
          rows.add((
            key: label(point['key']),
            group: groupName(point, 'group'),
            value: point[count ? 'count' : 'amount'],
          ));
        }
      }
    }
    return _WidgetValues(
      kind,
      rows: rows,
      seriesPoints: seriesPoints,
      flowNodes: flowNodes,
      showBankHolidays: spec['showBankHolidays'] == true,
      total: total,
      hasOtherCurrencies: hasOtherCurrencies,
      color: _color(spec['color']),
      seriesColors: {
        for (final scope in definitions)
          label(scope['label'], ''): ?_color(scope['color']),
      },
      xLabel: label(composition['xLabel'], ''),
      yLabel: label(composition['yLabel'], ''),
      includeDataTable: spec['includeDataTable'] != false,
      valueAppearance: object(spec['valueAppearance']),
      plant: settings,
    );
  }

  Future<List<_Datum>> balances(
    Json settings,
    List<String> ids,
    String type,
    String group, {
    bool includeClosed = false,
    bool assetsOnly = false,
  }) async {
    final x = settings['x'];
    if (x == 'day' || x == 'month') {
      final response = await client.request(
        '/account-balance-history',
        method: 'POST',
        body: {
          'accountIds': ids,
          'balanceType': type,
          ..._dateBounds(settings, now, defaultRange: '12-months'),
        },
      );
      final buckets = <String, Object?>{};
      for (final point in objects(object(response['data'])['points'])) {
        final date = label(point['date'], '');
        if (date.length >= 7) {
          buckets[x == 'month' ? date.substring(0, 7) : date] = point['total'];
        }
      }
      return [
        for (final bucket in buckets.entries)
          (key: bucket.key, group: group, value: bucket.value),
      ];
    }
    final rows = objects((await get('/accounts'))['items']);
    final available = <String>{};
    final data = <_Datum>[];
    for (final row in rows) {
      final account = object(row['account']);
      final id = label(account['id'], '');
      if (!includeClosed && account['isClosed'] == true) continue;
      if (ids.isNotEmpty && !ids.contains(id)) continue;
      available.add(id);
      final kind = account['kind'];
      if (assetsOnly && (kind == 'credit-card' || kind == 'loan')) continue;
      final wanted = type == 'current' && kind == 'investment'
          ? 'investment-value'
          : type;
      final observations =
          objects(row['balances'])
              .where((observation) => observation['balanceType'] == wanted)
              .toList()
            ..sort(
              (left, right) => label(
                right['observedAt'],
                '',
              ).compareTo(label(left['observedAt'], '')),
            );
      data.add((
        key: label(account['displayName']),
        group: group,
        value: observations.firstOrNull?['amount'],
      ));
    }
    if (ids.any((id) => !available.contains(id))) {
      throw const GreenhouseException('A selected account is unavailable.');
    }
    return data;
  }

  Future<_WidgetValues> legacy(Json definition) async {
    final id = label(definition['widgetId'], '');
    final config = object(definition['config']);
    final filters = object(definition['filters']);
    final parts = id.split(':');
    final configured = config['version'] == 1;
    final source = label(
      configured ? config['source'] : null,
      parts.length == 3 ? parts[1] : id,
    );
    final kind = label(
      configured ? config['chart'] : null,
      parts.length == 3 ? parts[2] : 'bar',
    );
    final month = label(
      config['month'],
      label(filters['month'], isoMonth(now)),
    );
    final rows = <_Datum>[];
    switch (source) {
      case 'month-summary':
        final window = config['range'] == 'last-30-days'
            ? 'last-30-days'
            : 'month-to-date';
        final summary = object(
          (await cached(
            'summary:$month:$window',
            () => client.request(
              '/months/$month/summary',
              query: {'window': window},
            ),
          ))['data'],
        );
        return _WidgetValues(
          'table',
          rows: [
            (key: 'Income', group: '', value: summary['income']),
            (
              key: 'Posted spending',
              group: '',
              value: summary['postedSpending'],
            ),
            (
              key: 'Pending expenses',
              group: '',
              value: summary['pendingForecast'],
            ),
          ],
        );
      case 'needs-review':
        final response = await cached(
          'needs-review',
          () => client.request(
            '/transactions',
            query: {'reviewState': 'needs_review', 'limit': '5'},
          ),
        );
        return _WidgetValues(
          'table',
          rows: [
            for (final row in objects(response['items']))
              (
                key: label(
                  object(row['transaction'])['merchantName'],
                  label(
                    object(row['transaction'])['description'],
                    'Transaction',
                  ),
                ),
                group: '',
                value: object(row['transaction'])['amount'],
              ),
          ],
        );
      case 'net-worth-history':
        final picture = object((await get('/financial-picture'))['data']);
        for (final point in objects(picture['history'])) {
          rows.add((
            key: label(point['month']),
            group: '',
            value: point['netWorth'],
          ));
        }
      case 'income-vs-spending':
        final summary = object((await get('/months/$month/summary'))['data']);
        for (final point in objects(summary['trend'])) {
          final day = label(point['bucket']);
          rows.addAll([
            (key: day, group: 'Spending', value: point['spending']),
            (key: day, group: 'Income', value: point['income']),
          ]);
        }
      case 'account-balances':
      case 'account-balances-available':
      case 'account-balances-current':
        rows.addAll(
          await balances(
            {},
            _ids(filters['accountIds']),
            source.endsWith('-available') ? 'available' : 'current',
            '',
            includeClosed: true,
            assetsOnly: kind == 'donut' || kind == 'treemap',
          ),
        );
      case 'budget-categories':
        final plans = objects((await get('/budget-plans'))['items']);
        final plan = plans
            .where((p) => label(p['startMonth']).compareTo(month) <= 0)
            .firstOrNull;
        if (plan != null) {
          final budget = object(
            (await get(
              '/budget-plans/${endpoint(plan['id'])}/months/$month',
            ))['data'],
          );
          for (final row in objects(budget['rows'])) {
            final group = object(row['group']);
            final key = label(group['name']);
            final target = BigInt.tryParse(label(group['amountMinor'], ''));
            final rollover = minor(row['rollover']);
            rows.addAll([
              (key: key, group: 'Posted spend', value: row['posted']),
              (
                key: key,
                group: 'Target',
                value: target == null || rollover == null
                    ? null
                    : {
                        'amount': (target + rollover).toString(),
                        'currency': 'USD',
                      },
              ),
            ]);
          }
        }
      default:
        throw const GreenhouseException(
          'This widget is unavailable on mobile.',
        );
    }
    final limit = config['limit'];
    if (configured && limit is num && limit.isFinite) {
      final keys = rows.map((row) => row.key).toSet().toList();
      final size = limit.round().clamp(1, 24);
      if (keys.length > size) {
        final visible = source == 'net-worth-history'
            ? keys.skip(keys.length - size).toSet()
            : keys.take(size).toSet();
        rows.removeWhere((row) => !visible.contains(row.key));
      }
    }
    return _WidgetValues(
      kind,
      rows: rows,
      includeDataTable: config['includeDataTable'] != false,
    );
  }
}

class _WidgetContent<T> extends StatefulWidget {
  const _WidgetContent({required this.load, required this.content});
  final Future<T> Function() load;
  final Widget Function(T) content;

  @override
  State<_WidgetContent<T>> createState() => _WidgetContentState<T>();
}

class _WidgetContentState<T> extends State<_WidgetContent<T>> {
  late Future<T> values = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: values,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const LinearProgressIndicator();
      }
      if (snapshot.hasError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(errorMessage(snapshot.error!)),
            TextButton(
              onPressed: () {
                final request = widget.load();
                setState(() {
                  values = request;
                });
              },
              child: const Text('Try again'),
            ),
          ],
        );
      }
      return widget.content(snapshot.requireData);
    },
  );
}

typedef _RecurringSchedule = ({
  String merchant,
  String date,
  String schedule,
  Object? amount,
  String? transactionId,
});

String _cadenceLabel(Object? cadence) => switch (cadence) {
  'every_other_day' => 'Every other day',
  'biweekly' => 'Every two weeks',
  'semimonthly' => 'Twice a month',
  'every_four_weeks' => 'Every four weeks',
  'every_two_months' => 'Every two months',
  'semiannual' => 'Every six months',
  String() when cadence.isNotEmpty =>
    '${cadence[0].toUpperCase()}${words(cadence).substring(1)}',
  _ => 'Recurring',
};

class _RecurringTransactions extends StatelessWidget {
  const _RecurringTransactions({required this.client, required this.load});

  final GreenhouseClient client;
  final Future<List<_RecurringSchedule>> Function() load;

  void openActivity(BuildContext context, Map<String, Object> query) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Recurring activity')),
          body: Activity(client: client, initialQuery: query),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _WidgetContent(
    load: load,
    content: (schedules) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (schedules.isEmpty)
          const Text('No recurring transactions detected yet')
        else
          Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (final row in schedules)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row.merchant),
                    subtitle: Text(
                      '${row.schedule} · Next ${humanDate(row.date)}',
                    ),
                    trailing: Text(moneyWithCurrency(row.amount)),
                    onTap: switch (row.transactionId) {
                      final id? => () => openActivity(context, {
                        'recurringTransactionId': id,
                      }),
                      null => null,
                    },
                  ),
              ],
            ),
          ),
        TextButton(
          onPressed: () => openActivity(context, {'recurrence': 'recurring'}),
          child: const Text('All recurring transactions'),
        ),
      ],
    ),
  );
}

String _format(Object? value) =>
    value is num ? value.toString() : moneyWithCurrency(value);
double? _numeric(Object? value) =>
    value is num ? value.toDouble() : minor(value)?.toDouble();

class _Visualization extends StatelessWidget {
  const _Visualization(this.data);
  final _WidgetValues data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final perLeaf = BigInt.tryParse(label(data.plant['valuePerLeafMinor'], ''));
    final count = data.kind == 'plant'
        ? (minor(data.total) ?? BigInt.zero) ~/
              (perLeaf != null && perLeaf > BigInt.zero
                  ? perLeaf
                  : BigInt.from(100000))
        : BigInt.zero;
    final leaves = count.isNegative ? BigInt.zero : count;
    final leafIcons = leaves > BigInt.from(30) ? 30 : leaves.toInt();
    Widget content;
    if (data.kind == 'value' || data.kind == 'plant') {
      final base = switch (data.valueAppearance['fontSize']) {
        'small' => theme.textTheme.titleMedium,
        'medium' => theme.textTheme.headlineSmall,
        'large' => theme.textTheme.headlineMedium,
        'extra-large' => theme.textTheme.displayMedium,
        _ => theme.textTheme.headlineSmall,
      };
      final colors = theme.colorScheme;
      final color = switch (data.valueAppearance['color']) {
        'accent' || 'success' => colors.primary,
        'critical' => colors.error,
        'warning' => colors.tertiary,
        'muted' => colors.onSurfaceVariant,
        _ => null,
      };
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data.kind == 'plant' && data.total != null)
            Wrap(
              spacing: 3,
              children: [
                for (var index = 0; index < leafIcons; index++)
                  Icon(Icons.eco, color: colors.primary, size: 18),
              ],
            ),
          Text(_format(data.total), style: base?.copyWith(color: color)),
          if (data.kind == 'plant' && data.total != null)
            Text('$leaves ${leaves == BigInt.one ? 'leaf' : 'leaves'}'),
        ],
      );
    } else if (!data.rows.any((row) => _numeric(row.value) != null)) {
      content = const Text('No data for this widget.');
    } else {
      final chart =
          data.kind == 'monthly-calendar' &&
              data.rows.any((row) => DateTime.tryParse(row.key) != null)
          ? _Calendar(data.rows, showBankHolidays: data.showBankHolidays)
          : _chart(context);
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?chart,
          if (chart == null)
            _Rows(data: data)
          else if (data.includeDataTable)
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('View chart data'),
                children: [_Rows(data: data)],
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        content,
        if (data.hasOtherCurrencies)
          const Text('USD totals exclude non-USD transactions.'),
      ],
    );
  }

  Widget? _chart(BuildContext context) {
    const charts = {
      'line',
      'area',
      'bar',
      'composed',
      'pie',
      'donut',
      'sankey',
    };
    if (!charts.contains(data.kind) &&
        !_advancedChartKinds.contains(data.kind)) {
      return null;
    }
    if ({
          'pie',
          'donut',
          'radial-bar',
          'treemap',
          'funnel',
          'sunburst',
          'sankey',
        }.contains(data.kind) &&
        !data.rows.any((row) => (_numeric(row.value) ?? 0) > 0)) {
      return null;
    }
    final currencies = data.rows
        .map((row) => object(row.value)['currency'])
        .whereType<String>()
        .toSet();
    if (currencies.length > 1) return null;
    final colors = Theme.of(context).colorScheme;
    final groups = data.rows.map((row) => row.group).toSet().toList();
    final palette = [
      data.color ?? colors.primary,
      colors.tertiary,
      colors.secondary,
      colors.error,
    ];
    final groupColors = [
      for (final (index, group) in groups.indexed)
        data.seriesColors[group] ?? palette[index % palette.length],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (data.yLabel.isNotEmpty) Text(data.yLabel),
        Semantics(
          image: true,
          label: '${words(data.kind)} chart',
          child: _InteractiveChart(data, groups, groupColors, palette),
        ),
        if (data.xLabel.isNotEmpty) Text(data.xLabel),
        if (groups.any((group) => group.isNotEmpty))
          Wrap(
            spacing: 12,
            children: [
              for (var index = 0; index < groups.length; index++)
                Text(
                  groups[index],
                  style: TextStyle(color: groupColors[index]),
                ),
            ],
          ),
      ],
    );
  }
}

String? _bankHolidayName(DateTime day) {
  final fixed = <(DateTime, String)>[
    (DateTime(day.year, 1, 1), "New Year's Day"),
    if (day.year >= 2021)
      (DateTime(day.year, 6, 19), 'Juneteenth National Independence Day'),
    (DateTime(day.year, 7, 4), 'Independence Day'),
    (DateTime(day.year, 11, 11), 'Veterans Day'),
    (DateTime(day.year, 12, 25), 'Christmas Day'),
  ];
  for (final (date, name) in fixed) {
    if (day == date) return name;
    if (date.weekday == DateTime.sunday &&
        day == DateTime(date.year, date.month, date.day + 1)) {
      return '$name (observed)';
    }
  }
  final occurrence = (day.day - 1) ~/ 7 + 1;
  if (day.weekday == DateTime.monday) {
    if (day.month == 1 && occurrence == 3) return 'Martin Luther King Jr. Day';
    if (day.month == 2 && occurrence == 3) return "Washington's Birthday";
    if (day.month == 5 && day.day + 7 > 31) return 'Memorial Day';
    if (day.month == 9 && occurrence == 1) return 'Labor Day';
    if (day.month == 10 && occurrence == 2) return 'Columbus Day';
  }
  if (day.month == 11 && day.weekday == DateTime.thursday && occurrence == 4) {
    return 'Thanksgiving Day';
  }
  return null;
}

class _RecurringCalendar extends StatefulWidget {
  const _RecurringCalendar({
    required this.client,
    required this.now,
    required this.showDeposits,
    required this.showBankHolidays,
  });
  final GreenhouseClient client;
  final DateTime now;
  final bool showDeposits;
  final bool showBankHolidays;

  @override
  State<_RecurringCalendar> createState() => _RecurringCalendarState();
}

class _RecurringCalendarState extends State<_RecurringCalendar> {
  late DateTime month = DateTime(widget.now.year, widget.now.month);
  DateTime? selected;
  Future<List<Json>>? legacyPayments;
  late Future<List<Json>> calendar = loadCalendar(month);

  @override
  void didUpdateWidget(covariant _RecurringCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        !DateUtils.isSameDay(oldWidget.now, widget.now)) {
      legacyPayments = null;
      calendar = loadCalendar(month);
    }
  }

  Future<List<Json>> load() async {
    final response = await widget.client.request('/dashboard');
    final model = objects(response['widgets'])
        .where((item) => item['widgetId'] == 'recurring-calendar')
        .firstOrNull;
    if (model != null) return objects(object(model['data'])['items']);
    final insights = await widget.client.request(
      '/insights',
      query: {'from': '0001-01-01', 'to': isoDay(widget.now)},
    );
    return objects(object(insights['insights'])['recurringPayments']);
  }

  Future<List<Json>> loadFacts(DateTime month) async {
    final today = DateUtils.dateOnly(widget.now);
    final from = shiftDays(month, -3);
    final end = DateTime(month.year, month.month + 1, 3);
    final to = today.isBefore(end) ? today : end;
    final result = <Json>[];
    if (from.isAfter(to)) return result;
    String? cursor;
    do {
      final response = await widget.client.request(
        '/transactions',
        query: {
          'recurrence': 'recurring',
          'from': isoDay(from),
          'to': isoDay(to),
          'limit': '200',
          'cursor': ?cursor,
        },
      );
      result.addAll(objects(response['items']));
      cursor = response['nextCursor'] as String?;
    } while (cursor != null);
    return result;
  }

  Future<List<Json>> loadCalendar(DateTime month) async {
    try {
      final response = await widget.client.request(
        '/insights/recurring-calendar',
        query: {
          'from': isoDay(month),
          'to': isoDay(DateTime(month.year, month.month + 1, 0)),
        },
      );
      return objects(response['items']);
    } on GreenhouseException catch (error) {
      if (error.statusCode != 404) rethrow;
      return loadLegacyCalendar(month);
    }
  }

  DateTime shiftDays(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  String factDate(Json row) {
    final transaction = object(row['transaction']);
    final date = label(transaction['date'], '');
    return (minor(transaction['amount']) ?? BigInt.zero) > BigInt.zero
        ? label(transaction['postedDate'], date)
        : date;
  }

  DateTime bankingDay(DateTime day) {
    while (day.weekday >= DateTime.saturday || _bankHolidayName(day) != null) {
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return day;
  }

  bool expectedOn(Json payment, DateTime date) {
    final next = DateTime.tryParse(label(payment['nextExpectedDate'], ''));
    if (next == null || date.isBefore(next)) return false;
    if (date == next) return true;
    if (payment['status'] == 'overdue') return false;
    final cadence = label(payment['cadence'], '');
    final anchor = DateTime.tryParse(label(payment['anchorDate'], '')) ?? next;
    final days = switch (cadence) {
      'daily' => 1,
      'every_other_day' => 2,
      'weekly' => 7,
      'biweekly' => 14,
      'every_four_weeks' => 28,
      _ => 0,
    };
    final months = switch (cadence) {
      'monthly' => 1,
      'every_two_months' => 2,
      'quarterly' => 3,
      'semiannual' => 6,
      'yearly' => 12,
      _ => 0,
    };
    final monthDays =
        (payment['monthDays'] as List?)?.whereType<int>().toList() ?? <int>[];
    for (var offset = 0; offset <= 4; offset++) {
      final nominal = DateTime(date.year, date.month, date.day - offset);
      if (bankingDay(nominal) != date || nominal.isBefore(anchor)) continue;
      if (days > 0 &&
          DateTime.utc(nominal.year, nominal.month, nominal.day)
                      .difference(
                        DateTime.utc(anchor.year, anchor.month, anchor.day),
                      )
                      .inDays %
                  days ==
              0) {
        return true;
      }
      final delta =
          (nominal.year - anchor.year) * 12 + nominal.month - anchor.month;
      if (months > 0 &&
          delta % months == 0 &&
          nominal.day ==
              math.min(
                monthDays.firstOrNull ?? anchor.day,
                DateUtils.getDaysInMonth(nominal.year, nominal.month),
              )) {
        return true;
      }
      if (cadence == 'semimonthly') {
        final slots = monthDays.length == 2
            ? monthDays
            : [anchor.day, math.min(31, anchor.day + 15)];
        if (slots.any(
          (day) =>
              nominal.day ==
              math.min(
                day,
                DateUtils.getDaysInMonth(nominal.year, nominal.month),
              ),
        )) {
          return true;
        }
      }
    }
    return false;
  }

  void openActivity(Map<String, Object> query) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Recurring activity')),
          body: Activity(client: widget.client, initialQuery: query),
        ),
      ),
    );
  }

  Future<List<Json>> loadLegacyCalendar(DateTime month) async {
    final today = isoDay(widget.now);
    final [schedules, transactions] = await Future.wait([
      legacyPayments ??= load(),
      loadFacts(month),
    ]);
    final paymentsById = {
      for (final payment in schedules)
        if (payment['id'] case final String id) id: payment,
    };
    final factsByDay = <String, List<Json>>{};
    final fulfilled = <(String, String)>{};
    for (final row in transactions) {
      final day = factDate(row);
      final status = object(row['transaction'])['status'];
      if (day.isEmpty ||
          day.compareTo(today) > 0 ||
          (status != 'posted' && status != 'pending')) {
        continue;
      }
      (factsByDay[day] ??= []).add(row);
      final id = row['recurringSeriesId'];
      final payment = paymentsById[id];
      if (id is! String || payment == null) continue;
      if (status == 'posted') {
        fulfilled.add((id, day));
        continue;
      }
      final date = DateTime.tryParse(day);
      if (date == null) continue;
      // The server already matched this pending fact to the series.
      for (final delta in [0, -1, 1, -2, 2, -3, 3]) {
        final expected = shiftDays(date, delta);
        if (expectedOn(payment, expected)) {
          fulfilled.add((id, isoDay(expected)));
          break;
        }
      }
    }

    final rows = <Json>[];
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    for (var day = 1; day <= days; day++) {
      final date = DateTime(month.year, month.month, day);
      final dateLabel = isoDay(date);
      final facts = factsByDay[dateLabel] ?? [];
      for (final row in facts) {
        final transaction = object(row['transaction']);
        rows.add({
          'date': dateLabel,
          'merchant': label(
            transaction['merchantName'],
            label(transaction['description'], 'Transaction'),
          ),
          'amount': transaction['amount'],
          'status': transaction['status'],
          'direction':
              (minor(transaction['amount']) ?? BigInt.zero) > BigInt.zero
              ? 'incoming'
              : 'outgoing',
          'transactionId': transaction['id'],
        });
      }
      for (final payment in schedules) {
        final evidence = _ids(payment['evidenceTransactionIds']);
        if (!expectedOn(payment, date) ||
            fulfilled.contains((label(payment['id'], ''), dateLabel)) ||
            facts.any(
              (row) => evidence.contains(object(row['transaction'])['id']),
            )) {
          continue;
        }
        rows.add({
          'date': dateLabel,
          'merchant': payment['merchant'],
          'amount': payment['latestAmount'],
          'status': 'expected',
          'direction': 'outgoing',
          'transactionId': evidence.lastOrNull,
        });
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(
    future: calendar,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() {
            legacyPayments = null;
            calendar = loadCalendar(month);
          }),
          child: const Text('Retry recurring calendar'),
        );
      }
      if (!snapshot.hasData) return const LinearProgressIndicator();
      final entriesByDay = <String, List<Json>>{};
      for (final row in snapshot.data!) {
        if (widget.showDeposits || row['direction'] != 'incoming') {
          (entriesByDay[label(row['date'], '')] ??= []).add(row);
        }
      }
      final days = DateUtils.getDaysInMonth(month.year, month.month);
      final offset = month.weekday - 1;
      return Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => setState(() {
                  month = DateTime(month.year, month.month - 1);
                  selected = null;
                  calendar = loadCalendar(month);
                }),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Center(child: Text(DateFormat.yMMMM().format(month))),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => setState(() {
                  month = DateTime(month.year, month.month + 1);
                  selected = null;
                  calendar = loadCalendar(month);
                }),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Row(
            children: [
              for (final day in ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                Expanded(child: Center(child: Text(day))),
            ],
          ),
          for (var week = 0; week * 7 < days + offset; week++)
            Row(
              children: [
                for (var index = 0; index < 7; index++)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final day = week * 7 + index - offset + 1;
                        if (day < 1 || day > days) {
                          return const SizedBox(height: 36);
                        }
                        final date = DateTime(month.year, month.month, day);
                        final hasEntries = entriesByDay.containsKey(
                          isoDay(date),
                        );
                        final holiday = widget.showBankHolidays
                            ? _bankHolidayName(date)
                            : null;
                        return Semantics(
                          label: holiday == null
                              ? null
                              : '${DateFormat.MMMd().format(date)}, $holiday',
                          child: InkWell(
                            onTap: () => setState(() => selected = date),
                            child: Container(
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: hasEntries
                                    ? Theme.of(context)
                                          .colorScheme
                                          .primaryContainer
                                    : null,
                              ),
                              child: Text(holiday == null ? '$day' : '$day •'),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          if (selected case final date?) ...[
            if (widget.showBankHolidays)
              if (_bankHolidayName(date) case final holiday?) Text(holiday),
            for (final row in entriesByDay[isoDay(date)] ?? <Json>[])
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  title: Text(label(row['merchant'])),
                  subtitle: Text(
                    '${switch (row['status']) {
                      'expected' => 'Expected',
                      'pending' => 'Pending',
                      _ => 'Posted',
                    }}${row['direction'] == 'incoming' ? ' deposit' : ''}',
                  ),
                  trailing: Text(moneyWithCurrency(row['amount'])),
                  onTap: switch (row['transactionId']) {
                    final String id => () => openActivity({
                      'recurringTransactionId': id,
                    }),
                    _ => null,
                  },
                ),
              ),
            TextButton(
              onPressed: () => openActivity({
                'recurrence': 'recurring',
                'from': isoDay(date),
                'to': isoDay(date),
              }),
              child: Text('View ${DateFormat.MMMd().format(date)} activity'),
            ),
          ],
          if (entriesByDay.isEmpty)
            const Text('No recurring transactions detected yet'),
        ],
      );
    },
  );
}

class _InteractiveChart extends StatefulWidget {
  const _InteractiveChart(this.data, this.groups, this.colors, this.palette);
  final _WidgetValues data;
  final List<String> groups;
  final List<Color> colors;
  final List<Color> palette;

  @override
  State<_InteractiveChart> createState() => _InteractiveChartState();
}

class _InteractiveChartState extends State<_InteractiveChart> {
  List<_Datum> selected = [];
  String? selectedLabel;
  Offset? cursor;

  @override
  void didUpdateWidget(covariant _InteractiveChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      selected = [];
      selectedLabel = null;
      cursor = null;
    }
  }

  void clear() {
    if (selected.isEmpty) return;
    setState(() {
      selected = [];
      selectedLabel = null;
      cursor = null;
    });
  }

  void select(
    Offset position,
    Size size,
    List<_AdvancedChartMark> marks, {
    bool dragging = false,
  }) {
    if (size.isEmpty) return;
    position = Offset(
      position.dx.clamp(0.0, size.width - 0.001),
      position.dy.clamp(0.0, size.height - 0.001),
    );
    final rows = widget.data.rows
        .where((row) => _numeric(row.value) != null)
        .toList();
    if (rows.isEmpty) return;
    _Datum? match;
    List<_Datum>? matchedRows;
    String? matchedLabel;
    if (_advancedChartKinds.contains(widget.data.kind)) {
      for (final mark in marks.reversed) {
        if (mark.path.contains(position) && mark.rows.isNotEmpty) {
          matchedRows = mark.rows;
          matchedLabel = mark.label;
          break;
        }
      }
    } else if (widget.data.kind == 'pie' || widget.data.kind == 'donut') {
      final positive = rows.where((row) => _numeric(row.value)! > 0).toList();
      final delta = position - size.center(Offset.zero);
      final radius = math.min(size.width, size.height) * .38;
      if (delta.distance > radius + 8 ||
          (widget.data.kind == 'donut' && delta.distance < radius - 8)) {
        if (!dragging) clear();
        return;
      }
      final total = positive.fold<double>(
        0,
        (sum, row) => sum + _numeric(row.value)!,
      );
      var angle =
          (math.atan2(delta.dy, delta.dx) + math.pi / 2 + 2 * math.pi) %
          (2 * math.pi);
      for (final row in positive) {
        angle -= 2 * math.pi * _numeric(row.value)! / total;
        if (angle <= 0) {
          match = row;
          break;
        }
      }
    } else {
      final keys = widget.data.rows.map((row) => row.key).toSet().toList();
      final index = (position.dx / size.width * keys.length).floor();
      matchedRows = rows.where((row) => row.key == keys[index]).toList();
      position = Offset((index + 0.5) * size.width / keys.length, position.dy);
    }
    if (match == null && (matchedRows == null || matchedRows.isEmpty)) {
      if (!dragging) clear();
      return;
    }
    setState(() {
      selected = matchedRows ?? [match!];
      selectedLabel = matchedLabel;
      cursor = position;
    });
  }

  String describe(_Datum row) {
    final name = row.group.isEmpty ? row.key : '${row.key} · ${row.group}';
    final data = widget.data;
    if (data.kind == 'scatter') {
      final index = data.rows.indexOf(row);
      if (index >= 0 && index < data.seriesPoints.length) {
        final point = data.seriesPoints[index];
        final count = point['count'];
        return '$name · $count ${count == 1 ? 'transaction' : 'transactions'} · ${_format(point['amount'])}';
      }
    }
    return '$name · ${_format(row.value)}';
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final data = widget.data;
      final labelHeight = MediaQuery.textScalerOf(context).scale(11) + 8;
      final height = data.kind == 'sankey'
          ? math.max(
              128.0,
              math.max(
                    widget.groups.length,
                    data.rows.map((row) => row.key).toSet().length,
                  ) *
                  labelHeight,
            )
          : 128.0;
      final size = Size(constraints.maxWidth, height);
      final marks = _advancedChartKinds.contains(data.kind)
          ? _advancedChartMarks(data, size, widget.palette)
          : const <_AdvancedChartMark>[];
      void inspect(Offset position, {bool dragging = false}) =>
          select(position, size, marks, dragging: dragging);
      return ChartCursor(
        position: cursor,
        value: [
          ?selectedLabel,
          for (final row in selected) describe(row),
        ].join('\n'),
        onMove: (position) => inspect(position, dragging: true),
        child: MouseRegion(
          onHover: (event) => inspect(event.localPosition, dragging: true),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (event) => inspect(event.localPosition),
            onHorizontalDragUpdate: (event) =>
                inspect(event.localPosition, dragging: true),
            onLongPressStart: (event) => inspect(event.localPosition),
            onLongPressMoveUpdate: (event) =>
                inspect(event.localPosition, dragging: true),
            child: Stack(
              children: [
                CustomPaint(
                  size: size,
                  painter: _ChartPainter(
                    data,
                    widget.groups,
                    widget.colors,
                    widget.palette,
                    marks,
                  ),
                ),
                if (data.kind == 'sankey')
                  ..._sankeyLabels(context, size, marks, labelHeight),
              ],
            ),
          ),
        ),
      );
    },
  );
}

List<Widget> _sankeyLabels(
  BuildContext context,
  Size size,
  List<_AdvancedChartMark> marks,
  double labelHeight,
) {
  final color = Theme.of(context).colorScheme;
  final labels = <Widget>[];
  final inset = math.min(10.0, size.width / 8) + 3;
  for (final left in [true, false]) {
    final nodes = marks
        .where(
          (mark) =>
              mark.label != null &&
              (mark.path.getBounds().center.dx < size.width / 2) == left,
        )
        .toList();
    final tops = <double>[];
    for (final node in nodes) {
      final ideal = node.path.getBounds().center.dy - labelHeight / 2;
      tops.add(math.max(ideal, tops.isEmpty ? 0 : tops.last + labelHeight));
    }
    var nextTop = size.height;
    for (var i = nodes.length - 1; i >= 0; i--) {
      final top = math.min(tops[i], nextTop - labelHeight);
      nextTop = top;
      labels.add(
        Positioned(
          top: top,
          height: labelHeight,
          width: size.width * 0.38,
          left: left ? inset : null,
          right: left ? null : inset,
          child: IgnorePointer(
            child: Align(
              alignment: left ? Alignment.centerLeft : Alignment.centerRight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    nodes[i].label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: color.onSurface),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
  }
  return labels;
}

class _Calendar extends StatefulWidget {
  const _Calendar(this.rows, {required this.showBankHolidays});
  final List<_Datum> rows;
  final bool showBankHolidays;

  @override
  State<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends State<_Calendar> {
  late final dates = {
    for (final row in widget.rows) ?DateTime.tryParse(row.key): row.value,
  };
  late final first = dates.keys.first;
  late final last = dates.keys.last;
  late DateTime month = DateTime(last.year, last.month);
  DateTime? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final offset = month.weekday - 1;
    final end = DateTime(month.year, month.month + 1);
    final start = DateTime(month.year, month.month - 1);
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              onPressed: first.isBefore(month) ? () => showMonth(start) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Center(child: Text(DateFormat.yMMMM().format(month))),
            ),
            IconButton(
              tooltip: 'Next month',
              onPressed: !last.isBefore(end) ? () => showMonth(end) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Row(
          children: [
            for (final day in ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
              Expanded(child: Center(child: Text(day))),
          ],
        ),
        for (var week = 0; week * 7 < days + offset; week++)
          Row(
            children: [
              for (var index = 0; index < 7; index++)
                Expanded(
                  child: dayCell(week * 7 + index - offset + 1, days, theme),
                ),
            ],
          ),
        if (selected case final day?) ...[
          if (dates[day] != null)
            Text('${DateFormat.MMMd().format(day)} · ${_format(dates[day])}'),
          if (widget.showBankHolidays)
            if (_bankHolidayName(day) case final holiday?) Text(holiday),
        ],
      ],
    );
  }

  void showMonth(DateTime next) => setState(() {
    month = next;
    selected = null;
  });

  Widget dayCell(int day, int days, ThemeData theme) {
    if (day < 1 || day > days) return const SizedBox.shrink();
    final date = DateTime(month.year, month.month, day);
    final value = dates[date];
    final holiday = widget.showBankHolidays ? _bankHolidayName(date) : null;
    return Semantics(
      label:
          '${DateFormat.MMMd().format(date)}${value == null ? '' : ', ${_format(value)}'}${holiday == null ? '' : ', $holiday'}',
      selected: date == selected,
      button: value != null || holiday != null,
      onTap: value == null && holiday == null
          ? null
          : () => setState(() => selected = date),
      child: ExcludeSemantics(
        child: InkWell(
          onTap: value == null && holiday == null
              ? null
              : () => setState(() => selected = date),
          child: Container(
            alignment: Alignment.center,
            height: 36,
            decoration: BoxDecoration(
              color: value == null ? null : theme.colorScheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Text(
              holiday == null ? '$day' : '$day •',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
      ),
    );
  }
}

class _Rows extends StatefulWidget {
  const _Rows({required this.data});
  final _WidgetValues data;

  @override
  State<_Rows> createState() => _RowsState();
}

class _RowsState extends State<_Rows> {
  int visible = 8;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return Column(
      children: [
        if (data.xLabel.isNotEmpty || data.yLabel.isNotEmpty)
          row(data.xLabel, data.yLabel, ''),
        for (final entry in data.rows.take(visible))
          row(entry.key, _format(entry.value), entry.group),
        if (visible < data.rows.length)
          TextButton(
            onPressed: () => setState(() => visible += 24),
            child: const Text('Show more values'),
          ),
      ],
    );
  }

  Widget row(String key, String value, String group) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(child: Text(group.isEmpty ? key : '$key · $group')),
        const SizedBox(width: 8),
        Text(value),
      ],
    ),
  );
}

class _ChartPainter extends CustomPainter {
  const _ChartPainter(
    this.data,
    this.groups,
    this.groupColors,
    this.palette,
    this.marks,
  );
  final _WidgetValues data;
  final List<String> groups;
  final List<Color> groupColors;
  final List<Color> palette;
  final List<_AdvancedChartMark> marks;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final numbers = data.rows
        .map((row) => _numeric(row.value))
        .whereType<double>();
    if (_advancedChartKinds.contains(data.kind)) {
      for (final mark in marks) {
        canvas.drawPath(mark.path, Paint()..color = mark.color);
      }
      return;
    }
    if (data.kind == 'pie' || data.kind == 'donut') {
      final total = numbers
          .where((value) => value > 0)
          .fold(0.0, (a, b) => a + b);
      if (total <= 0) return;
      final bounds = Rect.fromCircle(
        center: size.center(Offset.zero),
        radius: math.min(size.width, size.height) * .38,
      );
      if (data.kind == 'donut') {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 16
          ..strokeCap = StrokeCap.butt;
      }
      var angle = -math.pi / 2;
      for (final (index, value) in numbers.indexed) {
        if (value <= 0) continue;
        final sweep = 2 * math.pi * value / total;
        paint.color = palette[index % palette.length];
        canvas.drawArc(bounds, angle, sweep, data.kind == 'pie', paint);
        angle += sweep;
      }
      return;
    }
    final high = numbers.fold(0.0, math.max);
    final low = numbers.fold(0.0, math.min);
    final span = high - low;
    final keys = data.rows.map((row) => row.key).toSet();
    final positions = {for (final (index, key) in keys.indexed) key: index};
    final step = size.width / keys.length;
    double y(double value) => span == 0
        ? size.height / 2
        : 4 + (high - value) / span * (size.height - 8);
    for (final (index, group) in groups.indexed) {
      final color = groupColors[index];
      paint.color = color;
      final points = {
        for (final row in data.rows)
          if (row.group == group) row.key: _numeric(row.value),
      };
      Offset? previous;
      for (final key in keys) {
        final value = points[key];
        if (value == null) {
          previous = null;
          continue;
        }
        final x = (positions[key]! + .5) * step;
        final current = Offset(x, y(value));
        if (data.kind == 'bar') {
          final width = step * .8 / groups.length;
          final left = x - step * .4 + index * width;
          canvas.drawRect(
            Rect.fromLTRB(
              left,
              math.min(y(0), current.dy),
              left + width,
              math.max(y(0), current.dy) + 1,
            ),
            paint,
          );
        } else {
          if (previous != null) {
            if (data.kind == 'area') {
              final fill = Path()
                ..moveTo(previous.dx, y(0))
                ..lineTo(previous.dx, previous.dy)
                ..lineTo(x, current.dy)
                ..lineTo(x, y(0))
                ..close();
              canvas.drawPath(
                fill,
                Paint()..color = color.withValues(alpha: .18),
              );
            }
            paint.strokeWidth = 2;
            canvas.drawLine(previous, current, paint);
          }
          canvas.drawCircle(current, 2, paint);
        }
        previous = current;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChartPainter oldDelegate) =>
      oldDelegate.data != data || oldDelegate.palette != palette;
}
