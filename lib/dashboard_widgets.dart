import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';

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
  final widgets =
      objects(layout['widgets']).where((widget) {
        final id = label(widget['widgetId'], '');
        return widget['composition'] is Json ||
            widget['pluginId'] != null ||
            id.startsWith('custom:') ||
            id == 'account-balances';
      }).toList()..sort(
        (left, right) => (left['position'] as int? ?? 0).compareTo(
          right['position'] as int? ?? 0,
        ),
      );
  if (widgets.isEmpty) return [];
  final tabs = objects(layout['tabs']);
  final knownTabs = tabs.map((tab) => tab['id']).toSet();
  Widget card(Json widget) => _SavedWidget(
    key: ObjectKey(widget),
    client: client,
    definition: widget,
    customFilters: objects(layout['customFilters']),
    now: now,
    renderTemplate: renderTemplate,
  );
  return [
    const SectionTitle('Custom widgets'),
    for (final widget in widgets)
      if (!knownTabs.contains(widget['tabId'])) card(widget),
    for (final tab in tabs)
      if (widgets.any((widget) => widget['tabId'] == tab['id'])) ...[
        SectionTitle(label(tab['title'])),
        for (final widget in widgets)
          if (widget['tabId'] == tab['id']) card(widget),
      ],
  ];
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
        'config': {
          ...object(spec['templateConfig'] ?? definition['config']),
          'includeDataTable': spec['includeDataTable'] != false,
        },
        if (spec['templateConfig'] != null) 'filters': <String, dynamic>{},
      };
      if (renderTemplate(template) case final native?) return native;
      return _WidgetContent(load: () => source.legacy(template));
    }
    return _WidgetContent(
      load: () => source.component(spec, composition, query),
    );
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label(definition['title'], 'Dashboard widget'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            if (definition['unavailable'] == true)
              const Text('This widget is currently unavailable.')
            else if (composition.isEmpty)
              _WidgetContent(load: () => source.legacy(definition))
            else if (specs.isEmpty)
              const Text('This widget has no components.')
            else
              for (final spec in specs) ...[
                if (label(spec['label'], '').isNotEmpty)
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
        for (final point in objects(result['points'])) {
          rows.add((
            key: label(point['key']),
            group: [
              seriesLabel,
              if (kind != 'monthly-calendar' && composition['gridY'] != 'none')
                label(point['group'], ''),
            ].where((name) => name.isNotEmpty).join(' · '),
            value: point[count ? 'count' : 'amount'],
          ));
        }
      }
    }
    return _WidgetValues(
      kind,
      rows: rows,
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

class _WidgetContent extends StatefulWidget {
  const _WidgetContent({required this.load});
  final Future<_WidgetValues> Function() load;

  @override
  State<_WidgetContent> createState() => _WidgetContentState();
}

class _WidgetContentState extends State<_WidgetContent> {
  late Future<_WidgetValues> values = widget.load();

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
      return _Visualization(snapshot.requireData);
    },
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
          ? _Calendar(data.rows)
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
    const charts = {'line', 'area', 'bar', 'composed', 'pie', 'donut'};
    if (!charts.contains(data.kind)) return null;
    if ((data.kind == 'pie' || data.kind == 'donut') &&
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
          child: CustomPaint(
            size: const Size(double.infinity, 128),
            painter: _ChartPainter(data, groups, groupColors, palette),
          ),
        ),
        if (data.xLabel.isNotEmpty) Text(data.xLabel),
        if (groups.any((group) => group.isNotEmpty))
          Wrap(
            spacing: 12,
            children: [
              for (var index = 0; index < groups.length; index++)
                Text(
                  groups[index],
                  style: TextStyle(color: palette[index % palette.length]),
                ),
            ],
          ),
      ],
    );
  }
}

class _Calendar extends StatefulWidget {
  const _Calendar(this.rows);
  final List<_Datum> rows;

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
        if (selected case final day?)
          Text('${DateFormat.MMMd().format(day)} · ${_format(dates[day])}'),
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
    return Semantics(
      label:
          '${DateFormat.MMMd().format(date)}${value == null ? '' : ', ${_format(value)}'}',
      selected: date == selected,
      button: value != null,
      onTap: value == null ? null : () => setState(() => selected = date),
      child: ExcludeSemantics(
        child: InkWell(
          onTap: value == null ? null : () => setState(() => selected = date),
          child: Container(
            alignment: Alignment.center,
            height: 36,
            decoration: BoxDecoration(
              color: value == null ? null : theme.colorScheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Text('$day', style: theme.textTheme.bodySmall),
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
  const _ChartPainter(this.data, this.groups, this.groupColors, this.palette);
  final _WidgetValues data;
  final List<String> groups;
  final List<Color> groupColors;
  final List<Color> palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final numbers = data.rows
        .map((row) => _numeric(row.value))
        .whereType<double>();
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
