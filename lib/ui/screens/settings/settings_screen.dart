import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../data/services/calendar_integration_service.dart';
import '../../../data/services/database_service.dart';
import '../../../domain/models/user_profile.dart';
import '../../../state/app_state.dart';
import '../../../state/auth_state.dart';
import '../../../state/integration_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/duration_wheel_picker.dart';
import 'auto_scheduled_tasks_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _showPasswordHelpDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Account access'),
        content: const Text(
          'Tasker does not send automated reset emails.\n\n'
          'Sign in with Google or Microsoft SSO, or ask an admin to update your password in PocketBase (/_/).',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.5),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _showEditProfileDialog(BuildContext context, WidgetRef ref) {
    final profile = ref.read(profileProvider);
    final authUser = ref.read(authProvider);
    final nameController = TextEditingController(
      text: profile.displayName.isNotEmpty ? profile.displayName : (authUser?.displayName ?? ''),
    );
    final emailController = TextEditingController(
      text: authUser?.email ?? profile.email,
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit profile'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Display name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: emailController,
              readOnly: true,
              decoration: const InputDecoration(
                labelText: 'Email (managed in PocketBase)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final nextName = nameController.text.trim();
              if (nextName.isEmpty) return;
              final nav = Navigator.of(ctx);
              final messenger = ScaffoldMessenger.of(context);
              try {
                await ref.read(authProvider.notifier).updateDisplayName(nextName);
                if (ctx.mounted) nav.pop();
                messenger.showSnackBar(
                  const SnackBar(content: Text('Profile updated')),
                );
              } catch (e) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text('Update failed: ${e.toString().replaceFirst("Exception: ", "")}'),
                  ),
                );
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showServerUrlDialog(BuildContext context, WidgetRef ref) {
    final currentUrl = ref.read(databaseServiceProvider).serverUrl;
    final urlController = TextEditingController(text: currentUrl);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Base URL of your PocketBase server, such as https://1-2-3-4.sslip.io',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlController,
              decoration: const InputDecoration(
                labelText: 'Server URL',
                hintText: 'https://1-2-3-4.sslip.io',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final nextUrl = urlController.text.trim();
              if (!nextUrl.startsWith('http://') && !nextUrl.startsWith('https://')) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('URL must start with https:// or http://')),
                );
                return;
              }
              await ref.read(authProvider.notifier).updateServerUrl(nextUrl);
              final user = ref.read(authProvider);
              if (user != null) {
                await ref.read(databaseServiceProvider).performCloudSync(userId: user.id);
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Save & sync'),
          ),
        ],
      ),
    );
  }

  Future<void> _connectIntegration(BuildContext context, WidgetRef ref, String provider) async {
    try {
      await ref.read(connectedAccountsProvider.notifier).connectProvider(provider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Complete ${provider == "google" ? "Google" : "Microsoft"} sign-in in your browser, then return here',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _showGoogleCalendarsDialog(
    BuildContext context,
    WidgetRef ref, {
    String? accountId,
    String? accountEmail,
  }) async {
    final calSvc = ref.read(calendarIntegrationServiceProvider);
    List<GoogleCalendarInfo> calendars;
    try {
      calendars = accountId != null && accountId.isNotEmpty
          ? await calSvc.fetchAccountCalendars(accountId)
          : await calSvc.fetchGoogleCalendars();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load Google calendars: $e')),
        );
      }
      return;
    }
    if (!context.mounted) return;

    final selected = calendars.where((c) => c.selected).map((c) => c.id).toSet();
    if (selected.isEmpty && calendars.isNotEmpty) {
      final primary = calendars.firstWhere((c) => c.primary, orElse: () => calendars.first);
      selected.add(primary.id);
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            accountEmail != null && accountEmail.isNotEmpty
                ? 'Calendars ($accountEmail)'
                : 'Select Google Calendars',
          ),
          content: SizedBox(
            width: 420,
            child: calendars.isEmpty
                ? const Text('No calendars found on this Google account.')
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: calendars.length,
                    itemBuilder: (_, idx) {
                      final cal = calendars[idx];
                      return CheckboxListTile(
                        value: selected.contains(cal.id),
                        title: Text(cal.summary.isNotEmpty ? cal.summary : cal.id, style: const TextStyle(fontSize: 13)),
                        subtitle: cal.primary ? const Text('Primary calendar', style: TextStyle(fontSize: 11, color: AppColors.primary)) : null,
                        onChanged: (checked) {
                          setDialogState(() {
                            if (checked == true) {
                              selected.add(cal.id);
                            } else if (selected.length > 1) {
                              selected.remove(cal.id);
                            }
                          });
                        },
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: calendars.isEmpty
                  ? null
                  : () async {
                      Navigator.of(ctx).pop();
                      if (accountId != null && accountId.isNotEmpty) {
                        await calSvc.updateConnectedAccount(accountId, calendarIds: selected.toList());
                      } else {
                        await calSvc.saveGoogleCalendars(selected.toList());
                      }
                      await ref.read(connectedAccountsProvider.notifier).syncNow();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Updated calendars & synced events')),
                        );
                      }
                    },
              child: const Text('Save & sync'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomLeadTimeDialog(BuildContext context, WidgetRef ref, int currentMinutes) async {
    final controller = TextEditingController(text: '$currentMinutes');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom reminder lead time'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Minutes before due time',
            hintText: 'e.g. 45',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final parsed = int.tryParse(controller.text.trim());
              if (parsed != null && parsed >= 0 && parsed <= 20160) {
                ref.read(profileProvider.notifier).updateSettings(notifyPriorMinutes: parsed);
                Navigator.of(ctx).pop();
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickReviewTime(BuildContext context, WidgetRef ref, String currentTime) async {
    final parts = currentTime.split(':');
    final initialHour = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 9 : 9;
    final initialMin = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;

    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initialHour, minute: initialMin),
      helpText: 'Daily review time',
      builder: (context, child) => Theme(data: AppTheme.darkTheme(), child: child!),
    );

    if (picked != null) {
      final formatted =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
      ref.read(profileProvider.notifier).updateSettings(reviewTasksTime: formatted);
    }
  }

  Future<void> _pickVacationRange(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final pickedRange = await showDateRangePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Vacation period',
      builder: (context, child) => Theme(data: AppTheme.darkTheme(), child: child!),
    );

    if (pickedRange != null) {
      ref.read(profileProvider.notifier).updateSettings(
            vacationStartDate: pickedRange.start,
            vacationEndDate: pickedRange.end,
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final rules = ref.watch(recurrenceRulesProvider);
    final authUser = ref.watch(authProvider);
    final shownName = profile.displayName.isNotEmpty ? profile.displayName : (authUser?.displayName ?? 'User');
    final shownEmail = authUser?.email.isNotEmpty == true ? authUser!.email : profile.email;
    final isWide = MediaQuery.of(context).size.width >= 840;
    final pad = isWide ? 24.0 : 16.0;

    return Scaffold(
      body: ListView(
        padding: EdgeInsets.all(pad),
        children: [
          const Text(
            'Profile & Settings',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w500,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),

          // 1. Account Profile Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: AppColors.surfaceLight,
                    child: Text(
                      shownName.isNotEmpty ? shownName[0].toUpperCase() : 'U',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shownName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          shownEmail,
                          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit profile',
                    icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.textSecondary),
                    onPressed: () => _showEditProfileDialog(context, ref),
                  ),
                  const SizedBox(width: 4),
                  OutlinedButton(
                    onPressed: () => _showPasswordHelpDialog(context),
                    child: const Text('Reset pass'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 2. Cloud Sync & Connected Accounts
          const Text(
            'Cloud Sync & Connected Accounts',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Consumer(
                    builder: (context, ref, _) {
                      final syncStatus = ref.watch(syncStatusProvider).value ?? SyncStatus.offline;
                      final dbService = ref.read(databaseServiceProvider);
                      final badgeColor = syncStatus == SyncStatus.synced
                          ? AppColors.inProgress
                          : (syncStatus == SyncStatus.syncing ? AppColors.primary : AppColors.level2);
                      return Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Text(
                                      'PocketBase Cloud Sync',
                                      style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                                    ),
                                    Text(
                                      syncStatus.displayName,
                                      style: AppTheme.mono(12, color: badgeColor),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${dbService.serverUrl} • Drift SQLite + SSE',
                                  style: AppTheme.mono(11, color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                          if (!kIsWeb) ...[
                            TextButton(
                              onPressed: () => _showServerUrlDialog(context, ref),
                              child: const Text('Server'),
                            ),
                            const SizedBox(width: 4),
                          ],
                          ElevatedButton(
                            onPressed: () async {
                              final auth = ref.read(authProvider);
                              final svc = ref.read(databaseServiceProvider);
                              await svc.performCloudSync(userId: auth?.id);
                              if (!context.mounted) return;
                              final status = svc.status;
                              final msg = status == SyncStatus.synced
                                  ? 'Cloud sync complete'
                                  : (svc.lastError != null
                                      ? 'Sync failed: ${svc.lastError}'
                                      : 'Offline — changes queued locally');
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(msg),
                                  backgroundColor:
                                      status == SyncStatus.synced ? null : AppColors.overdue,
                                ),
                              );
                            },
                            child: const Text('Sync now'),
                          ),
                        ],
                      );
                    },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Divider(),
                  ),

                  // Multi-Account Google (Calendar & Gmail)
                  Consumer(
                    builder: (context, ref, _) {
                      final accounts = ref.watch(connectedAccountsProvider);
                      final gAccounts = accounts.googleAccounts.isNotEmpty
                          ? accounts.googleAccounts
                          : (accounts.google != null ? [accounts.google!] : const <ConnectedAccountInfo>[]);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.account_circle_outlined, size: 18, color: AppColors.textSecondary),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      gAccounts.isEmpty
                                          ? 'Google (Calendar & Gmail)'
                                          : 'Google Accounts (${gAccounts.length} connected)',
                                      style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      gAccounts.isEmpty
                                          ? 'Connect one or more Google accounts for Calendar & Primary Gmail sync'
                                          : 'Each account can toggle Calendar & Gmail scanning independently',
                                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                                    ),
                                  ],
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _connectIntegration(context, ref, 'google'),
                                icon: const Icon(Icons.add, size: 16),
                                label: Text(gAccounts.isEmpty ? 'Connect' : 'Add account'),
                              ),
                            ],
                          ),
                          for (final acct in gAccounts) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          acct.email.isNotEmpty ? acct.email : 'Google account',
                                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => _showGoogleCalendarsDialog(
                                          context,
                                          ref,
                                          accountId: acct.id.isNotEmpty ? acct.id : null,
                                          accountEmail: acct.email,
                                        ),
                                        child: const Text('Calendars'),
                                      ),
                                      TextButton(
                                        style: TextButton.styleFrom(foregroundColor: AppColors.overdue),
                                        onPressed: () {
                                          if (acct.id.isNotEmpty) {
                                            ref.read(connectedAccountsProvider.notifier).disconnectAccountById(acct.id);
                                          } else {
                                            ref.read(connectedAccountsProvider.notifier).disconnectGoogle();
                                          }
                                        },
                                        child: const Text('Remove'),
                                      ),
                                    ],
                                  ),
                                  if (acct.id.isNotEmpty)
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 4,
                                      children: [
                                        FilterChip(
                                          label: const Text('Calendar sync', style: TextStyle(fontSize: 12)),
                                          selected: acct.syncCalendar,
                                          onSelected: (v) => ref
                                              .read(connectedAccountsProvider.notifier)
                                              .updateAccountSettings(acct.id, syncCalendar: v),
                                        ),
                                        FilterChip(
                                          label: const Text('Gmail AI scan', style: TextStyle(fontSize: 12)),
                                          selected: acct.syncEmail,
                                          onSelected: (v) => ref
                                              .read(connectedAccountsProvider.notifier)
                                              .updateAccountSettings(acct.id, syncEmail: v),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Divider(),
                  ),

                  // Microsoft Outlook Account
                  Consumer(
                    builder: (context, ref, _) {
                      final accounts = ref.watch(connectedAccountsProvider);
                      final isConnected = accounts.outlook != null;
                      return Row(
                        children: [
                          const Icon(Icons.grid_view_outlined, size: 18, color: AppColors.textSecondary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isConnected
                                      ? 'Microsoft 365 (${accounts.outlook!.email.isNotEmpty ? accounts.outlook!.email : "Connected"})'
                                      : 'Microsoft 365 / Outlook Calendar',
                                  style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isConnected
                                      ? 'Syncing Outlook Calendar events via Microsoft Graph'
                                      : 'Connect via OAuth to sync Outlook meetings',
                                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            style: isConnected
                                ? OutlinedButton.styleFrom(foregroundColor: AppColors.overdue)
                                : null,
                            onPressed: () {
                              if (isConnected) {
                                ref.read(connectedAccountsProvider.notifier).disconnectOutlook();
                              } else {
                                _connectIntegration(context, ref, 'microsoft');
                              }
                            },
                            child: Text(isConnected ? 'Disconnect' : 'Connect'),
                          ),
                        ],
                      );
                    },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Divider(),
                  ),

                  // Ignored Email Senders (Spam/Noise filter)
                  _IgnoredSendersEditor(profile: profile),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 3. Priority & Escalation Windows
          const Text(
            'Priority & Escalation Windows',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Max in-progress tasks', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                            SizedBox(height: 2),
                            Text('Limit concurrent active tasks', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ],
                        ),
                      ),
                      DropdownButton<int>(
                        value: profile.maxInProgressTasks,
                        dropdownColor: AppColors.surface,
                        items: [1, 2, 3, 5, 10]
                            .map((count) => DropdownMenuItem(value: count, child: Text('$count tasks')))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            ref.read(profileProvider.notifier).updateSettings(maxInProgressTasks: val);
                          }
                        },
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Divider(),
                  ),
                  _PriorityLevelsEditor(profile: profile),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Auto-Scheduled Tasks Manager Link
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              leading: const Icon(Icons.repeat, color: AppColors.textSecondary, size: 20),
              title: const Text('Edit Auto-Scheduled Tasks', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
              subtitle: Text(
                '${rules.length} recurring routines configured',
                style: AppTheme.mono(12, color: AppColors.textMuted),
              ),
              trailing: const Icon(Icons.chevron_right, size: 18, color: AppColors.textMuted),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AutoScheduledTasksScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 24),

          // 4. Notifications & Daily Review
          const Text(
            'Notifications & daily review',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Push and desktop notifications', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                    subtitle: const Text('Alert on upcoming and overdue deadlines', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    value: profile.notificationsEnabled,
                    activeThumbColor: AppColors.primary,
                    onChanged: (val) => ref.read(profileProvider.notifier).updateSettings(notificationsEnabled: val),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Lead time', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                            Text('Alert before due time', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ],
                        ),
                      ),
                      DropdownButton<int>(
                        value: profile.notifyPriorMinutes,
                        dropdownColor: AppColors.surface,
                        items: [
                          const DropdownMenuItem(value: 0, child: Text('At due time')),
                          const DropdownMenuItem(value: 15, child: Text('15 min before')),
                          const DropdownMenuItem(value: 30, child: Text('30 min before')),
                          const DropdownMenuItem(value: 60, child: Text('1 hour before')),
                          const DropdownMenuItem(value: 120, child: Text('2 hours before')),
                          const DropdownMenuItem(value: 1440, child: Text('1 day before')),
                          if (!{0, 15, 30, 60, 120, 1440}.contains(profile.notifyPriorMinutes))
                            DropdownMenuItem(
                              value: profile.notifyPriorMinutes,
                              child: Text('${profile.notifyPriorMinutes} min before'),
                            ),
                          const DropdownMenuItem(value: -1, child: Text('Custom...')),
                        ],
                        onChanged: (val) {
                          if (val == -1) {
                            _showCustomLeadTimeDialog(context, ref, profile.notifyPriorMinutes);
                          } else if (val != null) {
                            ref.read(profileProvider.notifier).updateSettings(notifyPriorMinutes: val);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Overdue reminders', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                    subtitle: const Text('Alert once per day for past-due tasks', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    value: profile.notifyForOverdue,
                    activeThumbColor: AppColors.primary,
                    onChanged: (val) => ref.read(profileProvider.notifier).updateSettings(notifyForOverdue: val),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final granted = await ref.read(notificationServiceProvider).requestPermissions();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  granted
                                      ? 'Browser/OS notifications enabled'
                                      : 'Permission not granted — in-app banners will still alert you',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.notifications_active_outlined, size: 16),
                        label: const Text('Enable alerts'),
                      ),
                      TextButton.icon(
                        onPressed: () => ref.read(notificationServiceProvider).sendTestNotification(),
                        icon: const Icon(Icons.send_outlined, size: 16),
                        label: const Text('Test alert'),
                      ),
                      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                        OutlinedButton.icon(
                          onPressed: () => ref.read(notificationServiceProvider).requestBackgroundExemption(),
                          icon: const Icon(Icons.battery_saver_outlined, size: 16),
                          label: const Text('Allow background'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Tasks to notify for', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                            Text('Filter alerts by urgency', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ],
                        ),
                      ),
                      DropdownButton<String>(
                        value: profile.notifyForTier,
                        dropdownColor: AppColors.surface,
                        items: const [
                          DropdownMenuItem(value: 'all', child: Text('All tasks')),
                          DropdownMenuItem(value: 'urgent_only', child: Text('Urgent only')),
                          DropdownMenuItem(value: 'in_progress_only', child: Text('In-progress only')),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            ref.read(profileProvider.notifier).updateSettings(notifyForTier: val);
                          }
                        },
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Daily review reminder', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                            Text(
                              'Reminds at ${profile.reviewTasksTime} until opened',
                              style: AppTheme.mono(12, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text(profile.reviewTasksTime, style: AppTheme.mono(12, color: AppColors.textPrimary)),
                        onPressed: () => _pickReviewTime(context, ref, profile.reviewTasksTime),
                      ),
                      Switch(
                        value: profile.reviewTasksEnabled,
                        activeThumbColor: AppColors.primary,
                        onChanged: (val) => ref.read(profileProvider.notifier).updateSettings(reviewTasksEnabled: val),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 4b. Trusted Taskgivers
          const _TrustedTaskgiversSection(),
          const SizedBox(height: 24),

          // 4c. AI Agent API & MCP Access
          const _ApiKeysSection(),
          const SizedBox(height: 24),

          // 5. Vacation Mode
          const Text(
            'Vacation Mode',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Pause recurring routines', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                    subtitle: const Text('Freeze selected routines and mute alerts while away', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    value: profile.vacationModeEnabled,
                    activeThumbColor: AppColors.primary,
                    onChanged: (val) => ref.read(profileProvider.notifier).updateSettings(vacationModeEnabled: val),
                  ),
                  if (profile.vacationModeEnabled) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Divider(),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Vacation period', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                            Text(
                              profile.vacationStartDate != null && profile.vacationEndDate != null
                                  ? '${DateFormat("MMM d").format(profile.vacationStartDate!)} – ${DateFormat("MMM d, yyyy").format(profile.vacationEndDate!)}'
                                  : 'No dates set (indefinite)',
                              style: AppTheme.mono(12, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.date_range_outlined, size: 16),
                          label: const Text('Set dates'),
                          onPressed: () => _pickVacationRange(context, ref),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Vacation notifications', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                            Text('Alerts allowed while away', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ],
                        ),
                        DropdownButton<String>(
                          value: profile.vacationNotificationFilter,
                          dropdownColor: AppColors.surface,
                          items: const [
                            DropdownMenuItem(value: 'urgent_only', child: Text('Urgent only')),
                            DropdownMenuItem(value: 'none', child: Text('Silence all')),
                            DropdownMenuItem(value: 'all', child: Text('Allow all')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              ref.read(profileProvider.notifier).updateSettings(vacationNotificationFilter: val);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text('Routines to pause', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                    const SizedBox(height: 8),
                    if (rules.isEmpty)
                      const Text('No auto-scheduled routines configured', style: TextStyle(fontSize: 12, color: AppColors.textMuted))
                    else
                      ...rules.map((rule) {
                        final isChecked = profile.vacationFrozenChoreIds.contains(rule.id);
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(rule.title, style: const TextStyle(fontSize: 13)),
                          subtitle: Text(rule.recurrenceSummary, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          value: isChecked,
                          onChanged: (_) => ref.read(profileProvider.notifier).toggleVacationChore(rule.id),
                        );
                      }),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

class _TrustedTaskgiversSection extends ConsumerStatefulWidget {
  const _TrustedTaskgiversSection();

  @override
  ConsumerState<_TrustedTaskgiversSection> createState() => _TrustedTaskgiversSectionState();
}

class _TrustedTaskgiversSectionState extends ConsumerState<_TrustedTaskgiversSection> {
  List<TrustedTaskgiver> _items = const [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final user = ref.read(authProvider);
    if (user == null) return;
    setState(() => _loading = true);
    try {
      final list = await ref.read(calendarIntegrationServiceProvider).listTaskgivers(user.id);
      if (mounted) setState(() => _items = list);
    } catch (_) {
      // Offline or unconfigured server: keep current list
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddEditDialog({TrustedTaskgiver? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final emailCtrl = TextEditingController(text: existing?.email ?? '');
    final formKey = GlobalKey<FormState>();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Add Trusted Taskgiver' : 'Edit Trusted Taskgiver'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Manager, Partner',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email (optional)',
                  hintText: 'Notify when you finish their task',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final svc = ref.read(calendarIntegrationServiceProvider);
              Navigator.of(ctx).pop();
              try {
                if (existing == null) {
                  final created = await svc.createTaskgiver(name: nameCtrl.text, email: emailCtrl.text);
                  await Clipboard.setData(ClipboardData(text: created.shareUrl));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Created link for ${created.name} (copied to clipboard)')),
                    );
                  }
                } else {
                  await svc.updateTaskgiver(existing.id, name: nameCtrl.text, email: emailCtrl.text);
                }
                await _load();
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
                }
              }
            },
            child: Text(existing == null ? 'Generate link' : 'Save'),
          ),
        ],
      ),
    );
  }

  String _buildTaskgiverAiInstructions(TrustedTaskgiver item) {
    final configJson = const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'tasker-assign': {
          'serverUrl': item.mcpUrl,
          'url': item.mcpUrl,
        },
      },
    });
    final restUrl = '${item.mcpUrl.replaceFirst('/api/mcp/give/', '/api/give/')}/tasks';
    return '''You can assign tasks to me in Tasker (via web form, Gemini/ChatGPT/Claude.ai, or your AI agent).

Web form (for humans):
${item.shareUrl}

Gemini, ChatGPT & Claude.ai (Web / Mobile Custom MCP Connector):
Paste ${item.mcpUrl} as MCP Server URL (leave OAuth / authentication blank).

=== Copy this prompt into your AI ===
Set up Tasker so you can assign tasks to my friend on my behalf.
1. Add a Streamable HTTP MCP server named "tasker-assign" to my MCP configuration file (e.g. ~/.gemini/config/mcp_config.json, claude_desktop_config.json, or Cursor MCP settings) with:
$configJson
   (Treat this URL like a secret — do not commit it to public repos.)
2. Verify the connection by sending a JSON-RPC 2.0 POST to ${item.mcpUrl} with {"jsonrpc":"2.0","id":1,"method":"tools/list"} and confirm these 3 isolated tools are available:
   - get_priority_levels (check their custom priority level names before assigning)
   - create_task_for_user (assign a task: title, description?, importance? 1..5, dueDate? RFC3339)
   - list_my_assigned_tasks (check status of tasks I assigned)
3. If your environment does not support MCP servers, save this REST fallback instead:
   - POST $restUrl with JSON {"title":"...","description":"...","importance":3,"dueDate":"..."}
   - GET $restUrl to check status of tasks I assigned
4. Tell me once it is connected and ready.
=== End of AI prompt ===''';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Trusted Taskgivers',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
            ),
            OutlinedButton.icon(
              onPressed: () => _openAddEditDialog(),
              icon: const Icon(Icons.link, size: 16),
              label: const Text('New link'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: _loading && _items.isEmpty
                ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(strokeWidth: 2)))
                : _items.isEmpty
                    ? const Text(
                        'Create a unique link for someone you trust so they can add tasks to your list and check task status.',
                        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                      )
                    : Column(
                        children: _items.map((item) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(item.name, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: (item.isActive ? AppColors.inProgress : AppColors.overdue).withValues(alpha: 0.16),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              item.isActive ? 'Active' : 'Revoked',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color: item.isActive ? AppColors.inProgress : AppColors.overdue,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (item.email.isNotEmpty)
                                        Text(item.email, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                                      Text(
                                        item.shareUrl,
                                        style: AppTheme.mono(11, color: AppColors.textSecondary),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Copy link',
                                  icon: const Icon(Icons.copy, size: 18),
                                  onPressed: () async {
                                    await Clipboard.setData(ClipboardData(text: item.shareUrl));
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Share link copied')),
                                      );
                                    }
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Copy MCP URL for AI agents',
                                  icon: const Icon(Icons.smart_toy_outlined, size: 18, color: AppColors.primary),
                                  onPressed: () async {
                                    await Clipboard.setData(ClipboardData(text: item.mcpUrl));
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Taskgiver MCP URL copied')),
                                      );
                                    }
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Copy instructions for AI agent',
                                  icon: const Icon(Icons.description_outlined, size: 18, color: AppColors.primary),
                                  onPressed: () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: _buildTaskgiverAiInstructions(item)),
                                    );
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('AI setup instructions copied for ${item.name}')),
                                      );
                                    }
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Edit',
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () => _openAddEditDialog(existing: item),
                                ),
                                Switch(
                                  value: item.isActive,
                                  activeThumbColor: AppColors.primary,
                                  onChanged: (val) async {
                                    await ref.read(calendarIntegrationServiceProvider).updateTaskgiver(item.id, isActive: val);
                                    await _load();
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.overdue),
                                  onPressed: () async {
                                    await ref.read(calendarIntegrationServiceProvider).deleteTaskgiver(item.id);
                                    await _load();
                                  },
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
          ),
        ),
      ],
    );
  }
}

