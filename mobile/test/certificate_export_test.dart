import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/pdf_exporter.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/rewards/rewards_screen.dart';

final _certificate = LearnerCertificate(
  certificateId: 'Ab3:uid/x-7',
  moduleId: 7,
  moduleTitle: 'Module 1 – Greetings',
  learnerName: 'Ana',
  issuedAt: DateTime.utc(2026, 11, 28),
);

RewardsOverview _overview() {
  final today = DateTime(2026, 11, 29);
  return RewardsOverview(
    timezone: 'Asia/Manila',
    today: today,
    streak: 0,
    longestStreak: 0,
    activeDates: const [],
    calendar: const [],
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
      progress: 0,
      target: 5,
      unlocked: false,
      xpReward: 50,
      xpAwarded: 0,
      weekStart: today,
    ),
    badges: const [],
    certificates: [_certificate],
  );
}

/// Only the two calls the Rewards screen makes; anything else fails loudly.
class _RewardsGateway implements AuthGateway {
  @override
  Future<RewardsOverview> fetchRewards() async => _overview();

  @override
  Future<Uint8List> fetchCertificatePdf(String certificateId) async =>
      Uint8List.fromList([37, 80, 68, 70]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingExporter extends PdfExporter {
  _RecordingExporter({this.saveResult, this.shareError});

  final PdfSaveResult? saveResult;
  final Object? shareError;
  final saved = <String>[];
  final shared = <String>[];

  @override
  Future<PdfSaveResult> save(Uint8List bytes, String filename) async {
    saved.add(filename);
    return saveResult ??
        PdfSaveResult(PdfSaveOutcome.savedToDownloads, savedName: filename);
  }

  @override
  Future<void> share(Uint8List bytes, String filename) async {
    shared.add(filename);
    final error = shareError;
    if (error != null) throw error;
  }
}

Future<void> _pump(WidgetTester tester, PdfExporter exporter) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RewardsScreen(gateway: _RewardsGateway(), exporter: exporter),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.text('Download PDF'), 200);
}

void main() {
  testWidgets('Download PDF saves to Downloads and says where', (
    tester,
  ) async {
    final exporter = _RecordingExporter();
    await _pump(tester, exporter);

    await tester.tap(find.text('Download PDF'));
    await tester.pumpAndSettle();

    expect(exporter.saved, ['LearnLite-certificate-Ab3-uid-x-7.pdf']);
    expect(
      find.text('Saved to Downloads as LearnLite-certificate-Ab3-uid-x-7.pdf.'),
      findsOneWidget,
    );
  });

  testWidgets('a cancelled save shows no message', (tester) async {
    final exporter = _RecordingExporter(
      saveResult: const PdfSaveResult(PdfSaveOutcome.cancelled),
    );
    await _pump(tester, exporter);

    await tester.tap(find.text('Download PDF'));
    await tester.pumpAndSettle();

    expect(exporter.saved, hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Share opens the share sheet with the certificate file', (
    tester,
  ) async {
    final exporter = _RecordingExporter();
    await _pump(tester, exporter);

    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(exporter.shared, ['LearnLite-certificate-Ab3-uid-x-7.pdf']);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a share failure that is an Error, not an Exception, is shown', (
    tester,
  ) async {
    // Regression: `on Exception` let an Error escape, so the button
    // silently did nothing.
    final exporter = _RecordingExporter(shareError: StateError('no sheet'));
    await _pump(tester, exporter);

    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'The certificate could not be shared. Try Download PDF instead.',
      ),
      findsOneWidget,
    );
    // The buttons are usable again.
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(exporter.shared, hasLength(2));
  });

  test('pdfSafeText keeps Latin-1 and replaces what Helvetica drops', () {
    expect(pdfSafeText('Ñiño Pérez'), 'Ñiño Pérez');
    expect(pdfSafeText('Module 1 – Greetings'), 'Module 1 - Greetings');
    expect(pdfSafeText('Kumusta’ka “ok”…'), 'Kumusta\'ka "ok"...');
    expect(pdfSafeText('Ana ✓'), 'Ana ?');
  });
}
