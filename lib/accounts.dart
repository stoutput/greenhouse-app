import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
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
    scheduleSyncCheck();
  }

  @override
  void dispose() {
    syncCheck?.cancel();
    institutionScroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    syncCheck?.cancel();
    if (state == AppLifecycleState.resumed) unawaited(widget.onReload());
  }

  @override
  void didUpdateWidget(covariant _AccountsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connections != oldWidget.connections) scheduleSyncCheck();
  }

  final institutionScroll = ScrollController();
  Timer? syncCheck;

  void scheduleSyncCheck() {
    syncCheck?.cancel();
    if (!widget.connections.any(
      (connection) => connection['health'] == 'syncing',
    )) {
      return;
    }
    syncCheck = Timer(const Duration(seconds: 5), () {
      if (mounted) unawaited(widget.onReload());
    });
  }

  String? selectedId;
  String? refreshingId;
  bool showOther = false;

  Future<void> refresh(Json connection) async {
    final id = label(connection['id']);
    setState(() => refreshingId = id);
    try {
      await widget.client.refreshConnection(id);
      if (!mounted) return;
      showMessage(context, 'Refresh queued.');
      await widget.onReload();
    } catch (error) {
      if (mounted) showMessage(context, errorMessage(error));
    } finally {
      if (mounted) setState(() => refreshingId = null);
    }
  }

  Future<void> rename(Json connection) async {
    final name = await _requestName(
      context,
      _connectionName(connection),
      title: 'Rename connection',
    );
    if (name == null || !mounted) return;
    try {
      await widget.client.request(
        '/connections/${endpoint(connection['id'])}',
        method: 'PATCH',
        body: {'customName': name},
      );
      if (mounted) await widget.onReload();
    } catch (error) {
      if (mounted) showMessage(context, errorMessage(error));
    }
  }

  Future<void> openBrowser([Json? connection]) async {
    final origin = widget.client.origin;
    if (origin == null) return;
    final uri = origin.replace(
      path: '/accounts',
      queryParameters: connection == null
          ? null
          : {'connectionId': label(connection['id'])},
    );
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The same message covers an unavailable browser and a failed launch.
    }
    if (mounted) {
      showMessage(context, 'Could not open Accounts in your browser.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final connections = widget.connections;
    final selected =
        connections.where((item) => item['id'] == selectedId).firstOrNull ??
        connections.firstOrNull;
    final linkedIds = connections.expand(_accountIds).toSet();
    final unlinked = widget.accounts
        .where((row) => !linkedIds.contains(object(row['account'])['id']))
        .toList();
    final otherSelected =
        unlinked.isNotEmpty && (showOther || selected == null);
    final ids = selected == null
        ? const <String>{}
        : _accountIds(selected).toSet();
    final visible = otherSelected
        ? unlinked
        : widget.accounts
              .where((row) => ids.contains(object(row['account'])['id']))
              .toList();
    final canManage = widget.client.permissions.canManageSharedFinances;
    final canOpenWeb = canManage && widget.client.origin != null;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Accounts', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          'Choose an institution to see its accounts and connection status.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (connections.isNotEmpty || otherSelected || canOpenWeb)
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 14),
            child: RawScrollbar(
              controller: institutionScroll,
              thumbVisibility: true,
              trackVisibility: true,
              thumbColor: theme.colorScheme.primary,
              trackColor: theme.colorScheme.outlineVariant,
              thickness: 4,
              radius: const Radius.circular(2),
              trackRadius: const Radius.circular(2),
              child: SingleChildScrollView(
                controller: institutionScroll,
                padding: const EdgeInsets.only(bottom: 12),
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (canOpenWeb)
                      _InstitutionOption(
                        name: 'Add account',
                        selected: false,
                        avatar: const Icon(Icons.add),
                        onPressed: () => openBrowser(),
                      ),
                    for (final connection in connections)
                      _InstitutionOption(
                        name: _connectionName(connection),
                        selected: !otherSelected && connection == selected,
                        status: _ConnectionStatus.of(context, connection),
                        avatar: _InstitutionAvatar(
                          connection: connection,
                          origin: widget.client.origin,
                        ),
                        onPressed: () => setState(() {
                          selectedId = label(connection['id']);
                          showOther = false;
                        }),
                      ),
                    if (unlinked.isNotEmpty)
                      _InstitutionOption(
                        name: 'Other accounts',
                        selected: otherSelected,
                        avatar: const Icon(
                          Icons.account_balance_wallet_outlined,
                        ),
                        onPressed: () => setState(() => showOther = true),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (!otherSelected && selected != null) ...[
          _ConnectionPanel(
            connection: selected,
            refreshing: refreshingId == selected['id'],
            onRefresh: canManage && refreshingId == null
                ? () => refresh(selected)
                : null,
            onRename: canManage ? () => rename(selected) : null,
            onOpenWeb: canOpenWeb ? () => openBrowser(selected) : null,
          ),
          SectionTitle(
            visible.length == 1 ? '1 account' : '${visible.length} accounts',
          ),
        ] else if (otherSelected)
          const SectionTitle('Other accounts'),
        if (visible.isEmpty)
          Panel(
            child: Text(
              selected == null
                  ? canOpenWeb
                        ? 'Add an account to see its balance and activity here.'
                        : 'No accounts yet.'
                  : 'Accounts will appear here after the connection imports them.',
            ),
          )
        else
          Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, row) in visible.indexed) ...[
                  if (index > 0)
                    const Divider(height: 1, indent: 60, endIndent: 14),
                  _AccountTile(
                    row: row,
                    onTap: () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => _AccountDetail(
                            client: widget.client,
                            summary: row,
                          ),
                        ),
                      );
                      if (context.mounted) await widget.onReload();
                    },
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

Iterable<String> _accountIds(Json connection) {
  final ids = connection['accountIds'];
  return ids is List ? ids.whereType<String>() : const [];
}

enum _ConnectionAction { rename, openWeb }

class _ConnectionStatus {
  const _ConnectionStatus(this.label, this.color);
  final String label;
  final Color color;

  static _ConnectionStatus of(
    BuildContext context,
    Json connection, {
    bool refreshing = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final amber = theme.brightness == Brightness.dark
        ? const Color(0xffffce84)
        : const Color(0xff8c5100);
    final health = connection['isPaused'] == true
        ? 'paused'
        : refreshing
        ? 'syncing'
        : connection['health'];
    return switch (health) {
      'needs_auth' => _ConnectionStatus('Reconnect needed', colors.error),
      'failed' => _ConnectionStatus('Sync failed', colors.error),
      'partial' => _ConnectionStatus('Partially synced', amber),
      'stale' => _ConnectionStatus('Out of date', amber),
      'rate_limited' => _ConnectionStatus('Rate limited', amber),
      'paused' => _ConnectionStatus('Paused', colors.onSurfaceVariant),
      'syncing' => _ConnectionStatus('Syncing', colors.primary),
      _ when connection['isPending'] == true => _ConnectionStatus(
        'Setup pending',
        amber,
      ),
      'healthy' when connection['engineId'] == 'org.greenhouse.manual' =>
        _ConnectionStatus('Manual account', colors.onSurfaceVariant),
      'healthy' when object(connection['freshness'])['partial'] == true =>
        _ConnectionStatus('Partially synced', amber),
      'healthy' when object(connection['freshness'])['stale'] == true =>
        _ConnectionStatus('Out of date', amber),
      'healthy' when _lastSync(connection) != null => _ConnectionStatus(
        'Up to date',
        colors.primary,
      ),
      _ => _ConnectionStatus('Awaiting first sync', colors.onSurfaceVariant),
    };
  }
}

DateTime? _lastSync(Json connection) => DateTime.tryParse(
  label(
    connection['lastSuccessfulSyncAt'],
    label(connection['lastSuccessfulImportAt'], ''),
  ),
)?.toLocal();

class _ConnectionPanel extends StatelessWidget {
  const _ConnectionPanel({
    required this.connection,
    required this.refreshing,
    this.onRefresh,
    this.onRename,
    this.onOpenWeb,
  });

  final Json connection;
  final bool refreshing;
  final VoidCallback? onRefresh;
  final VoidCallback? onRename;
  final VoidCallback? onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = _connectionName(connection);
    final institution = label(connection['institutionName'], name);
    final status = _ConnectionStatus.of(
      context,
      connection,
      refreshing: refreshing,
    );
    final lastSync = _lastSync(connection);
    final health = connection['health'];
    final manual = connection['engineId'] == 'org.greenhouse.manual';
    final reconnect = health == 'needs_auth' && connection['isPaused'] != true;
    final canSync =
        !manual &&
        !refreshing &&
        health != 'syncing' &&
        health != 'rate_limited' &&
        health != 'paused' &&
        connection['isPending'] != true &&
        connection['isPaused'] != true;
    final message = label(
      connection['lastErrorMessage'],
      label(object(connection['healthDetail'])['message'], ''),
    );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: theme.textTheme.titleLarge),
                    if (institution != name)
                      Text(institution, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (onRename != null || onOpenWeb != null)
                PopupMenuButton<_ConnectionAction>(
                  tooltip: 'Connection options',
                  onSelected: (action) => switch (action) {
                    _ConnectionAction.rename => onRename?.call(),
                    _ConnectionAction.openWeb => onOpenWeb?.call(),
                  },
                  itemBuilder: (_) => [
                    if (onRename != null)
                      const PopupMenuItem(
                        value: _ConnectionAction.rename,
                        child: Text('Rename connection'),
                      ),
                    if (onOpenWeb != null)
                      const PopupMenuItem(
                        value: _ConnectionAction.openWeb,
                        child: Text('Manage in browser'),
                      ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _StatusDot(status.color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  status.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: status.color,
                  ),
                ),
              ),
            ],
          ),
          if (lastSync != null || !manual) ...[
            const SizedBox(height: 5),
            Text(
              lastSync == null
                  ? 'No successful sync yet'
                  : 'Last synced ${DateFormat.yMMMd().add_jm().format(lastSync)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (message.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: status.color),
            ),
          ],
          if (reconnect && onOpenWeb != null) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onOpenWeb,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Reconnect in browser'),
            ),
          ] else if (canSync && onRefresh != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onRefresh,
              icon: const Icon(Icons.sync),
              label: const Text('Sync now'),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    child: const SizedBox.square(dimension: 8),
  );
}

