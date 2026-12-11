import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';
import 'transactions.dart';

class Planning extends StatefulWidget {
  const Planning({required this.client, super.key});
  final GreenhouseClient client;

  @override
  State<Planning> createState() => _PlanningState();
}

class _PlanningState extends State<Planning> {
  DateTime month = DateTime.now();
  String? selected;

  @override
  Widget build(BuildContext context) => LoadScreen<(List<Json>, Json?, Json?)>(
    key: ValueKey((isoMonth(month), selected)),
    load: () async {
      final plans = objects(
        (await widget.client.request('/budget-plans'))['items'],
      );
      final plan =
          plans.where((item) => item['id'] == selected).firstOrNull ??
          plans.firstOrNull;
      if (plan == null ||
          label(plan['startMonth']).compareTo(isoMonth(month)) > 0) {
        return (plans, null, null);
      }
      final id = endpoint(plan['id']);
      final data = await widget.client.request(
        '/budget-plans/$id/months/${isoMonth(month)}',
      );
      return (plans, object(data['data']), object(data['freshness']));
    },
    content: (result, reload) {
      final (plans, budget, freshness) = result;
      final plan =
          plans.where((item) => item['id'] == selected).firstOrNull ??
          plans.firstOrNull;
      Widget buildBudgetButton() => TextButton.icon(
        onPressed: () async {
          final saved = await showDialog<bool>(
            context: context,
            builder: (_) => _BudgetEditor(
              client: widget.client,
              plan: {
                'name': '',
                'startMonth': isoMonth(month),
                'incomeMinor': '0',
                'groups': <Json>[],
                'overrides': <Json>[],
              },
              month: isoMonth(month),
              creating: true,
            ),
          );
          if (saved == true) await reload();
        },
        icon: const Icon(Icons.add),
        label: const Text('Build a budget'),
      );
      return [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              onPressed:
                  isoMonth(month) == '2000-01' ||
                      (plan != null &&
                          isoMonth(month)
                                  .compareTo(label(plan['startMonth'])) <=
                              0)
                  ? null
                  : () => setState(
                      () => month = DateTime(month.year, month.month - 1),
                    ),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Center(
                child: Text(
                  DateFormat('MMMM yyyy').format(month),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              onPressed: isoMonth(month).compareTo('2199-12') >= 0
                  ? null
                  : () => setState(
                      () => month = DateTime(month.year, month.month + 1),
                    ),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (widget.client.permissions.canManageSharedFinances && budget == null)
          buildBudgetButton(),
        if (plans.isEmpty)
          const Panel(
            child: Text('Create a spending plan in GreenHouse to see it here.'),
          ),
        if (plans.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: plans.any((plan) => plan['id'] == selected)
                ? selected
                : label(plans.first['id']),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Spending plan'),
            items: [
              for (final plan in plans)
                DropdownMenuItem(
                  value: label(plan['id']),
                  child: Text(label(plan['name'])),
                ),
            ],
            onChanged: (id) => setState(() => selected = id),
          ),
        if (plans.isNotEmpty && budget == null && plan != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Panel(
              child: Column(
                children: [
                  Text('This budget starts ${label(plan['startMonth'])}.'),
                  TextButton(
                    onPressed: () {
                      final start = DateTime.tryParse(
                        '${label(plan['startMonth'])}-01',
                      );
                      if (start != null) setState(() => month = start);
                    },
                    child: const Text('Go to first month'),
                  ),
                ],
              ),
            ),
          ),
        if (budget != null) ...[
          SectionTitle(label(plan?['name'], 'Budget')),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Eyebrow(
                  (minor(budget['everydayRemaining']) ?? BigInt.zero).isNegative
                      ? 'Everyday allowance exceeded'
                      : 'Left for everyday spending',
                ),
                const SizedBox(height: 6),
                Text(
                  money(budget['everydayRemaining']),
                  style: Theme.of(context).textTheme.displaySmall,
                ),
                Material(
                  type: MaterialType.transparency,
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Budget breakdown'),
                    children: [
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Metric(
                              'Planned income',
                              money(budget['income']),
                            ),
                          ),
                          Expanded(
                            child: Metric(
                              'Committed',
                              money(budget['committed']),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Metric(
                              'Everyday allowance',
                              money(budget['everyday']),
                            ),
                          ),
                          Expanded(
                            child: Metric(
                              'Set aside',
                              money(budget['setAside']),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'After posted spending, pending charges, and unplanned expenses.',
                ),
              ],
            ),
          ),
          if (freshness?['partial'] == true)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Some transactions use another currency or have incomplete splits. This budget includes available USD amounts only.',
              ),
            ),
          if (freshness?['stale'] == true)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Account data may be out of date. Refresh your accounts to check the latest spending.',
              ),
            ),
          if (widget.client.permissions.canManageSharedFinances && plan != null)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Manage budget'),
              children: [
                buildBudgetButton(),
                TextButton(
                  onPressed: () async {
                    final saved = await showDialog<bool>(
                      context: context,
                      builder: (_) => _BudgetEditor(
                        client: widget.client,
                        plan: plan,
                        month: isoMonth(month),
                      ),
                    );
                    if (saved == true) await reload();
                  },
                  child: const Text('Adjust budget'),
                ),
                if (objects(budget['rows']).length >= 2)
                  TextButton.icon(
                    onPressed: () async {
                      final moved = await showDialog<bool>(
                        context: context,
                        builder: (_) => _MoveAllowance(
                          client: widget.client,
                          plan: plan,
                          month: isoMonth(month),
                        ),
                      );
                      if (moved == true) await reload();
                    },
                    icon: const Icon(Icons.swap_horiz),
                    label: const Text('Move allowance'),
                  ),
                TextButton.icon(
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        title: const Text('Delete budget?'),
                        content: const Text(
                          'This deletes the budget and its monthly overrides. Transactions are retained.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialog, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialog, true),
                            child: const Text('Delete budget'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true || !context.mounted) return;
                    try {
                      await widget.client.request(
                        '/budget-plans/${endpoint(plan['id'])}',
                        method: 'DELETE',
                        body: {'expectedRevision': plan['revision']},
                      );
                      if (context.mounted) {
                        setState(() => selected = null);
                        await reload();
                      }
                    } catch (failure) {
                      if (context.mounted) {
                        showMessage(context, errorMessage(failure));
                      }
                    }
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete budget'),
                ),
              ],
            ),
          if ((minor(budget['unallocated']) ?? BigInt.zero) != BigInt.zero)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '${money(budget['unallocated'])} unallocated from planned income',
              ),
            ),
          const SectionTitle('Allocations'),
          for (final kind in ['committed', 'everyday', 'set_aside']) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 6),
              child: Text(
                kind == 'committed'
                    ? 'Committed'
                    : kind == 'everyday'
                    ? 'Everyday'
                    : 'Set aside',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (!objects(budget['rows'])
                .any((row) => object(row['group'])['kind'] == kind))
              const Text('No groups here yet.'),
            for (final row in objects(
              budget['rows'],
            ).where((row) => object(row['group'])['kind'] == kind)) ...[
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            label(object(row['group'])['name']),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        Text('${money(row['afterPending'])} left'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Builder(
                      builder: (context) {
                        final allowance =
                            (BigInt.tryParse(
                                  label(
                                    object(row['group'])['amountMinor'],
                                    '',
                                  ),
                                ) ??
                                BigInt.zero) +
                            (minor(row['rollover']) ?? BigInt.zero);
                        final posted = minor(row['posted']) ?? BigInt.zero;
                        final progress = allowance <= BigInt.zero
                            ? 0.0
                            : (((posted < BigInt.zero
                                                  ? BigInt.zero
                                                  : posted > allowance
                                                  ? allowance
                                                  : posted) *
                                              BigInt.from(10000)) ~/
                                          allowance)
                                      .toDouble() /
                                  10000;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LinearProgressIndicator(value: progress),
                            const SizedBox(height: 8),
                            Text(
                              '${money(row['posted'])} spent of ${money({'amount': allowance.toString(), 'currency': 'USD'})} · ${money(row['pending'])} pending · ${money(row['rollover'])} rollover',
                            ),
                          ],
                        );
                      },
                    ),
                    if ((object(row['group'])['categoryIds'] as List? ?? [])
                        .isNotEmpty)
                      TextButton(
                        onPressed: () {
                          final ids =
                              (object(row['group'])['categoryIds'] as List)
                                  .cast<String>();
                          final lastDay = DateTime(
                            month.year,
                            month.month + 1,
                            0,
                          );
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => Scaffold(
                                appBar: AppBar(
                                  title: const Text('Budget transactions'),
                                ),
                                body: Activity(
                                  client: widget.client,
                                  initialQuery: {
                                    'from': isoDay(
                                      DateTime(month.year, month.month),
                                    ),
                                    'to': isoDay(lastDay),
                                    'categoryIds': ids,
                                    'statuses': <String>['posted', 'pending'],
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                        child: const Text('View transactions'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
          const SectionTitle('Upcoming commitments'),
          Builder(
            builder: (context) {
              final today = DateTime.now();
              final nowMonth = isoMonth(today);
              final lastDay = DateTime(month.year, month.month + 1, 0).day;
              final upcoming =
                  objects(budget['rows'])
                      .map((row) => object(row['group']))
                      .where((group) {
                        final due = group['dueDay'];
                        return group['kind'] == 'committed' &&
                            due is int &&
                            (isoMonth(month).compareTo(nowMonth) > 0 ||
                                (isoMonth(month) == nowMonth &&
                                    (due < lastDay ? due : lastDay) >=
                                        today.day));
                      })
                      .toList()
                    ..sort(
                      (a, b) =>
                          (a['dueDay'] as int).compareTo(b['dueDay'] as int),
                    );
              return Panel(
                child: upcoming.isEmpty
                    ? const Text('No upcoming dates in this month.')
                    : Column(
                        children: [
                          for (final group in upcoming)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(label(group['name'])),
                              subtitle: Text('Due day ${group['dueDay']}'),
                              trailing: Text(
                                money({
                                  'amount': group['amountMinor'],
                                  'currency': 'USD',
                                }),
                              ),
                            ),
                        ],
                      ),
              );
            },
          ),
          const SectionTitle('Outside your groups'),
          Panel(
            child: Text(
              '${money(budget['unplanned'])} posted · ${money(budget['unplannedPending'])} pending',
            ),
          ),
        ],
      ];
    },
  );
}

// Edits stay in controllers until the user saves. Existing categories, rollover,
// and due dates are retained when changing allowances.
class _BudgetEditor extends StatefulWidget {
  const _BudgetEditor({
    required this.client,
    required this.plan,
    required this.month,
    this.creating = false,
  });
  final GreenhouseClient client;
  final Json plan;
  final String month;
  final bool creating;
  @override
  State<_BudgetEditor> createState() => _BudgetEditorState();
}

class _BudgetEditorState extends State<_BudgetEditor> {
  late final TextEditingController name;
  late final TextEditingController monthlyIncome;
  late final TextEditingController recurringIncome;
  late final List<Json> monthlyGroups;
  late final List<Json> recurringGroups;
  late final List<TextEditingController> monthlyAmounts;
  late final List<TextEditingController> recurringAmounts;
  TextEditingController get income =>
      monthOnly ? monthlyIncome : recurringIncome;
  List<Json> get groups => monthOnly ? monthlyGroups : recurringGroups;
  List<TextEditingController> get amounts =>
      monthOnly ? monthlyAmounts : recurringAmounts;
  bool monthOnly = true;
  bool saving = false;
  String? error;

  String dollars(Object? value) {
    final n = BigInt.tryParse(label(value, '')) ?? BigInt.zero;
    final digits = n.toString().padLeft(3, '0');
    return '${digits.substring(0, digits.length - 2)}.${digits.substring(digits.length - 2)}';
  }

  String? parse(String value) {
    final match = RegExp(r'^(0|[1-9][0-9]{0,15})(?:\.([0-9]{1,2}))?$')
        .firstMatch(value.trim());
    if (match == null) return null;
    return ((BigInt.parse(match[1]!) * BigInt.from(100)) +
            BigInt.parse((match[2] ?? '').padRight(2, '0')))
        .toString();
  }

  @override
  void initState() {
    super.initState();
    final allocation =
        objects(widget.plan['overrides'])
            .where((entry) => entry['month'] == widget.month)
            .firstOrNull ??
        widget.plan;
    monthOnly = !widget.creating;
    name = TextEditingController(text: label(widget.plan['name'], ''));
    monthlyIncome = TextEditingController(
      text: dollars(allocation['incomeMinor']),
    );
    recurringIncome = TextEditingController(
      text: dollars(widget.plan['incomeMinor']),
    );
    monthlyGroups = objects(allocation['groups'])
        .map((group) => Map<String, dynamic>.from(group))
        .toList();
    recurringGroups = objects(widget.plan['groups'])
        .map((group) => Map<String, dynamic>.from(group))
        .toList();
    monthlyAmounts = monthlyGroups
        .map(
          (group) => TextEditingController(text: dollars(group['amountMinor'])),
        )
        .toList();
    recurringAmounts = recurringGroups
        .map(
          (group) => TextEditingController(text: dollars(group['amountMinor'])),
        )
        .toList();
  }

  @override
  void dispose() {
    name.dispose();
    monthlyIncome.dispose();
    recurringIncome.dispose();
    for (final controller in [...monthlyAmounts, ...recurringAmounts]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    final parsedIncome = parse(income.text);
    final parsedAmounts = amounts
        .map((controller) => parse(controller.text))
        .toList();
    final categoryIds = groups
        .expand((group) => (group['categoryIds'] as List).cast<String>())
        .toList();
    if (name.text.trim().isEmpty ||
        groups.isEmpty ||
        groups.any((group) => label(group['name'], '').trim().isEmpty) ||
        categoryIds.toSet().length != categoryIds.length ||
        parsedIncome == null ||
        parsedAmounts.any((value) => value == null)) {
      setState(
        () => error = 'Add named groups, enter valid amounts, and assign each category only once.',
      );
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.client.request(
        widget.creating
            ? '/budget-plans'
            : '/budget-plans/${endpoint(widget.plan['id'])}',
        method: widget.creating ? 'POST' : 'PUT',
        body: {
          'name': name.text.trim(),
          'startMonth': widget.plan['startMonth'],
          'incomeMinor': parsedIncome,
          'groups': [
            for (var i = 0; i < groups.length; i++)
              {...groups[i], 'amountMinor': parsedAmounts[i]},
          ],
          if (!widget.creating) 'expectedRevision': widget.plan['revision'],
          if (!widget.creating && monthOnly) 'month': widget.month,
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = errorMessage(failure);
          saving = false;
        });
      }
    }
  }

  Future<void> chooseCategories(int index) async {
    try {
      final response = await widget.client.request('/categories');
      if (!mounted) return;
      final categories = objects(response['data'])
          .where(
            (category) =>
                category['kind'] == 'expense' && category['isArchived'] != true,
          )
          .toList();
      categories.add({'id': 'uncategorized', 'name': 'Uncategorized spending'});
      final selected = (groups[index]['categoryIds'] as List)
          .cast<String>()
          .toSet();
      final result = await showDialog<Set<String>>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('Choose categories'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final category in categories)
                    CheckboxListTile(
                      title: Text(label(category['name'])),
                      value: selected.contains(category['id']),
                      onChanged: (checked) => update(() {
                        if (checked == true) {
                          selected.add(label(category['id']));
                        } else {
                          selected.remove(category['id']);
                        }
                      }),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, selected),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      );
      if (result != null && mounted) {
        setState(() => groups[index]['categoryIds'] = result.toList());
      }
    } catch (failure) {
      if (mounted) setState(() => error = errorMessage(failure));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.creating ? 'Build a budget' : 'Adjust budget'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            enabled: !monthOnly || widget.creating,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Budget name'),
          ),
          TextField(
            controller: income,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Monthly income'),
          ),
          for (var i = 0; i < groups.length; i++)
            Card(
              key: ValueKey((monthOnly, groups[i]['id'])),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    TextFormField(
                      initialValue: label(groups[i]['name'], ''),
                      maxLength: 100,
                      decoration: const InputDecoration(
                        labelText: 'Group name',
                      ),
                      onChanged: (value) => groups[i]['name'] = value,
                    ),
                    TextField(
                      controller: amounts[i],
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: 'Allowance'),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: label(groups[i]['kind'], 'everyday'),
                      decoration: const InputDecoration(
                        labelText: 'Group type',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'committed',
                          child: Text('Committed'),
                        ),
                        DropdownMenuItem(
                          value: 'everyday',
                          child: Text('Everyday'),
                        ),
                        DropdownMenuItem(
                          value: 'set_aside',
                          child: Text('Set aside'),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => groups[i]['kind'] = value),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Roll over remaining balance'),
                      value: groups[i]['rollover'] == 'balance',
                      onChanged: (value) => setState(
                        () =>
                            groups[i]['rollover'] = value ? 'balance' : 'none',
                      ),
                    ),
                    if (groups[i]['kind'] == 'committed')
                      DropdownButtonFormField<int>(
                        initialValue: groups[i]['dueDay'] as int?,
                        decoration: const InputDecoration(
                          labelText: 'Due day (optional)',
                        ),
                        items: [
                          const DropdownMenuItem<int>(
                            value: null,
                            child: Text('None'),
                          ),
                          for (var day = 1; day <= 31; day++)
                            DropdownMenuItem(value: day, child: Text('$day')),
                        ],
                        onChanged: (day) => setState(() {
                          if (day == null) {
                            groups[i].remove('dueDay');
                          } else {
                            groups[i]['dueDay'] = day;
                          }
                        }),
                      ),
                    TextButton(
                      onPressed: () => chooseCategories(i),
                      child: Text(
                        'Categories (${(groups[i]['categoryIds'] as List).length})',
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        groups.removeAt(i);
                        amounts.removeAt(i).dispose();
                      }),
                      child: const Text('Remove group'),
                    ),
                  ],
                ),
              ),
            ),
          TextButton.icon(
            onPressed: () => setState(() {
              final random = Random.secure();
              groups.add({
                'id': List.generate(
                  16,
                  (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
                ).join(),
                'name': '',
                'kind': 'everyday',
                'amountMinor': '0',
                'categoryIds': <String>[],
                'rollover': 'none',
              });
              amounts.add(TextEditingController(text: '0.00'));
            }),
            icon: const Icon(Icons.add),
            label: const Text('Add group'),
          ),
          if (!widget.creating)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: monthOnly,
              onChanged: saving
                  ? null
                  : (value) => setState(() => monthOnly = value),
              title: Text(
                monthOnly ? 'Only ${widget.month}' : 'Recurring plan',
              ),
              subtitle: const Text('Each scope keeps its own draft.'),
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: saving ? null : save, child: const Text('Save')),
    ],
  );
}

