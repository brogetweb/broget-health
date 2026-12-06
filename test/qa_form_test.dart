import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_broget/core/config/form_validation.dart';
import 'package:health_broget/core/config/password_policy.dart';
import 'package:health_broget/core/errors/app_error.dart';
import 'package:health_broget/features/authentication/auth_page.dart';
import 'package:health_broget/features/settings/account_deletion_dialog.dart';
import 'package:health_broget/features/dashboard/dashboard_page.dart';
import 'package:health_broget/features/profile/profile_page.dart';
import 'package:health_broget/data/repositories/repositories.dart';
import 'package:health_broget/features/meal_tracking/meal_editor.dart';

class _User extends Fake implements User {
  @override
  String? get displayName => null;
  @override
  String get email => 'test@example.com';
}

void main() {
  testWidgets('onboarding blank required details have field-specific errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith((_) => Stream.value(_User())),
          profileProvider.overrideWith((_) => Stream.value(null)),
        ],
        child: const MaterialApp(home: ProfilePage(onboarding: true)),
      ),
    );
    await tester.pumpAndSettle();
    final save = find.byType(FilledButton);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    for (final message in [
      'Enter your name',
      'Enter age (years)',
      'Enter height (cm)',
      'Enter weight (kg)',
    ]) {
      expect(find.text(message), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'canceling the meal date picker restores the editor scroll and date',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: MealEditor(initialEatenAt: DateTime(2026, 9, 30, 12)),
          ),
        ),
      );
      final date = find.byKey(const ValueKey('meal-date-time'));
      await tester.ensureVisible(date);
      await tester.pumpAndSettle();
      final original = tester.getRect(date);
      await tester.tap(date);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(date), original);
      expect(find.textContaining('30 Sep 2026'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'names accept letters and spaces across scripts; reject numbers and punctuation',
    () {
      for (final value in ['Sam Kumar', 'Élodie', 'सुधीर', 'ಸುಧೀರ್']) {
        expect(validateName(value), isNull, reason: value);
      }
      for (final value in ['Sam12', '12', 'Sam@', 'Sam-Test', 'Sam\nKumar']) {
        expect(validateName(value), isNotNull, reason: value);
      }
      expect(validateName(' '), 'Enter your name');
      expect(validatePassword('12345'), 'Use at least 6 characters');
      expect(validatePassword('123456'), isNull);
      expect(validatePassword('      '), 'Password cannot contain only spaces');
    },
  );
  testWidgets('empty registration explains every mandatory field', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AuthPage(mode: 'register')),
      ),
    );
    final button = find.widgetWithText(FilledButton, 'Create account');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Enter your name'), findsOneWidget);
    expect(find.text('Enter your email address'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(find.text('Confirm your password'), findsOneWidget);
    expect(find.textContaining('Please agree'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'deletion validates confirmation and permits retry after failed authentication',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('Open'),
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => AccountDeletionDialog(
                    onDelete: (password) async {
                      calls++;
                      if (calls == 1) throw const AppError('wrong-password');
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text('Enter your current password'), findsOneWidget);
      expect(
        find.text('Type DELETE to confirm account deletion'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byType(TextFormField).first,
        'current-secret',
      );
      await tester.enterText(find.byType(TextFormField).last, 'DELETE');
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Delete account'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.byType(AccountDeletionDialog), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).first,
        'correct-secret',
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Delete account'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byType(AccountDeletionDialog), findsNothing);
    },
  );
  testWidgets('date selector keeps its position across dates at mobile width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var day = DateTime(2026, 9, 30);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) => DaySelector(
              day: day,
              onChange: (value) => setState(() => day = value),
            ),
          ),
        ),
      ),
    );
    final original = tester.getRect(
      find.byKey(const ValueKey('overview-date')),
    );
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('overview-date'))),
        original,
      );
    }
    await tester.tap(find.byKey(const ValueKey('overview-date')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const ValueKey('overview-date'))),
      original,
    );
    expect(tester.takeException(), isNull);
  });
}
