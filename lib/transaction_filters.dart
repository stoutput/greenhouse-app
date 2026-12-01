import 'package:flutter/material.dart';

import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';

const _multiFields = {
  'accountIds': 'Accounts',
  'categoryIds': 'Categories',
  'statuses': 'Transaction status',
  'reviewStates': 'Review status',
};

const _choices = {
  'direction': {'incoming': 'Incoming', 'outgoing': 'Outgoing'},
  'recurrence': {'recurring': 'Recurring', 'subscription': 'Subscription'},
  'sortBy': {
    '': 'Transaction date',
    'postedAt': 'Posted date',
    'merchant': 'Merchant',
    'category': 'Category',
    'amount': 'Amount',
  },
  'sortDirection': {'asc': 'Ascending', 'desc': 'Descending'},
};

const _textFields = {
  'accountName': 'Exact account name',
  'categoryName': 'Exact category name',
  'recurringTransactionId': 'Recurring transaction ID',
  'minAmountMinor': 'Minimum amount',
  'maxAmountMinor': 'Maximum amount',
};

List<String> _selected(Object? value) => switch (value) {
  List<String>() => value,
  String() => [value],
  _ => const [],
};

Map<String, Object> transactionRouteQuery(Map<String, List<String>> params) {
  final query = <String, Object>{
    for (final field in _multiFields.keys)
      if (params[field] case final values?)
        field: values.length == 1 ? values.single : values,
    for (final field in [
      ..._choices.keys,
      ..._textFields.keys,
      'status',
      'reviewState',
      'expensesOnly',
      'from',
      'to',
      'search',
    ])
      field: ?params[field]?.firstOrNull,
  };
  final account = params['accountId']?.firstOrNull;
  if (account != null && account.isNotEmpty) query['accountIds'] = account;
  if (params['q']?.firstOrNull case final search?) query['search'] = search;
  if (params['review']?.firstOrNull case final review?) {
    query['reviewStates'] = [..._selected(query['reviewStates']), review];
  }
  for (final bound in ['min', 'max']) {
    if (params['${bound}Amount']?.firstOrNull case final value?) {
      final amount = _parseAmount(value);
      if (amount != null) query['${bound}AmountMinor'] = amount;
    }
  }
  return query;
}

String? _parseAmount(String value) {
  final match = RegExp(r'^(-?)(\d{0,16})(?:\.(\d{0,2}))?$').firstMatch(value);
  if (match == null || !RegExp(r'\d').hasMatch(value)) return null;
  return BigInt.parse(
    '${match[1]}${match[2]}${(match[3] ?? '').padRight(2, '0')}',
  ).toString();
}

String _displayAmount(Object? value) {
  final amount = BigInt.tryParse(label(value, ''));
  if (amount == null) return '';
  final digits = amount.abs().toString().padLeft(3, '0');
  return '${amount.isNegative ? '-' : ''}${digits.substring(0, digits.length - 2)}.${digits.substring(digits.length - 2)}';
}

class TransactionFilters extends StatefulWidget {
  const TransactionFilters({
    required this.client,
    required this.initial,
    super.key,
  });

  final GreenhouseClient client;
  final Map<String, Object> initial;

  @override
  State<TransactionFilters> createState() => _TransactionFiltersState();
}

class _TransactionFiltersState extends State<TransactionFilters> {
  final form = GlobalKey<FormState>();
  late final query = {...widget.initial};
  late final fields = {
    for (final field in _textFields.keys)
      field: TextEditingController(
        text: field.endsWith('Minor')
            ? _displayAmount(query[field])
            : label(query[field], ''),
      ),
  };
  late final accounts = loadOptions('/accounts', (row) {
    final account = object(row['account']);
    final name = [
      label(account['displayName']),
      if (account['mask'] case final String mask when mask.isNotEmpty)
        '••$mask',
      if (account['isClosed'] == true) 'Closed',
    ].join(' · ');
    return (account['id'], name);
  });
  late final categories = loadOptions(
    '/categories',
    (row) => (row['id'], row['name']),
  );

