import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'finance_widgets.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';
import 'transactions.dart';

class Accounts extends StatelessWidget {
  const Accounts({required this.client, super.key});
  final GreenhouseClient client;

  @override
  Widget build(BuildContext context) => LoadScreen<(Json, Json)>(
    load: () async {
      final data = await Future.wait<Json>([
        client.request('/accounts'),
        client.request('/connections'),
      ]);
      return (data[0], data[1]);
    },
    content: (data, reload) => [
      _AccountsContent(
        client: client,
        accounts: objects(data.$1['items']),
        connections: objects(data.$2['items']),
        onReload: reload,
      ),
    ],
  );
}

class _AccountsContent extends StatefulWidget {
  const _AccountsContent({
    required this.client,
    required this.accounts,
    required this.connections,
    required this.onReload,
  });

  final GreenhouseClient client;
  final List<Json> accounts;
  final List<Json> connections;
  final Future<void> Function() onReload;

  @override
  State<_AccountsContent> createState() => _AccountsContentState();
}

class _AccountsContentState extends State<_AccountsContent>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.onReload());
  }

  String? selectedId;
  bool refreshing = false;

  @override
  Widget build(BuildContext context) {
    final connections = widget.connections;
    final selected =
        connections.where((item) => item['id'] == selectedId).firstOrNull ??
        connections.firstOrNull;
    final ids = selected?['accountIds'] is List
        ? (selected!['accountIds'] as List).toSet()
        : <dynamic>{};
    final accounts = selected == null
        ? <Json>[]
        : widget.accounts
              .where((row) => ids.contains(object(row['account'])['id']))
              .toList();
    final unlinked = widget.accounts
        .where(
          (row) => !connections.any(
            (connection) =>
                connection['accountIds'] is List &&
                (connection['accountIds'] as List).contains(
                  object(row['account'])['id'],
                ),
          ),
        )
        .toList();
    final showUnlinked =
        selectedId == '__unlinked' || (selected == null && unlinked.isNotEmpty);
    final visible = showUnlinked ? unlinked : accounts;
    final canManage = widget.client.permissions.canManageSharedFinances;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Eyebrow('Linked and manual'),
        const SectionTitle('Your accounts'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final connection in connections)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    selected:
                        !showUnlinked && connection['id'] == selected?['id'],
                    avatar: _InstitutionAvatar(
                      connection: connection,
                      origin: widget.client.origin,
                    ),
                    label: Text(_connectionName(connection)),
                    onSelected: (_) =>
                        setState(() => selectedId = label(connection['id'])),
                  ),
                ),
              if (unlinked.isNotEmpty)
                ChoiceChip(
                  selected: showUnlinked,
                  avatar: const CircleAvatar(
                    child: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  label: const Text('Other accounts'),
                  onSelected: (_) => setState(() => selectedId = '__unlinked'),
                ),
            ],
          ),
        ),
        if (!showUnlinked && selected != null) ...[
          const SizedBox(height: 16),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _connectionName(selected),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 5),
                Text(
                  [
                    label(selected['institutionName'], 'Institution'),
                    selected['isPaused'] == true
                        ? 'Paused'
                        : words(selected['health']),
                    if (selected['lastSuccessfulImportAt'] != null)
                      'Synced ${humanDate(selected['lastSuccessfulImportAt'])}',
                  ].join(' · '),
                ),
                if (object(selected['healthDetail'])['message'] is String)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      label(object(selected['healthDetail'])['message']),
                    ),
                  ),
                if (canManage)
                  TextButton.icon(
                    onPressed: refreshing || selected['health'] == 'syncing'
                        ? null
                        : () async {
                            setState(() => refreshing = true);
                            try {
                              await widget.client.refreshConnection(
                                label(selected['id']),
                              );
                              if (context.mounted) {
                                showMessage(context, 'Refresh queued.');
                              }
                              await widget.onReload();
                            } catch (error) {
                              if (context.mounted) {
                                showMessage(context, errorMessage(error));
                              }
                            } finally {
                              if (mounted) setState(() => refreshing = false);
                            }
                          },
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh connection'),
                  ),
                if (canManage)
                  TextButton.icon(
                    onPressed: () async {
                      final name = await _requestName(
                        context,
                        label(
                          selected['customName'],
                          _connectionName(selected),
                        ),
                      );
                      if (name == null || !context.mounted) return;
                      try {
                        await widget.client.request(
                          '/connections/${endpoint(selected['id'])}',
                          method: 'PATCH',
                          body: {'customName': name},
                        );
                        await widget.onReload();
                      } catch (error) {
                        if (context.mounted) {
                          showMessage(context, errorMessage(error));
                        }
                      }
                    },
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Rename connection'),
                  ),
              ],
            ),
          ),
        ],
        if (visible.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Panel(
              child: Text('No accounts available for this connection.'),
            ),
          ),
        for (final row in visible) ...[
          const SizedBox(height: 8),
          Panel(
            padding: EdgeInsets.zero,
            child: _AccountTile(
              row: row,
              onTap: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        _AccountDetail(client: widget.client, summary: row),
                  ),
                );
                if (context.mounted) await widget.onReload();
              },
            ),
          ),
        ],
        if (canManage && widget.client.origin != null) ...[
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: () async {
              final uri = widget.client.origin!.replace(
                path: '/accounts',
                queryParameters: selected == null || showUnlinked
                    ? null
                    : {'connectionId': label(selected['id'])},
              );
              try {
                if (!await launchUrl(
                      uri,
                      mode: LaunchMode.externalApplication,
                    ) &&
                    context.mounted) {
                  showMessage(
                    context,
                    'Could not open the browser. Visit $uri to add or reconnect an account.',
                  );
                }
              } catch (_) {
                if (context.mounted) {
                  showMessage(
                    context,
                    'Could not open the browser. Visit $uri to add or reconnect an account.',
                  );
                }
              }
            },
            icon: const Icon(Icons.open_in_browser),
            label: const Text('Add or reconnect in browser'),
          ),
        ],
      ],
    );
  }
}

