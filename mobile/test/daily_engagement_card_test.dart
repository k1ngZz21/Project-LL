import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/dashboard/daily_engagement_card.dart';

RewardsOverview _overview() {
  final today = DateTime(2026, 11, 29);
  const weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  return RewardsOverview(
    timezone: 'Asia/Manila',
    today: today,
    streak: 12,
    longestStreak: 30,
    activeDates: const [],
    calendar: [
      for (var i = 0; i < 7; i++)
        RewardCalendarDay(
          date: today.subtract(Duration(days: 6 - i)),
          weekday: weekdays[i],
          active: i.isEven,
          isToday: i == 6,
          isFuture: false,
        ),
    ],
    dailyQuest: const DailyQuestStatus(
      title: 'Daily lesson quest',
      description: 'Complete one lesson today.',
      progress: 0,
      target: 1,
      completed: false,
      xpReward: 20,
      xpAwarded: 0,
    ),
    weeklyChest: WeeklyChestStatus(
      title: 'Weekly chest',
      description: 'Complete five lessons this week.',
      progress: 2,
      target: 5,
      unlocked: false,
      xpReward: 50,
      xpAwarded: 0,
      weekStart: today,
    ),
    badges: const [],
    certificates: const [],
  );
}

void main() {
  // Tester report: the learning streak broke on some phones. The card must
  // lay out without overflow on a narrow phone and with large system text.
  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('streak card fits at ${width.toInt()} px, text ×$scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 900),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: DailyEngagementCard(
                    rewardsFuture: Future.value(_overview()),
                    onRetry: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Learning streak'), findsOneWidget);
        expect(find.text('12 days'), findsOneWidget);
      });
    }
  }
}