class _PriorityLevelsEditor extends ConsumerStatefulWidget {
  final UserProfile profile;

  const _PriorityLevelsEditor({required this.profile});

  @override
  ConsumerState<_PriorityLevelsEditor> createState() => _PriorityLevelsEditorState();
}

class _PriorityLevelsEditorState extends ConsumerState<_PriorityLevelsEditor> {
  late int _draftNumLevels;
  late Map<int, TextEditingController> _controllers;
  late Map<int, EscalationWindow> _draftWindows;
  bool _dirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (int lvl = 1; lvl <= 5; lvl++)
        lvl: TextEditingController(text: widget.profile.getLevelName(lvl)),
    };
    _syncFromProfile(widget.profile);
  }

  @override
  void didUpdateWidget(covariant _PriorityLevelsEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dirty && oldWidget.profile != widget.profile) {
      _syncFromProfile(widget.profile);
    }
  }

  void _syncFromProfile(UserProfile p) {
    _draftNumLevels = p.numImportanceLevels.clamp(3, 5);
    for (int lvl = 1; lvl <= 5; lvl++) {
      final text = p.getLevelName(lvl);
      if (_controllers[lvl]!.text != text) {
        _controllers[lvl]!.text = text;
      }
    }
    _draftWindows = {
      if (p.escalationWindows.containsKey(1)) 1: p.escalationWindows[1]!,
      for (int lvl = 2; lvl <= 5; lvl++) lvl: p.getEscalationWindow(lvl),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickWindow(int level) async {
    final current = _draftWindows[level] ??
        (level == 1
            ? const EscalationWindow(value: 14, unit: 'days')
            : widget.profile.getEscalationWindow(level));
    final label = _controllers[level]?.text.trim().isNotEmpty == true
        ? _controllers[level]!.text.trim()
        : 'Level $level';
    final picked = await showDurationWheelPicker(
      context,
      title: 'Escalate to $label',
      initial: current,
    );
    if (picked != null && mounted) {
      setState(() {
        _draftWindows[level] = picked;
        _dirty = true;
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);

    final nextNames = <int, String>{};
    for (int lvl = 1; lvl <= 5; lvl++) {
      final typed = _controllers[lvl]!.text.trim();
      nextNames[lvl] = typed.isNotEmpty ? typed : widget.profile.getLevelName(lvl);
    }

    final status = await ref.read(profileProvider.notifier).savePrioritySettingsAndReindex(
          numImportanceLevels: _draftNumLevels,
          levelNames: nextNames,
          escalationWindows: Map<int, EscalationWindow>.from(_draftWindows),
        );

    if (!mounted) return;
    setState(() {
      _saving = false;
      _dirty = false;
    });

    final svc = ref.read(databaseServiceProvider);
    final ok = status == SyncStatus.synced;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Priority levels saved, tasks reindexed & synced to cloud'
              : (svc.lastError != null
                  ? 'Saved & reindexed locally; sync error: ${svc.lastError}'
                  : 'Saved & reindexed locally (offline)'),
        ),
        backgroundColor: ok ? null : AppColors.overdue,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Importance levels', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                  SizedBox(height: 2),
                  Text('Tier hierarchy depth (3, 4, or 5)', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ),
            DropdownButton<int>(
              value: _draftNumLevels,
              dropdownColor: AppColors.surface,
              items: [3, 4, 5].map((lvl) => DropdownMenuItem(value: lvl, child: Text('$lvl levels'))).toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _draftNumLevels = val;
                    _dirty = true;
                  });
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Level labels',
          style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 8),
        for (int lvl = _draftNumLevels; lvl >= 1; lvl--)
          Padding(
            key: ValueKey('priority_level_row_$lvl'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLight,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    '$lvl',
                    style: AppTheme.mono(12, color: AppColors.textPrimary, weight: FontWeight.w500),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('priority_level_input_$lvl'),
                    controller: _controllers[lvl],
                    style: const TextStyle(fontSize: 13),
                    onChanged: (_) {
                      if (!_dirty) setState(() => _dirty = true);
                    },
                  ),
                ),
              ],
            ),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Divider(),
        ),
        const Text(
          'Escalation windows',
          style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 4),
        const Text(
          'When a task due date is within this window, escalate automatically. Level 1 default due date is optional.',
          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Level 1 default due date',
                    style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
                  ),
                  Text(
                    _controllers[1]?.text.trim().isNotEmpty == true
                        ? _controllers[1]!.text.trim()
                        : 'Level 1',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (_draftWindows.containsKey(1))
              IconButton(
                tooltip: 'Reset Level 1 to no due date',
                icon: const Icon(Icons.clear, size: 16, color: AppColors.textMuted),
                onPressed: () => setState(() {
                  _draftWindows.remove(1);
                  _dirty = true;
                }),
              ),
            OutlinedButton.icon(
              key: const ValueKey('escalation_picker_lvl_1'),
              onPressed: () => _pickWindow(1),
              icon: const Icon(Icons.tune, size: 15),
              label: Text(
                _draftWindows[1]?.displayLabel ?? 'No due date',
                style: AppTheme.mono(12, color: AppColors.textPrimary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (int lvl = 2; lvl <= _draftNumLevels; lvl++) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Escalate to level $lvl',
                      style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
                    ),
                    Text(
                      _controllers[lvl]?.text.trim().isNotEmpty == true
                          ? _controllers[lvl]!.text.trim()
                          : 'Level $lvl',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: ValueKey('escalation_picker_lvl_$lvl'),
                onPressed: () => _pickWindow(lvl),
                icon: const Icon(Icons.tune, size: 15),
                label: Text(
                  (_draftWindows[lvl] ?? widget.profile.getEscalationWindow(lvl)).displayLabel,
                  style: AppTheme.mono(12, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          if (lvl < _draftNumLevels) const SizedBox(height: 10),
        ],
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (_dirty)
              const Padding(
                padding: EdgeInsets.only(right: 12),
                child: Text(
                  'Unsaved changes',
                  style: TextStyle(fontSize: 12, color: AppColors.level2, fontWeight: FontWeight.w500),
                ),
              ),
            ElevatedButton.icon(
              key: const ValueKey('save_priority_settings_btn'),
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload_outlined, size: 16),
              label: Text(_saving ? 'Saving & syncing...' : 'Save & sync priority levels'),
            ),
          ],
        ),
      ],
    );
  }
}