String _connectionName(Json connection) => label(
  connection['customName'],
  label(connection['institutionName'], 'Connection'),
);

class _InstitutionAvatar extends StatelessWidget {
  const _InstitutionAvatar({required this.connection, required this.origin});
  final Json connection;
  final Uri? origin;
  @override
  Widget build(BuildContext context) {
    final initial = Text(
      _connectionName(connection).substring(0, 1).toUpperCase(),
    );
    final raw = connection['institutionImageUrl'];
    Widget image = initial;
    if (raw is String && raw.length <= 1400000) {
      final uri = Uri.tryParse(raw);
      final data = uri?.data;
      if (data != null &&
          [
            'image/png',
            'image/jpeg',
            'image/gif',
            'image/webp',
          ].contains(data.mimeType)) {
        try {
          image = Image.memory(
            data.contentAsBytes(),
            width: 32,
            height: 32,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => initial,
          );
        } catch (_) {}
      } else {
        final resolved = origin?.resolve(raw);
        if (resolved != null && resolved.scheme == 'https') {
          image = Image.network(
            resolved.toString(),
            width: 32,
            height: 32,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => initial,
          );
        }
      }
    }
    return CircleAvatar(child: ClipOval(child: image));
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({required this.row, required this.onTap});
  final Json row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final account = object(row['account']);
    final balances = objects(row['balances']);
    final preferred = account['kind'] == 'investment'
        ? 'investment-value'
        : 'current';
    final balance =
        balances
            .where((item) => item['balanceType'] == preferred)
            .firstOrNull ??
        balances.where((item) => item['balanceType'] == 'current').firstOrNull;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        leading: const Icon(Icons.account_balance_wallet_outlined),
        title: Text(label(account['displayName'], 'Account')),
        subtitle: Text(
          [
            label(row['connectionName'], words(account['kind'])),
            if (account['mask'] != null) '••${account['mask']}',
          ].join(' · '),
        ),
        trailing: Text(
          moneyWithCurrency(balance?['amount']),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onTap: onTap,
      ),
    );
  }
}

class _AccountDetail extends StatelessWidget {
  const _AccountDetail({required this.client, required this.summary});
  final GreenhouseClient client;
  final Json summary;

  @override
  Widget build(BuildContext context) {
    final account = object(summary['account']);
    final id = endpoint(account['id']);
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: LoadScreen<Json>(
        load: () => client.request('/accounts/$id'),
        content: (data, reload) {
          final item = object(data['account']);
          return [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Eyebrow(words(item['kind'])),
                  const SizedBox(height: 7),
                  Text(
                    label(item['displayName'], 'Account'),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(label(data['connectionName'], 'Manual account')),
                ],
              ),
            ),
            const SectionTitle('Reported balances'),
            if (objects(data['balances']).isEmpty)
              const Panel(child: Text('No balances available.')),
            for (final balance in objects(data['balances']))
              ListTile(
                title: Text(words(balance['balanceType'])),
                subtitle: Text('Observed ${humanDate(balance['observedAt'])}'),
                trailing: Text(money(balance['amount'])),
              ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Account activity')),
                    body: Activity(
                      client: client,
                      initialQuery: {'accountIds': label(item['id'])},
                    ),
                  ),
                ),
              ),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('View transactions'),
            ),
            if (client.permissions.canManageSharedFinances)
              OutlinedButton(
                onPressed: () async {
                  final name = await _requestName(
                    context,
                    label(item['displayName'], ''),
                  );
                  if (name == null || !context.mounted) return;
                  try {
                    await client.request(
                      '/accounts/$id/name',
                      method: 'PATCH',
                      body: {
                        'displayName': name,
                        'expectedRevision': item['revision'],
                      },
                    );
                    if (context.mounted) await reload();
                  } catch (e) {
                    if (context.mounted) showMessage(context, errorMessage(e));
                  }
                },
                child: const Text('Rename account'),
              ),
          ];
        },
      ),
    );
  }
}

Future<String?> _requestName(BuildContext context, String initial) async {
  var name = initial;
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Rename account'),
      content: TextFormField(
        initialValue: initial,
        autofocus: true,
        maxLength: 200,
        onChanged: (value) => name = value,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (name.trim().isNotEmpty) Navigator.pop(dialog, name.trim());
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