class _MoveAllowance extends StatefulWidget {
  const _MoveAllowance({
    required this.client,
    required this.plan,
    required this.month,
  });
  final GreenhouseClient client;
  final Json plan;
  final String month;
  @override
  State<_MoveAllowance> createState() => _MoveAllowanceState();
}

class _MoveAllowanceState extends State<_MoveAllowance> {
  late final Json allocation;
  late final List<Json> groups;
  late String from;
  late String to;
  final amount = TextEditingController();
  bool saving = false;
  String? error;
  @override
  void initState() {
    super.initState();
    allocation =
        objects(widget.plan['overrides'])
            .where((entry) => entry['month'] == widget.month)
            .firstOrNull ??
        widget.plan;
    groups = objects(allocation['groups']);
    from = label(groups.first['id']);
    to = label(groups[1]['id']);
  }

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final match = RegExp(r'^(0|[1-9][0-9]{0,15})(?:\.([0-9]{1,2}))?$')
        .firstMatch(amount.text.trim());
    final donor = groups.where((group) => group['id'] == from).first;
    final value = match == null
        ? BigInt.zero
        : BigInt.parse(match[1]!) * BigInt.from(100) +
              BigInt.parse((match[2] ?? '').padRight(2, '0'));
    if (from == to ||
        value <= BigInt.zero ||
        value >
            (BigInt.tryParse(label(donor['amountMinor'], '')) ?? BigInt.zero)) {
      setState(
        () => error = 'Choose different groups and an amount no greater than the source allowance.',
      );
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.client.request(
        '/budget-plans/${endpoint(widget.plan['id'])}',
        method: 'PUT',
        body: {
          'name': widget.plan['name'],
          'startMonth': widget.plan['startMonth'],
          'incomeMinor': allocation['incomeMinor'],
          'expectedRevision': widget.plan['revision'],
          'month': widget.month,
          'groups': [
            for (final group in groups)
              {
                ...group,
                'amountMinor':
                    ((BigInt.tryParse(label(group['amountMinor'], '')) ??
                                BigInt.zero) +
                            (group['id'] == from
                                ? -value
                                : group['id'] == to
                                ? value
                                : BigInt.zero))
                        .toString(),
              },
          ],
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = errorMessage(failure);
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Move allowance'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Changes allowances for ${widget.month}; no bank transfer is made.',
        ),
        DropdownButtonFormField<String>(
          initialValue: from,
          decoration: const InputDecoration(labelText: 'From group'),
          items: [
            for (final group in groups)
              DropdownMenuItem(
                value: label(group['id']),
                child: Text(label(group['name'])),
              ),
          ],
          onChanged: saving ? null : (value) => setState(() => from = value!),
        ),
        DropdownButtonFormField<String>(
          initialValue: to,
          decoration: const InputDecoration(labelText: 'To group'),
          items: [
            for (final group in groups)
              DropdownMenuItem(
                value: label(group['id']),
                child: Text(label(group['name'])),
              ),
          ],
          onChanged: saving ? null : (value) => setState(() => to = value!),
        ),
        TextField(
          controller: amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount'),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: saving ? null : save,
        child: const Text('Move allowance'),
      ),
    ],
  );
}

