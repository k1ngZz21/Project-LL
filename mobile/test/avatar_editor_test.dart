import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/avatar_design.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/auth/avatar_creation_screen.dart';
import 'package:learnlite/widgets/subanen_avatar.dart';

void main() {
  const savedLook = AvatarDesign(
    gender: AvatarGender.female,
    skinTone: 1,
    outfitColor: 2,
    pattern: AvatarPattern.stripes,
  );

  late _AvatarGateway gateway;
  LearnerProfile? characterSaved;

  setUp(() {
    gateway = _AvatarGateway();
    characterSaved = null;
  });

  Future<void> pumpEditor(
    WidgetTester tester, {
    bool startEditing = false,
    String? avatarId,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: AvatarCreationScreen(
          profile: LearnerProfile(
            username: 'river',
            fullName: 'River Learner',
            avatarId: avatarId ?? savedLook.encode(),
            avatarCompleted: true,
          ),
          authGateway: gateway,
          startEditing: startEditing,
          onSaved: (_) {},
          onCharacterSaved: (profile) => characterSaved = profile,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The design drawn in the pinned (or preview-mode) character.
  AvatarDesign preview(WidgetTester tester) => tester
      .widget<SubanenAvatar>(
        find.descendant(
          of: find.byKey(const ValueKey('avatar-preview')),
          matching: find.byType(SubanenAvatar),
        ),
      )
      .design;

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('opens in preview mode showing the saved character', (
    tester,
  ) async {
    await pumpEditor(tester);

    expect(preview(tester), savedLook);
    expect(find.byKey(const ValueKey('edit-character')), findsOneWidget);
    expect(find.byKey(const ValueKey('avatar-skin-0')), findsNothing);
  });

  testWidgets('every option updates the pinned preview immediately', (
    tester,
  ) async {
    await pumpEditor(tester);
    await tapKey(tester, 'edit-character');

    await tapKey(tester, 'avatar-skin-4');
    expect(preview(tester).skinTone, 4);
    await tapKey(tester, 'avatar-hair-2');
    expect(preview(tester).hairStyle, 2);
    await tapKey(tester, 'avatar-hair-color-3');
    expect(preview(tester).hairColor, 3);
    await tapKey(tester, 'avatar-outfit-0');
    expect(preview(tester).outfitColor, 0);
    await tapKey(tester, 'avatar-pattern-1');
    expect(preview(tester).pattern, AvatarPattern.diamond);
    await tapKey(tester, 'avatar-earrings');
    expect(preview(tester).earrings, isTrue);
    await tapKey(tester, 'avatar-head-cloth');
    expect(preview(tester).headCloth, isTrue);
    await tapKey(tester, 'avatar-background-2');
    expect(preview(tester).background, 2);
    await tapKey(tester, 'avatar-gender-male');
    expect(preview(tester).gender, AvatarGender.male);

    // The preview stays on screen after scrolling to the last control.
    expect(
      tester.getRect(find.byKey(const ValueKey('avatar-preview'))).top,
      lessThan(300),
    );
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(gateway.saved, isNull, reason: 'nothing saved before Save');
  });

  testWidgets('Cancel restores the saved character', (tester) async {
    await pumpEditor(tester);
    await tapKey(tester, 'edit-character');
    await tapKey(tester, 'avatar-skin-4');
    await tapKey(tester, 'avatar-gender-male');

    await tapKey(tester, 'cancel-character');

    expect(preview(tester), savedLook);
    expect(gateway.saved, isNull);
    // Reopening the editor starts from the saved look, not the draft.
    await tapKey(tester, 'edit-character');
    expect(preview(tester), savedLook);
  });

  testWidgets('system Back in the editor discards the draft', (tester) async {
    await pumpEditor(tester);
    await tapKey(tester, 'edit-character');
    await tapKey(tester, 'avatar-skin-0');

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    await navigator.maybePop();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edit-character')), findsOneWidget);
    expect(preview(tester), savedLook);
    expect(gateway.saved, isNull);
  });

  testWidgets('Save Character persists the whole look and reopens it', (
    tester,
  ) async {
    await pumpEditor(tester, startEditing: true);
    await tapKey(tester, 'avatar-skin-3');
    await tapKey(tester, 'avatar-pattern-0');
    await tapKey(tester, 'avatar-beads');

    await tapKey(tester, 'save-character');

    final stored = AvatarDesign.tryParse(gateway.saved?.avatarId);
    expect(stored, isNotNull);
    expect(stored!.skinTone, 3);
    expect(stored.pattern, AvatarPattern.zigzag);
    expect(stored.beads, isFalse);
    expect(stored.outfitColor, savedLook.outfitColor, reason: 'kept');
    expect(characterSaved?.avatarId, stored.encode());
    expect(find.text('Character saved.'), findsOneWidget);

    // Back to preview, showing the saved look; the editor reopens with it.
    expect(preview(tester), stored);
    await tapKey(tester, 'edit-character');
    expect(preview(tester), stored);
  });

  testWidgets('Surprise me draws a valid look in the preview', (tester) async {
    await pumpEditor(tester, startEditing: true);
    final before = preview(tester);

    // The builder's own random source cannot be injected through the
    // screen, so try a few times until the look changes.
    for (var i = 0; i < 5 && preview(tester) == before; i++) {
      await tapKey(tester, 'avatar-surprise');
    }
    final after = preview(tester);
    expect(after, isNot(before));
    expect(AvatarDesign.tryParse(after.encode()), after, reason: 'valid');
  });
}

class _AvatarGateway implements AuthGateway {
  LearnerProfile? saved;

  @override
  Future<LearnerProfile> updateAvatarProfile(LearnerProfile profile) async {
    saved = profile;
    return profile;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
