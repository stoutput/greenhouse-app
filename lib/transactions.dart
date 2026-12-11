import 'package:flutter/material.dart';

import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';
import 'transaction_filters.dart';

String transactionTitle(Json row) {
  final fact = object(row['transaction']);
  return label(fact['merchantName'], label(fact['description'], 'Transaction'));
}

class TransactionTile extends StatelessWidget {
  const TransactionTile({
    required this.row,
    required this.onTap,
    this.showDate = true,
    super.key,
  });
  final Json row;
  final VoidCallback onTap;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final fact = object(row['transaction']);
    final incoming = (minor(fact['amount']) ?? BigInt.zero) > BigInt.zero;
    final color = Theme.of(context).colorScheme.primary;
    final subtitle = [
      if (showDate) humanDate(fact['postedDate'] ?? fact['date']),
      label(row['categoryName'], 'Uncategorized'),
      if (fact['isPending'] == true) 'Pending',
    ].join(' · ');
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: .12),
        foregroundColor: color,
        child: Icon(
          incoming ? Icons.south_east_rounded : Icons.north_east_rounded,
          size: 19,
        ),
      ),
      title: Text(
        transactionTitle(row),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Text(
        money(fact['amount']),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: incoming ? color : null,
        ),
      ),
      onTap: onTap,
    );
  }
}

class Activity extends StatefulWidget {
  const Activity({
    required this.client,
    this.initialQuery = const {},
    super.key,
  });
  final GreenhouseClient client;
  final Map<String, Object> initialQuery;

  @override
  State<Activity> createState() => _ActivityState();
}

class _ActivityState extends State<Activity> {
  late final search = TextEditingController(
    text: label(widget.initialQuery['search'], ''),
  );
  final scroll = ScrollController();
  late Map<String, Object> filters = {...widget.initialQuery}..remove('search');
  late String appliedSearch = search.text;
  List<Json> rows = [];
  String? cursor;
  String? error;
  bool busy = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    scroll.addListener(loadNearEnd);
    load();
  }

  @override
  void dispose() {
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  void loadNearEnd() {
    if (mounted &&
        !busy &&
        error == null &&
        cursor != null &&
        scroll.hasClients &&
        scroll.position.hasContentDimensions &&
        scroll.position.extentAfter < 450) {
      load(more: true);
    }
  }

  Future<void> load({bool more = false, bool reset = false}) async {
    final next = cursor;
    if (more && (busy || next == null)) return;
    final current = ++generation;
    setState(() {
      busy = true;
      error = null;
      if (!more) cursor = null;
      if (reset) rows = [];
    });
    if (reset && scroll.hasClients) scroll.jumpTo(0);
    try {
      final data = await widget.client.request(
        '/transactions',
        query: {
          ...filters,
          'limit': '40',
          if (appliedSearch.isNotEmpty) 'search': appliedSearch,
          if (more) 'cursor': next!,
        },
      );
      if (!mounted || current != generation) return;
      final receivedCursor = data['nextCursor'] as String?;
      setState(() {
        rows = [if (more) ...rows, ...objects(data['items'])];
        cursor = receivedCursor == next && more ? null : receivedCursor;
      });
    } catch (e) {
      if (mounted && current == generation) {
        setState(() => error = errorMessage(e));
      }
    } finally {
      if (mounted && current == generation) {
        setState(() => busy = false);
        WidgetsBinding.instance.addPostFrameCallback((_) => loadNearEnd());
      }
    }
  }

  void applySearch() {
    FocusScope.of(context).unfocus();
    appliedSearch = search.text.trim();
    load(reset: true);
  }

  Future<void> openFilters() async {
    final updated = await Navigator.push<Map<String, Object>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            TransactionFilters(client: widget.client, initial: filters),
      ),
    );
    if (!mounted || updated == null) return;
    filters = updated;
    load(reset: true);
  }

  int get activeFilterCount =>
      filters.keys.where((key) => key != 'direction').length;

  Widget controls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: search,
              maxLength: 128,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => applySearch(),
              decoration: InputDecoration(
                labelText: 'Search transactions',
                counterText: '',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: applySearch,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: 'Filters and sort',
            onPressed: openFilters,
            icon: Badge(
              isLabelVisible: activeFilterCount > 0,
              label: Text('$activeFilterCount'),
              child: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          for (final (value, text) in [
            (null, 'All'),
            ('incoming', 'Incoming'),
            ('outgoing', 'Outgoing'),
          ])
            ChoiceChip(
              label: Text(text),
              selected: filters['direction'] == value,
              onSelected: (_) {
                if (value == null) {
                  filters.remove('direction');
                } else {
                  filters['direction'] = value;
                }
                load(reset: true);
              },
            ),
        ],
      ),
      const SizedBox(height: 10),
    ],
  );

  Widget footer() {
    if (busy) return const LinearProgressIndicator();
    if (error case final message?) {
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            TextButton(
              onPressed: () => load(more: cursor != null),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    if (rows.isEmpty) {
      return const Panel(child: Text('No matching transactions.'));
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) => FinanceList.builder(
    controller: scroll,
    onRefresh: load,
    itemCount: rows.length + 2,
    itemBuilder: (context, index) {
      if (index == 0) return controls();
      if (index > rows.length) return footer();
      final row = rows[index - 1];
      final theme = Theme.of(context).colorScheme;
      final date =
          object(row['transaction'])['postedDate'] ??
          object(row['transaction'])['date'];
      final previous = index > 1
          ? object(rows[index - 2]['transaction'])
          : null;
      final previousDate = previous == null
          ? null
          : previous['postedDate'] ?? previous['date'];
      final dateSorted =
          !filters.containsKey('sortBy') ||
          filters['sortBy'] == '' ||
          filters['sortBy'] == 'postedAt';
      final hasDate = DateTime.tryParse(label(date, '')) != null;
      final startsGroup =
          dateSorted && hasDate && (index == 1 || date != previousDate);
      final next = index < rows.length
          ? object(rows[index]['transaction'])
          : null;
      final nextDate = next == null ? null : next['postedDate'] ?? next['date'];
      final endsGroup =
          index == rows.length || (dateSorted && date != nextDate);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (startsGroup)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: Eyebrow(humanDate(date)),
            ),
          Material(
            color: theme.surfaceContainer,
            borderRadius: BorderRadius.vertical(
              top: index == 1 || startsGroup
                  ? const Radius.circular(20)
                  : Radius.zero,
              bottom: endsGroup ? const Radius.circular(20) : Radius.zero,
            ),
            child: TransactionTile(
              row: row,
              showDate: !dateSorted || !hasDate,
              onTap: () async {
                if (await openTransaction(context, widget.client, row) &&
                    mounted) {
                  await load();
                }
              },
            ),
          ),
        ],
      );
    },
  );
}