class Insights extends StatefulWidget {
  const Insights({required this.client, super.key});
  final GreenhouseClient client;

  @override
  State<Insights> createState() => _InsightsState();
}

class _InsightsState extends State<Insights> {
  bool recurringView = true;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return LoadScreen<Json>(
      load: () => widget.client.request(
        '/insights',
        query: {
          'from': isoDay(DateTime(now.year, now.month - 5)),
          'to': isoDay(DateTime(now.year, now.month, now.day + 1)),
        },
      ),
      content: (data, _) {
        final insights = object(data['insights']);
        final recurring = objects(insights['recurringPayments']);
        final trends = objects(insights['monthlyTrend']);
        final patterns = objects(insights['spendingPatterns']);
        return [
          const Eyebrow('Last six months'),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Recurring')),
                ButtonSegment(value: false, label: Text('Cash flow')),
              ],
              selected: {recurringView},
              onSelectionChanged: (selection) =>
                  setState(() => recurringView = selection.first),
            ),
          ),
          if (recurringView) ...[
            const SectionTitle('Recurring payments'),
            if (recurring.isEmpty)
              const Panel(
                child: Text('No recurring payments detected in this period.'),
              ),
            if (recurring.isNotEmpty)
              Panel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final payment in recurring)
                      ListTile(
                        title: Text(
                          label(payment['merchant'], 'Recurring payment'),
                        ),
                        subtitle: Text(
                          '${words(payment['cadence'])} · Next expected ${humanDate(payment['nextExpectedDate'])}',
                        ),
                        trailing: Text(money(payment['latestAmount'])),
                      ),
                  ],
                ),
              ),
          ] else ...[
            const SectionTitle('Monthly cash flow'),
            if (trends.isEmpty)
              const Panel(child: Text('No monthly history available.')),
            for (final point in trends)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(humanDate(point['bucket'])),
                subtitle: Text('Income ${money(point['income'])}'),
                trailing: Text('Spent ${money(point['spending'])}'),
              ),
            if (patterns.isNotEmpty) ...[
              const SectionTitle('Spending changes'),
              for (final pattern in patterns)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(label(pattern['merchant'])),
                  subtitle: Text(
                    '${money(pattern['previousAmount'])} → ${money(pattern['currentAmount'])}',
                  ),
                ),
            ],
          ],
        ];
      },
    );
  }
}
