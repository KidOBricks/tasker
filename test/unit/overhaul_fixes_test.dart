import 'package:flutter_test/flutter_test.dart';
import 'package:task_calendar_sync/domain/engine/priority_engine.dart';
import 'package:task_calendar_sync/domain/models/user_profile.dart';
import 'package:task_calendar_sync/ui/theme/app_theme.dart';

void main() {
  group('PriorityEngine custom escalation auto due-date', () {
    test('Level 4 custom 6-hour window produces due date 6h from now', () {
      final now = DateTime(2026, 12, 21, 12, 0, 30);
      const profile = UserProfile(
        uid: 'u1',
        email: 'u@test.dev',
        displayName: 'Test',
        numImportanceLevels: 4,
        escalationWindows: {
          2: EscalationWindow(value: 3, unit: 'days'),
          3: EscalationWindow(value: 1, unit: 'days'),
          4: EscalationWindow(value: 6, unit: 'hours'),
        },
      );

      final due = PriorityEngine.getDefaultDueDateForImportance(
        4,
        profile: profile,
        currentTime: now,
      );
      expect(due, equals(DateTime(2026, 12, 21, 18, 0)));
    });

    test('Level 1 defaults to null unless explicitly configured', () {
      final now = DateTime(2026, 12, 21, 12, 0);
      final baseProfile = UserProfile.defaultProfile();
      expect(
        PriorityEngine.getDefaultDueDateForImportance(1, profile: baseProfile, currentTime: now),
        isNull,
      );

      final withL1 = baseProfile.copyWith(
        escalationWindows: {
          ...baseProfile.escalationWindows,
          1: const EscalationWindow(value: 14, unit: 'days'),
        },
      );
      final l1Due = PriorityEngine.getDefaultDueDateForImportance(1, profile: withL1, currentTime: now);
      expect(l1Due, equals(DateTime(2027, 1, 4, 23, 59, 59)));
    });

    test('5-level priority palette assigns distinct colors for levels 1 through 5', () {
      final colors = {
        for (int lvl = 1; lvl <= 5; lvl++) AppColors.forPriorityLevel(lvl, totalLevels: 5),
      };
      expect(colors.length, equals(5));
    });
  });
}