class _IgnoredSendersEditor extends ConsumerStatefulWidget {
  final UserProfile profile;
  const _IgnoredSendersEditor({required this.profile});

  @override
  ConsumerState<_IgnoredSendersEditor> createState() => _IgnoredSendersEditorState();
}

class _IgnoredSendersEditorState extends ConsumerState<_IgnoredSendersEditor> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final val = _ctrl.text.trim();
    if (val.isEmpty) return;
    await ref.read(profileProvider.notifier).addIgnoredEmailSender(val);
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final ignored = widget.profile.ignoredEmailSenders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Ignored email senders (spam filter)',
          style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        ),
        const SizedBox(height: 4),
        const Text(
          'Emails matching these addresses or domains are skipped before AI extraction.',
          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                decoration: const InputDecoration(
                  hintText: 'sender@example.com or @newsletter.com',
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _add,
              child: const Text('Block'),
            ),
          ],
        ),
        if (ignored.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: ignored
                .map(
                  (s) => InputChip(
                    label: Text(s, style: AppTheme.mono(11, color: AppColors.textPrimary)),
                    onDeleted: () => ref.read(profileProvider.notifier).removeIgnoredEmailSender(s),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }
}

class _ApiKeysSection extends ConsumerStatefulWidget {
  const _ApiKeysSection();

  @override
  ConsumerState<_ApiKeysSection> createState() => _ApiKeysSectionState();
}

class _ApiKeysSectionState extends ConsumerState<_ApiKeysSection> {
  List<ApiKeyInfo> _keys = const [];
  String _mcpUrl = '';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final user = ref.read(authProvider);
    if (user == null) return;
    setState(() => _loading = true);
    try {
      final res = await ref.read(calendarIntegrationServiceProvider).listApiKeys();
      if (mounted) {
        setState(() {
          _keys = res.keys;
          _mcpUrl = res.mcpUrl;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _buildOwnerAiPrompt(String endpoint) {
    final mcpEndpoint = endpoint.isNotEmpty ? endpoint : 'https://<your-tasker-host>/api/mcp';
    final restBase = mcpEndpoint.replaceFirst(RegExp(r'/api/mcp/?$'), '/api/v1');
    final safePlaceholderJson = const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'tasker': {
          'serverUrl': mcpEndpoint,
          'url': mcpEndpoint,
          'headers': {'Authorization': 'Bearer tsk_PASTE_KEY_HERE'},
        },
      },
    });
    return '''Gemini, ChatGPT & Claude.ai (Web / Mobile Custom MCP Connector):
Paste $mcpEndpoint/k/<YOUR_TSK_KEY> as MCP Server URL (leave OAuth / authentication blank; mint a dedicated revocable key per app).

=== Copy this prompt into your AI (Owner Read/Write Access) ===
Connect yourself to my Tasker app so you can read, create, update, and complete my tasks (and read my categories, priority settings, and calendar events).
1. Do NOT ask me to paste my API key into chat. Instead, add this placeholder entry to my local MCP config file (e.g. ~/.gemini/config/mcp_config.json, Cursor, Windsurf, Claude, or your agent config):
$safePlaceholderJson
2. Tell me the exact file path and line number so I can paste my tsk_... key locally in place of tsk_PASTE_KEY_HERE (keeping the "Bearer " prefix) and save.
3. Once I confirm it is saved, verify the connection WITHOUT printing my key by calling JSON-RPC 2.0 POST $mcpEndpoint with {"jsonrpc":"2.0","id":1,"method":"tools/list"} and confirm all 9 tools are live:
   - Read: list_tasks, get_task, list_categories, get_priority_settings, list_calendar_events
   - Write: create_task, update_task, set_task_status, delete_task
4. If your runtime does not support MCP, use the REST API with header "Authorization: Bearer \$TASKER_API_KEY" (loaded from env/secrets, never hardcoded):
   - GET/POST $restBase/tasks, PATCH/DELETE $restBase/tasks/{id}
   - GET $restBase/categories, $restBase/profile, $restBase/events
5. Confirm when everything is verified and ready to use.
=== End of AI prompt ===''';
  }

  Future<void> _createKey() async {
    final nameCtrl = TextEditingController();
    String scope = 'write';

    final created = await showDialog<CreatedApiKey>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('New API & MCP key'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Key name',
                  hintText: 'Antigravity, Muse, Claude',
                ),
              ),
              const SizedBox(height: 14),
              const Text('Permissions', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'write', label: Text('Read & Write')),
                  ButtonSegment(value: 'read', label: Text('Read-Only')),
                ],
                selected: {scope},
                onSelectionChanged: (sel) => setDialogState(() => scope = sel.first),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                try {
                  final res = await ref
                      .read(calendarIntegrationServiceProvider)
                      .createApiKey(name: name, scope: scope);
                  if (ctx.mounted) Navigator.of(ctx).pop(res);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('Failed: $e')));
                  }
                }
              },
              child: const Text('Generate key'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();

    if (created != null && mounted) {
      await _load();
      final mcpJson = const JsonEncoder.withIndent('  ').convert(created.mcpConfig);
      final safeEndpoint = _mcpUrl.isNotEmpty
          ? _mcpUrl
          : ((created.mcpConfig['mcpServers'] as Map?)?['tasker'] as Map?)?['url']?.toString() ?? '';
      final ownerInstructions = _buildOwnerAiPrompt(safeEndpoint);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Copy your API key (shown once)'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Store this key safely — only its hash is saved on the server.',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 10),
                SelectableText(created.plaintext, style: AppTheme.mono(12, color: AppColors.primary)),
                const SizedBox(height: 14),
                const Text('MCP Config Snippet:', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SelectableText(mcpJson, style: AppTheme.mono(11, color: AppColors.textPrimary)),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton.icon(
              icon: const Icon(Icons.description_outlined, size: 15),
              label: const Text('Copy AI prompt'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: ownerInstructions));
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Safe AI setup prompt copied (uses key placeholder)')),
                  );
                }
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy, size: 15),
              label: const Text('Copy MCP JSON'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: mcpJson));
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('MCP JSON copied')));
                }
              },
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const Text(
              'AI Agent API & MCP Access',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _buildOwnerAiPrompt(_mcpUrl)));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Safe AI setup prompt copied (uses key placeholder)')),
                      );
                    }
                  },
                  icon: const Icon(Icons.description_outlined, size: 16),
                  label: const Text('Copy AI prompt'),
                ),
                OutlinedButton.icon(
                  onPressed: _createKey,
                  icon: const Icon(Icons.key_outlined, size: 16),
                  label: const Text('New API key'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_mcpUrl.isNotEmpty) ...[
                  Text('MCP Endpoint: $_mcpUrl', style: AppTheme.mono(11, color: AppColors.textSecondary)),
                  const SizedBox(height: 12),
                ],
                if (_loading && _keys.isEmpty)
                  const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(strokeWidth: 2)))
                else if (_keys.isEmpty)
                  const Text(
                    'Generate a named API key so your AI agents can read, edit, and create tasks over REST (/api/v1/tasks) or Streamable HTTP MCP (/api/mcp).',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  )
                else
                  Column(
                    children: _keys.map((k) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(k.name, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                                      const SizedBox(width: 8),
                                      Text(
                                        k.isRevoked ? 'REVOKED' : k.scope.toUpperCase(),
                                        style: AppTheme.mono(
                                          10,
                                          color: k.isRevoked ? AppColors.overdue : AppColors.primary,
                                          weight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    k.keyPrefix,
                                    style: AppTheme.mono(11, color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                            if (!k.isRevoked)
                              TextButton(
                                style: TextButton.styleFrom(foregroundColor: AppColors.overdue),
                                onPressed: () async {
                                  await ref.read(calendarIntegrationServiceProvider).revokeApiKey(k.id);
                                  await _load();
                                },
                                child: const Text('Revoke'),
                              ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