Future<bool> openTransaction(
  BuildContext context,
  GreenhouseClient client,
  Json row,
) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _TransactionDetail(client: client, row: row),
      ),
    ) ??
    false;

class _TransactionDetail extends StatefulWidget {
  const _TransactionDetail({required this.client, required this.row});
  final GreenhouseClient client;
  final Json row;

  @override
  State<_TransactionDetail> createState() => _TransactionDetailState();
}

class _TransactionDetailState extends State<_TransactionDetail> {
  late final Json fact = object(widget.row['transaction']);
  late final Json annotation = object(widget.row['annotation']);
  late final TextEditingController notes = TextEditingController(
    text: label(annotation['notes'], ''),
  );
  late String category = label(annotation['categoryId'], '');
  late bool excluded = annotation['isExcluded'] == true;
  late bool reviewed = annotation['reviewState'] == 'reviewed';
  late final Future<Json> categories = widget.client.request('/categories');
  bool saving = false;

  @override
  void dispose() {
    notes.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() => saving = true);
    try {
      await widget.client.request(
        '/transactions/${endpoint(fact['id'])}/annotation',
        method: 'PATCH',
        body: {
          'expectedRevision': annotation['revision'] ?? 0,
          if (category != label(annotation['categoryId'], ''))
            'categoryId': category.isEmpty ? null : category,
          'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
          'isExcluded': excluded,
          if (reviewed != (annotation['reviewState'] == 'reviewed'))
            'reviewState': reviewed ? 'reviewed' : 'none',
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMessage(context, errorMessage(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Transaction')),
    body: FinanceList(
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Eyebrow(words(fact['status'])),
              const SizedBox(height: 6),
              Text(
                money(fact['amount']),
                style: Theme.of(context).textTheme.displaySmall,
              ),
              const SizedBox(height: 8),
              Text(
                transactionTitle(widget.row),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                '${label(object(widget.row['account'])['displayName'])} · ${humanDate(fact['postedDate'] ?? fact['date'])}',
              ),
            ],
          ),
        ),
        const SectionTitle('Details'),
        if (!widget.client.permissions.canManageSharedFinances)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Transaction details are read-only for your household role.',
                ),
                const SizedBox(height: 10),
                Text(
                  'Category: ${label(widget.row['categoryName'], label(annotation['categoryId'], 'Automatic'))}',
                ),
                Text('Notes: ${label(annotation['notes'], 'None')}'),
                Text(
                  'Excluded from spending: ${annotation['isExcluded'] == true ? 'Yes' : 'No'}',
                ),
                Text(
                  'Review status: ${annotation['reviewState'] == 'reviewed' ? 'Reviewed' : 'Not reviewed'}',
                ),
              ],
            ),
          ),
        if (widget.client.permissions.canManageSharedFinances) ...[
          FutureBuilder<Json>(
            future: categories,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                  'Categories unavailable. ${errorMessage(snapshot.error!)}',
                );
              }
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final choices = objects(snapshot.data!['data']);
              return DropdownButtonFormField<String>(
                initialValue: category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Automatic category'),
                  ),
                  for (final choice in choices)
                    DropdownMenuItem(
                      value: label(choice['id']),
                      child: Text(label(choice['name'])),
                    ),
                  if (category.isNotEmpty &&
                      !choices.any((choice) => choice['id'] == category))
                    DropdownMenuItem(
                      value: category,
                      child: Text(
                        label(widget.row['categoryName'], 'Current category'),
                      ),
                    ),
                ],
                onChanged: saving
                    ? null
                    : (value) => setState(() => category = value ?? ''),
              );
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: notes,
            enabled: !saving,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Notes',
              alignLabelWithHint: true,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Exclude from spending'),
            value: excluded,
            onChanged: saving
                ? null
                : (value) => setState(() => excluded = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Mark as reviewed'),
            value: reviewed,
            onChanged: saving
                ? null
                : (value) => setState(() => reviewed = value),
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(saving ? 'Saving…' : 'Save changes'),
          ),
        ],
      ],
    ),
  );
}
