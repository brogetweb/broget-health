import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:go_router/go_router.dart';
import '../../core/errors/app_error.dart';
import '../../core/config/app_config.dart';
import '../../data/models/models.dart';
import '../../data/repositories/repositories.dart';
import '../../services/ai/health_broget_service.dart';
import '../../widgets/common.dart';
import 'personalization_panel.dart';
import 'account_deletion_dialog.dart';
import '../notifications/push_settings.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  bool busy = false;
  Future<void> run(Future<void> Function() action, String success) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) notify(context, success);
    } catch (e) {
      if (mounted) notify(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setPreferences(AppSettings settings) async => run(() async {
    await ref
        .read(userRepositoryProvider)
        .saveSettings(
          ref.read(sessionProvider).value!.uid,
          AppSettings(
            analytics: !AppConfig.emulators && settings.analytics,
            notifications: settings.notifications,
          ),
        );
    if (AppConfig.emulators) return;
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(
      settings.analytics,
    );
    if (!kIsWeb) {
      await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(
        settings.analytics,
      );
    }
  }, 'Preferences saved');
  Future<void> deleteAccount() async {
    if (busy) return;
    final auth = ref.read(authRepositoryProvider);
    final api = ref.read(apiProvider);
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AccountDeletionDialog(
        useGoogle: auth.usesGoogleReauthentication,
        onDelete: (password) async {
          await auth.reauthenticate(password);
          await api.deleteAccount();
          // Finish the session here, not after the dialog's route future.
          // A profile refresh may already have removed that route.
          await auth.signOut();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Make this space yours.',
    subtitle: 'Account, privacy and the details that matter.',
    children: [
      if (busy) const LoadingPanel(message: 'Saving changes…'),
      Panel(
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_outline),
              title: const Text('Profile & nutrition preferences'),
              subtitle: Text(ref.watch(sessionProvider).value?.email ?? ''),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/app/profile'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_reset),
              title: const Text('Reset password'),
              onTap: busy
                  ? null
                  : () => run(
                      () => ref
                          .read(authRepositoryProvider)
                          .reset(ref.read(sessionProvider).value!.email!),
                      'Password reset email requested',
                    ),
            ),
          ],
        ),
      ),
      AsyncPanel(
        value: ref.watch(settingsProvider),
        retry: () => ref.invalidate(settingsProvider),
        builder: (settings) => Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Privacy & preferences',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.photo_library_outlined),
                title: Text('Private meal photos'),
                subtitle: Text(
                  'Choose whether to keep each scanned photo with your meal. Remove a saved photo by editing or deleting its meal.',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: !AppConfig.emulators && settings.analytics,
                onChanged: busy || AppConfig.emulators
                    ? null
                    : (v) => setPreferences(
                        AppSettings(
                          analytics: v,
                          notifications: settings.notifications,
                        ),
                      ),
                title: const Text('Share optional usage & crash diagnostics'),
                subtitle: const Text(
                  AppConfig.emulators
                      ? 'Diagnostics are disabled in the local emulator environment.'
                      : 'No meal names, health measurements or chat text are added to analytics.',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: settings.notifications,
                onChanged: busy
                    ? null
                    : (v) => setPreferences(
                        AppSettings(
                          analytics: settings.analytics,
                          notifications: v,
                        ),
                      ),
                title: const Text('Allow personalized reminders'),
                subtitle: const Text(
                  'Create scheduled reminders in your inbox. Registered devices also receive push notifications when permitted.',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.forum_outlined),
                title: const Text('Clear chat history'),
                onTap: busy
                    ? null
                    : () async {
                        if (await confirmAction(
                          context,
                          'Clear stored chat?',
                          'All stored assistant conversations will be removed.',
                          label: 'Clear chat',
                        )) {
                          run(
                            () => ref.read(apiProvider).clearChat(),
                            'Chat history cleared',
                          );
                        }
                      },
              ),
            ],
          ),
        ),
      ),
      const PushSettings(),
      const PersonalizationPanel(),
      Panel(
        child: Column(
          children: [
            ...[
              (
                Icons.notifications_outlined,
                'Reminder inbox',
                '/app/notifications',
              ),
              (Icons.shield_outlined, 'Privacy policy', '/privacy'),
              (Icons.description_outlined, 'Terms of service', '/terms'),
              (Icons.info_outline, 'About Health Broget', '/about'),
              (Icons.android, 'Android application', '/download'),
              (Icons.admin_panel_settings_outlined, 'Administration', '/admin'),
            ].map(
              (item) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(item.$1),
                title: Text(item.$2),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => context.push(item.$3),
              ),
            ),
            FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (context, s) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Health Broget'),
                subtitle: Text('Version ${s.data?.version ?? '1.0.2'}'),
              ),
            ),
          ],
        ),
      ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () => run(
                      () => ref.read(authRepositoryProvider).signOut(),
                      'Signed out',
                    ),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: busy ? null : deleteAccount,
              icon: const Icon(
                Icons.delete_forever_outlined,
                color: Colors.red,
              ),
              label: const Text(
                'Delete account & all data',
                style: TextStyle(color: Colors.red),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
