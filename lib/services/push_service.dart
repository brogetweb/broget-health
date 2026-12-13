import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/config/app_config.dart';
import '../routing/app_router.dart';
import 'ai/health_broget_service.dart';

final appMessengerKey = GlobalKey<ScaffoldMessengerState>();
final Provider<PushService> pushServiceProvider = Provider<PushService>((ref) {
  final service = PushService(
    ref.read(apiProvider),
    () => ref.read(routerProvider).go('/app/notifications'),
  );
  ref.onDispose(service.dispose);
  return service;
});

@pragma('vm:entry-point')
Future<void> handleBackgroundMessage(RemoteMessage message) async {
  // Notification payloads are displayed by FCM/the OS. No private health data
  // is carried in the notification and no duplicate local alert is generated.
}

class PushService {
  PushService(this.api, this.openInbox);
  final HealthBrogetApi api;
  final VoidCallback openInbox;
  final List<StreamSubscription<dynamic>> subscriptions = [];
  String? token, uid;
  bool initialized = false, pendingOpen = false, disposed = false;
  Future<void> sessionChanged(User? user) async {
    if (AppConfig.emulators || disposed) return;
    uid = user?.uid;
    if (user == null) {
      appMessengerKey.currentState?.hideCurrentMaterialBanner();
      return;
    }
    try {
      if (!await FirebaseMessaging.instance.isSupported()) return;
      if (!initialized) {
        initialized = true;
        subscriptions.add(
          FirebaseMessaging.onMessage.listen((message) {
            if (uid == null) return;
            api.refreshData();
            final messenger = appMessengerKey.currentState;
            messenger?.hideCurrentMaterialBanner();
            messenger?.showMaterialBanner(
              MaterialBanner(
                leading: const Icon(Icons.notifications_active_outlined),
                content: const Text('Your Health Broget reminder is ready.'),
                actions: [
                  TextButton(
                    onPressed: () {
                      messenger?.hideCurrentMaterialBanner();
                      openInbox();
                    },
                    child: const Text('Open inbox'),
                  ),
                  TextButton(
                    onPressed: () => messenger?.hideCurrentMaterialBanner(),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
            );
          }),
        );
        subscriptions.add(
          FirebaseMessaging.onMessageOpenedApp.listen((_) => navigate()),
        );
        subscriptions.add(
          FirebaseMessaging.instance.onTokenRefresh.listen((value) {
            token = value;
            if (uid != null) unawaited(register().catchError((Object _) {}));
          }),
        );
        if (await FirebaseMessaging.instance.getInitialMessage() != null)
          pendingOpen = true;
      }
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      if (settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional)
        await register();
      if (pendingOpen) {
        pendingOpen = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!disposed && uid != null) openInbox();
        });
      }
    } catch (_) {
      /* Permission/setup failures must not prevent sign-in. */
    }
  }

  void navigate() {
    if (uid == null) {
      pendingOpen = true;
      return;
    }
    openInbox();
  }

  Future<void> enable() async {
    if (!await FirebaseMessaging.instance.isSupported())
      throw const FormatException(
        'Push notifications are not supported in this browser.',
      );
    if (kIsWeb && AppConfig.vapidKey.isEmpty)
      throw const FormatException(
        'Web push needs the Firebase VAPID public key in the deployment configuration.',
      );
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (settings.authorizationStatus != AuthorizationStatus.authorized &&
        settings.authorizationStatus != AuthorizationStatus.provisional) {
      throw const FormatException(
        'Allow notifications in your browser or device settings, then try again.',
      );
    }
    await register();
  }

  Future<void> register() async {
    final owner = FirebaseAuth.instance.currentUser?.uid;
    if (owner == null || (kIsWeb && AppConfig.vapidKey.isEmpty)) return;
    token = await FirebaseMessaging.instance.getToken(
      vapidKey: kIsWeb ? AppConfig.vapidKey : null,
    );
    if (token == null || FirebaseAuth.instance.currentUser?.uid != owner)
      return;
    await api.request('PUT', '/push/devices', {
      'token': token,
      'platform': kIsWeb ? 'web' : 'android',
      'timeZone': await api.timeZone,
    });
    await (await SharedPreferences.getInstance()).setString(
      'health_broget_push_token',
      token!,
    );
  }

  Future<void> unregister() async {
    try {
      token ??= (await SharedPreferences.getInstance()).getString(
        'health_broget_push_token',
      );
      if (token != null && FirebaseAuth.instance.currentUser != null)
        await api.request('DELETE', '/push/devices', {'token': token});
    } catch (_) {
      /* A deletion lock may already deny API access. */
    }
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
    await (await SharedPreferences.getInstance()).remove(
      'health_broget_push_token',
    );
    token = null;
  }

  void dispose() {
    disposed = true;
    for (final subscription in subscriptions) {
      subscription.cancel();
    }
  }
}