class _InstitutionOption extends StatelessWidget {
  const _InstitutionOption({
    required this.name,
    required this.selected,
    required this.avatar,
    required this.onPressed,
    this.status,
  });

  final String name;
  final bool selected;
  final Widget avatar;
  final VoidCallback onPressed;
  final _ConnectionStatus? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: status == null ? name : '$name, ${status!.label}',
      onTap: onPressed,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            width: 92,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 9, 4, 5),
              child: Column(
                children: [
                  Stack(
                    children: [
                      AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        width: 60,
                        height: 60,
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected
                              ? colors.primaryContainer
                              : colors.surfaceContainer,
                          border: Border.all(
                            color: selected
                                ? colors.primary
                                : colors.outlineVariant,
                            width: selected ? 2 : 1,
                          ),
                          boxShadow: selected
                              ? [
                                  BoxShadow(
                                    color: colors.primary.withValues(
                                      alpha: .26,
                                    ),
                                    blurRadius: 14,
                                    spreadRadius: 2,
                                  ),
                                ]
                              : const [],
                        ),
                        child: ClipOval(child: Center(child: avatar)),
                      ),
                      if (status case final status?)
                        Positioned(
                          right: 1,
                          bottom: 1,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.surface,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: _StatusDot(status.color),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _connectionName(Json connection) => label(
  connection['customName'],
  label(
    connection['institutionName'],
    label(connection['displayName'], 'Connection'),
  ),
);

class _InstitutionAvatar extends StatelessWidget {
  const _InstitutionAvatar({required this.connection, required this.origin});
  final Json connection;
  final Uri? origin;
  @override
  Widget build(BuildContext context) {
    final initial = Text(
      _connectionName(connection).characters.first.toUpperCase(),
      style: Theme.of(context).textTheme.titleLarge,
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
            width: 48,
            height: 48,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => initial,
          );
        } catch (_) {}
      } else {
        final resolved = uri == null ? null : origin?.resolveUri(uri) ?? uri;
        if (resolved != null && resolved.scheme == 'https') {
          image = Image.network(
            resolved.toString(),
            width: 48,
            height: 48,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => initial,
          );
        }
      }
    }
    return SizedBox.square(dimension: 48, child: Center(child: image));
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, kind) = switch (account['kind']) {
      'credit-card' => (Icons.credit_card_outlined, 'Credit card'),
      'investment' => (Icons.show_chart, 'Investment'),
      'loan' => (Icons.request_quote_outlined, 'Loan'),
      'depository' when account['subtype'] == 'savings' => (
        Icons.savings_outlined,
        'Savings account',
      ),
      'depository' when account['subtype'] == 'checking' => (
        Icons.account_balance_outlined,
        'Checking account',
      ),
      'depository' => (Icons.account_balance_outlined, 'Bank account'),
      _ => (Icons.account_balance_wallet_outlined, 'Account'),
    };
    final mask = label(account['mask'], '');
    final amount = balance?['amount'];
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: colors.secondaryContainer,
                foregroundColor: colors.onSecondaryContainer,
                child: Icon(icon, size: 19),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label(account['displayName'], 'Account'),
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      [
                        kind,
                        if (mask.isNotEmpty) '••$mask',
                        if (account['isClosed'] == true) 'Closed',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Text(
                  amount == null
                      ? 'Balance unavailable'
                      : moneyWithCurrency(amount),
                  textAlign: TextAlign.end,
                  style: amount == null
                      ? theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        )
                      : theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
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
          final balances = objects(data['balances']);
          final preferred = item['kind'] == 'investment'
              ? 'investment-value'
              : 'current';
          final featured =
              balances
                  .where((balance) => balance['balanceType'] == preferred)
                  .firstOrNull ??
              balances
                  .where((balance) => balance['balanceType'] == 'current')
                  .firstOrNull;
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
                  if (featured != null) ...[
                    const SizedBox(height: 20),
                    Eyebrow(
                      featured['balanceType'] == 'investment-value'
                          ? 'Investment value'
                          : 'Current balance',
                    ),
                    const SizedBox(height: 6),
                    Text(
                      moneyWithCurrency(featured['amount']),
                      style: Theme.of(context).textTheme.displaySmall,
                    ),
                  ],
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
                trailing: Text(moneyWithCurrency(balance['amount'])),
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

Future<String?> _requestName(
  BuildContext context,
  String initial, {
  String title = 'Rename account',
}) async {
  var name = initial;
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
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