  Future<void> chooseRecurringTransaction() async {
    final now = DateTime.now();
    try {
      final data = await widget.client.request(
        '/insights',
        query: {
          'from': isoDay(DateTime(now.year, now.month - 11)),
          'to': isoDay(now),
        },
      );
      if (!mounted) return;
      final recurring = objects(object(data['insights'])['recurringPayments']);
      final options = <String, String>{
        for (final payment in recurring)
          if (payment['evidenceTransactionIds'] case final List ids)
            if (ids.lastOrNull case final String id)
              id: label(payment['merchant'], 'Recurring payment'),
      };
      if (options.isEmpty) {
        showMessage(context, 'No recurring transactions found.');
        return;
      }
      final selected = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Recurring series'),
          children: [
            for (final option in options.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, option.key),
                child: Text(option.value),
              ),
          ],
        ),
      );
      if (mounted && selected != null) {
        fields['recurringTransactionId']!.text = selected;
      }
    } catch (error) {
      if (mounted) showMessage(context, errorMessage(error));
    }
  }

  Future<Map<String, String>> loadOptions(
    String path,
    (Object?, Object?) Function(Json) fields,
  ) async {
    final result = await widget.client.request(
      path,
      query: path == '/accounts'
          ? {'includeClosed': 'true', 'includeSample': 'true'}
          : null,
    );
    return {
      if (path == '/categories') 'uncategorized': 'Uncategorized',
      for (final row in objects(
        result[path == '/categories' ? 'data' : 'items'],
      ))
        if (fields(row) case (final String id, final String name)) id: name,
    };
  }

  @override
  void initState() {
    super.initState();
    for (final (single, multiple) in [
      ('status', 'statuses'),
      ('reviewState', 'reviewStates'),
    ]) {
      final value = query.remove(single);
      if (value != null && !query.containsKey(multiple)) {
        query[multiple] = value;
      }
    }
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void setFilter(String key, Object? value) => setState(() {
    if (value == null) {
      query.remove(key);
    } else {
      query[key] = value;
    }
  });

  void apply() {
    if (!form.currentState!.validate()) return;
    for (final entry in fields.entries) {
      final value = entry.value.text.trim();
      query.remove(entry.key);
      if (value.isNotEmpty) {
        query[entry.key] = entry.key.endsWith('Minor')
            ? _parseAmount(value)!
            : value;
      }
    }
    final from = query['from'];
    final to = query['to'];
    final min = BigInt.tryParse(label(query['minAmountMinor'], ''));
    final max = BigInt.tryParse(label(query['maxAmountMinor'], ''));
    if (from is String && to is String && from.compareTo(to) > 0) {
      showMessage(context, 'The end date must be on or after the start date.');
      return;
    }
    if (min != null && max != null && min > max) {
      showMessage(context, 'The maximum amount must be at least the minimum.');
      return;
    }
    Navigator.pop(context, query);
  }

  Widget dropdown(
    String key,
    String title, {
    String? fallback,
    Map<String, String>? labels,
  }) {
    final options = labels ?? _choices[key]!;
    final value = query[key];
    return DropdownButtonFormField<String>(
      initialValue: options.containsKey(value)
          ? value as String
          : (fallback ?? ''),
      decoration: InputDecoration(labelText: title),
      items: [
        if (fallback == null)
          const DropdownMenuItem(value: '', child: Text('Any')),
        for (final entry in options.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: (value) => setFilter(key, value == '' ? null : value),
    );
  }

  Widget chips(String key, Map<String, String> options) {
    final selected = _selected(query[key]).toSet();
    final all = {for (final id in selected) id: id, ...options};
    return Wrap(
      spacing: 8,
      children: [
        for (final entry in all.entries)
          FilterChip(
            label: Text(entry.value),
            selected: selected.contains(entry.key),
            onSelected: (enabled) {
              enabled ? selected.add(entry.key) : selected.remove(entry.key);
              setFilter(key, selected.isEmpty ? null : selected.toList());
            },
          ),
      ],
    );
  }

  Widget lookup(String key, Future<Map<String, String>> options) =>
      FutureBuilder(
        future: options,
        builder: (context, snapshot) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(),
            if (snapshot.hasError)
              Text('Could not load ${_multiFields[key]!.toLowerCase()}.'),
            chips(key, snapshot.data ?? const {}),
          ],
        ),
      );

  Widget date(String key, String title) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(label(query[key], 'Any date')),
    trailing: query[key] != null
        ? IconButton(
            tooltip: 'Clear ${title.toLowerCase()}',
            onPressed: () => setFilter(key, null),
            icon: const Icon(Icons.close),
          )
        : const Icon(Icons.calendar_today_outlined),
    onTap: () async {
      final value = label(query[key], '');
      final parsed = DateTime.tryParse(value);
      final selected = await showDatePicker(
        context: context,
        initialDate: parsed,
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
      );
      if (mounted && selected != null) setFilter(key, isoDay(selected));
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Transaction filters'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, <String, Object>{}),
          child: const Text('Clear filters'),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      minimum: const EdgeInsets.all(16),
      child: FilledButton(onPressed: apply, child: const Text('Apply filters')),
    ),
    body: FinanceList(
      children: [
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              dropdown('direction', 'Direction'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Expenses only'),
                value: query['expensesOnly'].toString() == 'true',
                onChanged: (value) =>
                    setFilter('expensesOnly', value ? 'true' : null),
              ),
              dropdown('recurrence', 'Recurrence'),
              const SectionTitle('Accounts'),
              lookup('accountIds', accounts),
              const SectionTitle('Categories'),
              lookup('categoryIds', categories),
              const SectionTitle('Transaction status'),
              chips('statuses', const {
                'posted': 'Posted',
                'pending': 'Pending',
                'removed': 'Removed',
              }),
              const SectionTitle('Review status'),
              chips('reviewStates', const {
                'none': 'No review status',
                'needs_review': 'Needs review',
                'reviewed': 'Reviewed',
              }),
              const SectionTitle('Date range'),
              date('from', 'Start date'),
              date('to', 'End date'),
              const SectionTitle('Amount range'),
              for (final key in ['minAmountMinor', 'maxAmountMinor'])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: fields[key],
                    decoration: InputDecoration(labelText: _textFields[key]),
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                      decimal: true,
                    ),
                    validator: (value) {
                      final text = value?.trim() ?? '';
                      return text.isNotEmpty && _parseAmount(text) == null
                          ? 'Enter an amount with up to two decimal places.'
                          : null;
                    },
                  ),
                ),
              const SectionTitle('Sort'),
              dropdown('sortBy', 'Sort by', fallback: ''),
              const SizedBox(height: 10),
              dropdown(
                'sortDirection',
                'Sort order',
                fallback: 'desc',
                // The server's text columns use descending as A–Z.
                labels: {'merchant', 'category'}.contains(query['sortBy'])
                    ? const {'desc': 'A–Z', 'asc': 'Z–A'}
                    : null,
              ),
              const SectionTitle('Exact matches'),
              for (final key in [
                'accountName',
                'categoryName',
                'recurringTransactionId',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: fields[key],
                    maxLength: key == 'recurringTransactionId' ? 200 : 1000,
                    decoration: InputDecoration(
                      labelText: _textFields[key],
                      counterText: '',
                      suffixIcon: key == 'recurringTransactionId'
                          ? IconButton(
                              onPressed: chooseRecurringTransaction,
                              tooltip: 'Choose recurring series',
                              icon: const Icon(Icons.list_alt_outlined),
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
