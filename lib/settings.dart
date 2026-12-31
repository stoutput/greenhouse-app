import 'package:flutter/material.dart';

import 'app_lock.dart';
import 'ambient_lighting.dart';
import 'companion_navigation.dart';
import 'finance_widgets.dart';
import 'overview.dart';
import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';

class CompanionSettings extends StatefulWidget {
  const CompanionSettings({
    required this.client,
    required this.owner,
    required this.mode,
    required this.onTheme,
    required this.appLock,
    required this.onLockEnabled,
    required this.onSessionEnded,
    required this.defaultOverviewTab,
    required this.onDefaultOverviewTab,
    required this.defaultPage,
    required this.defaultOptions,
    required this.onDefaultPage,
    super.key,
  });
  final AppLock appLock;
  final Future<void> Function(bool) onLockEnabled;
  final GreenhouseClient client;
  final HouseholdIdentity owner;
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onTheme;
  final ValueChanged<bool> onSessionEnded;
  final String defaultOverviewTab;
  final ValueChanged<String> onDefaultOverviewTab;
  final String defaultPage;
  final List<(String, String)> defaultOptions;
  final ValueChanged<String> onDefaultPage;

  @override
  State<CompanionSettings> createState() => _CompanionSettingsState();
}

class _CompanionSettingsState extends State<CompanionSettings> {
  late final tabs = widget.client
      .request('/dashboard/layout')
      .then(overviewTabs);
  bool busy = false;

  Future<void> apply(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showMessage(context, errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> unlink() async {
    final host = widget.client.origin?.host ?? 'this instance';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Unlink this device?'),
        content: Text(
          'This signs this device out of $host and returns you to instance setup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    await apply(() async {
      final revoked = await widget.client.disconnect();
      if (mounted) widget.onSessionEnded(revoked);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: FinanceList(
      children: [
        const SectionTitle('Account and instance'),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Eyebrow('Connected instance'),
              const SizedBox(height: 8),
              Text(
                widget.client.origin?.host ?? 'GreenHouse',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(widget.owner.displayName ?? widget.owner.email),
              const SizedBox(height: 4),
              Eyebrow('Household role · ${widget.owner.role.name}'),
            ],
          ),
        ),
        if (!widget.owner.permissions.canManageSharedFinances)
          const Panel(
            child: Text(
              'Household finances are read-only in the mobile app for this role. Manage invitations and household access in GreenHouse on the web.',
            ),
          ),
        const SectionTitle('Appearance'),
        DropdownButtonFormField<ThemeMode>(
          initialValue: widget.mode,
          decoration: const InputDecoration(labelText: 'Theme'),
          items: const [
            DropdownMenuItem(
              value: ThemeMode.system,
              child: Text('System default'),
            ),
            DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
            DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
          ],
          onChanged: (value) {
            if (value != null) widget.onTheme(value);
          },
        ),
        if (AmbientLightingScope.maybeOf(context) case final lighting?)
          SwitchListTile(
            title: const Text('Ambient daylight and moonlight'),
            subtitle: const Text(
              'A subtle light ray effect that follows the time of day.',
            ),
            value: lighting.enabled,
            onChanged: lighting.onChanged,
          ),
        const SectionTitle('Navigation defaults'),
        DropdownButtonFormField<String>(
          initialValue:
              widget.defaultOptions.any((item) => item.$1 == widget.defaultPage)
              ? widget.defaultPage
              : CompanionPage.overview,
          decoration: const InputDecoration(labelText: 'Default page'),
          items: [
            for (final (value, title) in widget.defaultOptions)
              DropdownMenuItem(value: value, child: Text(title)),
          ],
          onChanged: (value) {
            if (value != null) widget.onDefaultPage(value);
          },
        ),
        const SizedBox(height: 12),
        FutureBuilder<Map<String, String>>(
          future: tabs,
          builder: (context, snapshot) {
            final options = snapshot.data ?? overviewTabs({});
            return DropdownButtonFormField<String>(
              key: ValueKey(snapshot.hasData),
              isExpanded: true,
              initialValue: options.containsKey(widget.defaultOverviewTab)
                  ? widget.defaultOverviewTab
                  : summaryTab,
              decoration: const InputDecoration(
                labelText: 'Default overview tab',
              ),
              items: [
                for (final entry in options.entries)
                  DropdownMenuItem(
                    value: entry.key,
                    child: Text(entry.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: options.length < 2
                  ? null
                  : (value) {
                      if (value != null) widget.onDefaultOverviewTab(value);
                    },
            );
          },
        ),
        const SectionTitle('Device and security'),
        Panel(
          padding: EdgeInsets.zero,
          child: Material(
            color: Colors.transparent,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Lock GreenHouse when navigating away'),
                  subtitle: const Text(
                    'Require biometrics or your PIN when you return.',
                  ),
                  value: widget.appLock.enabled,
                  onChanged: busy
                      ? null
                      : (value) => apply(() => widget.onLockEnabled(value)),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                ListTile(
                  title: const Text('Biometric unlock'),
                  subtitle: Text(
                    widget.client.hasBiometricSession
                        ? 'Enabled automatically. Enrollment changes require password sign-in.'
                        : 'Enroll a supported biometric in device settings to enable this automatically.',
                  ),
                  trailing: Icon(
                    widget.client.hasBiometricSession
                        ? Icons.fingerprint
                        : Icons.fingerprint_outlined,
                  ),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                SwitchListTile(
                  title: const Text('Push notifications'),
                  subtitle: Text(
                    widget.client.pushAvailable
                        ? 'Receive GreenHouse alerts on this device.'
                        : 'Push is unavailable on this build.',
                  ),
                  value: widget.client.pushEnabled,
                  onChanged: busy || !widget.client.pushAvailable
                      ? null
                      : (value) => apply(() async {
                          if (!await widget.client.setPushEnabled(value) &&
                              context.mounted) {
                            showMessage(
                              context,
                              'Could not update push notifications. Check permissions and server setup.',
                            );
                          }
                        }),
                ),
              ],
            ),
          ),
        ),
        const SectionTitle('Session'),
        OutlinedButton(
          onPressed: busy
              ? null
              : () => apply(() async {
                  final revoked = await widget.client.signOut();
                  if (mounted) widget.onSessionEnded(revoked);
                }),
          child: const Text('Sign out'),
        ),
        TextButton.icon(
          onPressed: busy ? null : unlink,
          icon: const Icon(Icons.link_off),
          label: const Text('Unlink device'),
        ),
        TextButton(
          onPressed: () =>
              showLicensePage(context: context, applicationName: 'GreenHouse'),
          child: const Text('Open-source licenses'),
        ),
        if (busy) const LinearProgressIndicator(),
      ],
    ),
  );
}
