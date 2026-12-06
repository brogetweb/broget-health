import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:health_broget/core/errors/app_error.dart';
import 'package:health_broget/data/models/models.dart';
import 'package:health_broget/data/repositories/repositories.dart';
import 'package:health_broget/features/settings/account_deletion_dialog.dart';
import 'package:health_broget/features/settings/settings_page.dart';
import 'package:health_broget/main.dart';
import 'package:health_broget/routing/app_router.dart';
import 'package:health_broget/services/ai/health_broget_service.dart';
import 'package:health_broget/widgets/common.dart';

class _Firebase extends Fake implements FirebaseAuth {}

class _User extends Fake implements User {
  @override
  String get uid => 'owner';
  @override
  String get email => 'test@example.com';
}

class _Auth extends AuthRepository {
  _Auth() : super(_Firebase());
  final events = StreamController<User?>.broadcast();
  User? user = _User();
  int signOuts = 0;
  @override
  Stream<User?> get changes async* {
    yield user;
    yield* events.stream;
  }

  @override
  Future<void> reauthenticate(String password) async {
    // Firebase publishes a new User object for the same UID.
    events.add(_User());
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    user = null;
    events.add(null);
  }
}

class _Api extends HealthBrogetApi {
  _Api() : super(http.Client());
  final deletion = Completer<void>();
  @override
  Future<void> deleteAccount() => deletion.future;
  @override
  Future<void> prepareHistory() async {}
  @override
  Future<Map<String, dynamic>> request(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async => path == '/assistant-memory'
      ? {'notes': ''}
      : path == '/reminders/preferences'
      ? {
          'mealReminders': false,
          'movementReminders': false,
          'mealHour': 20,
          'movementHour': 16,
        }
      : {};
}

class _Profiles extends UserRepository {
  _Profiles(super.api);
  final events = StreamController<UserProfile?>.broadcast();
  int subscriptions = 0;
  static const profile = UserProfile(
    userId: 'owner',
    name: 'Sam',
    health: HealthProfile(
      age: 25,
      gender: 'unspecified',
      heightCm: 170,
      weightKg: 70,
      activity: 'sedentary',
      goal: 'track',
    ),
  );
  @override
  Stream<UserProfile?> watch(String uid) async* {
    subscriptions++;
    yield profile;
    yield* events.stream;
  }

  @override
  Future<void> ensureAccount(User user) async {}
}

void main() {
  for (final outcome in ['acknowledged', 'deletion-lock', 'revoked-token']) {
    testWidgets('deletion exits settings without refresh ($outcome)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final auth = _Auth(), api = _Api();
      final profiles = _Profiles(api);
      addTearDown(auth.events.close);
      addTearDown(profiles.events.close);
      addTearDown(api.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            apiProvider.overrideWithValue(api),
            userRepositoryProvider.overrideWithValue(profiles),
            settingsProvider.overrideWith(
              (_) => Stream.value(const AppSettings()),
            ),
            routerProvider.overrideWith((ref) {
              final refresh = RouterRefresh();
              ref.onDispose(refresh.dispose);
              ref.listen(sessionProvider, (_, _) => refresh.refresh());
              final router = GoRouter(
                initialLocation: '/app/settings',
                refreshListenable: refresh,
                redirect: (_, state) {
                  final session = ref.read(sessionProvider);
                  return !session.isLoading &&
                          session.value == null &&
                          state.uri.path != '/login'
                      ? '/login'
                      : null;
                },
                routes: [
                  GoRoute(
                    path: '/app/settings',
                    builder: (_, _) => const SettingsPage(),
                  ),
                  GoRoute(
                    path: '/login',
                    builder: (_, _) =>
                        const Scaffold(body: Text('Signed out successfully')),
                  ),
                ],
              );
              ref.onDispose(router.dispose);
              return router;
            }),
          ],
          child: const HealthBrogetApp(),
        ),
      );
      await tester.pumpAndSettle();
      final start = find.widgetWithText(
        TextButton,
        'Delete account & all data',
      );
      await tester.ensureVisible(start);
      await tester.pumpAndSettle();
      await tester.tap(start);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'test-password');
      await tester.enterText(find.byType(TextFormField).last, 'DELETE');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(
        profiles.subscriptions,
        1,
        reason: 'reauth must not replace the profile stream or navigator',
      );
      expect(find.byType(AccountDeletionDialog), findsOneWidget);
      if (outcome != 'acknowledged') {
        if (outcome == 'deletion-lock') {
          profiles.events.add(
            const UserProfile(userId: 'owner', name: '', deleting: true),
          );
        } else {
          profiles.events.addError(
            FirebaseAuthException(code: 'user-not-found'),
          );
        }
        await tester.pumpAndSettle();
        final currentProfile = ProviderScope.containerOf(
          tester.element(find.byType(HealthBrogetApp)),
        ).read(profileProvider);
        expect(
          endsAccountSession(currentProfile.error) || auth.signOuts == 1,
          isTrue,
          reason: 'Observed profile: $currentProfile',
        );
        expect(
          auth.signOuts,
          1,
          reason: 'the profile event must end the revoked session',
        );
        expect(find.text('Signed out successfully'), findsOneWidget);
        api.deletion.completeError(const AppError('sign-in-required'));
      } else {
        api.deletion.complete();
      }
      await tester.pumpAndSettle();
      expect(auth.signOuts, 1);
      expect(find.text('Signed out successfully'), findsOneWidget);
      expect(find.byType(LoadingPanel), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
