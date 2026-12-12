import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../preferences/account_preference.dart';

/// How LearnLite presents itself to a learner. Chosen by the learner (at
/// sign-up or in Settings), never derived from age or anything else.
///
/// This is an interface preference only. It is not an account role, grants
/// no permission and is never sent to Firebase, Firestore or the classroom
/// server.
enum LearningExperience {
  /// The regular interface.
  standard,

  /// Larger text and controls, simpler wording and step-by-step guidance.
  easy;

  /// The value saved on the device (`learning_experience: standard | easy`).
  String get storageValue => name;

  /// Reads a saved value. Anything missing or unknown is [standard], so
  /// accounts created before this setting existed keep the usual interface.
  static LearningExperience parse(String? value) =>
      value == easy.storageValue ? easy : standard;
}

/// What each experience changes in the interface. Kept in one place so
/// screens ask "how large?" instead of checking the mode themselves.
class ExperiencePresentation {
  const ExperiencePresentation._({
    required this.textBoost,
    required this.buttonHeight,
    required this.iconButtonSize,
    required this.showGuidedSteps,
    required this.showQuickActions,
  });

  static const standard = ExperiencePresentation._(
    textBoost: 1.0,
    buttonHeight: 52,
    iconButtonSize: 44,
    showGuidedSteps: false,
    showQuickActions: false,
  );

  static const easy = ExperiencePresentation._(
    textBoost: 1.15,
    buttonHeight: 60,
    iconButtonSize: 52,
    showGuidedSteps: true,
    showQuickActions: true,
  );

  static ExperiencePresentation of(LearningExperience experience) =>
      experience == LearningExperience.easy ? easy : standard;

  /// Multiplies the learner's own Android text size.
  final double textBoost;

  /// Minimum height of filled and outlined buttons.
  final double buttonHeight;

  /// Minimum tap target of icon buttons.
  final double iconButtonSize;

  /// Step-by-step instructions are shown open instead of folded away.
  final bool showGuidedSteps;

  /// Home shows labelled shortcuts to the main learning areas.
  final bool showQuickActions;

  /// The text scale to use, given the device's own setting.
  ///
  /// The Android text size is always respected. The boost is added on top,
  /// but never pushes text past whichever is larger: 200% or the learner's
  /// own setting, so screens stay readable at 200% on a 320 px phone.
  TextScaler scaleText(TextScaler system) {
    if (textBoost == 1.0) return system;
    final base = system.scale(1);
    final boosted = base * textBoost;
    final ceiling = base > 2.0 ? base : 2.0;
    return TextScaler.linear(boosted > ceiling ? ceiling : boosted);
  }
}

/// Where the preference is kept.
abstract class LearningExperienceStore
    implements AccountPreferenceStore<LearningExperience> {

  Future<bool> isTipDismissed(String uid, String tipId);
  Future<void> dismissTip(String uid, String tipId);
}

/// Device storage, one value per account (`SharedPreferences`), the same
/// mechanism LearnLite already uses for offline-content settings.
///
/// Nothing here touches the SQLite learning database or the Firestore
/// learner backup, so no learning record can be changed by it.
class SharedPreferencesExperienceStore implements LearningExperienceStore {
  const SharedPreferencesExperienceStore();

  static String accountKey(String uid) => 'learning_experience.$uid';
  static const deviceKey = 'learning_experience.device';
  static String tipKey(String uid, String tipId) =>
      'learning_experience.tip.$uid.$tipId';

  @override
  Future<LearningExperience?> read(String uid) async {
    final value = (await SharedPreferences.getInstance()).getString(
      accountKey(uid),
    );
    return value == null ? null : LearningExperience.parse(value);
  }

  @override
  Future<void> write(String uid, LearningExperience experience) async {
    await (await SharedPreferences.getInstance()).setString(
      accountKey(uid),
      experience.storageValue,
    );
  }

  @override
  Future<LearningExperience?> readDeviceDefault() async {
    final value = (await SharedPreferences.getInstance()).getString(deviceKey);
    return value == null ? null : LearningExperience.parse(value);
  }

  @override
  Future<void> writeDeviceDefault(LearningExperience experience) async {
    await (await SharedPreferences.getInstance()).setString(
      deviceKey,
      experience.storageValue,
    );
  }

  @override
  Future<bool> isTipDismissed(String uid, String tipId) async =>
      (await SharedPreferences.getInstance()).getBool(tipKey(uid, tipId)) ??
      false;

  @override
  Future<void> dismissTip(String uid, String tipId) async {
    await (await SharedPreferences.getInstance()).setBool(
      tipKey(uid, tipId),
      true,
    );
  }
}

/// In-memory storage for tests.
class MemoryExperienceStore implements LearningExperienceStore {
  final Map<String, LearningExperience> accounts = {};
  final Set<String> dismissedTips = {};
  LearningExperience? deviceDefault;

  @override
  Future<LearningExperience?> read(String uid) async => accounts[uid];

  @override
  Future<void> write(String uid, LearningExperience experience) async =>
      accounts[uid] = experience;

  @override
  Future<LearningExperience?> readDeviceDefault() async => deviceDefault;

  @override
  Future<void> writeDeviceDefault(LearningExperience experience) async =>
      deviceDefault = experience;

  @override
  Future<bool> isTipDismissed(String uid, String tipId) async =>
      dismissedTips.contains('$uid/$tipId');

  @override
  Future<void> dismissTip(String uid, String tipId) async =>
      dismissedTips.add('$uid/$tipId');
}

/// The one source of the current [LearningExperience].
///
/// The signed-in account's choice is loaded when the account is bound
/// ([bindAccount]); a missing choice means [LearningExperience.standard].
/// The per-account behaviour (device default, sign-up choice, sign-out) is
/// shared with the language preference through [AccountPreferenceController].
class LearningExperienceController
    extends AccountPreferenceController<LearningExperience> {
  LearningExperienceController({LearningExperienceStore? store})
    : this._(store ?? const SharedPreferencesExperienceStore());

  LearningExperienceController._(LearningExperienceStore store)
    : _tips = store,
      super(
        store: store,
        fallback: LearningExperience.standard,
        logLabel: 'learning experience',
      );

  final LearningExperienceStore _tips;

  LearningExperience get experience => value;
  ExperiencePresentation get presentation => ExperiencePresentation.of(value);
  bool get isEasy => value == LearningExperience.easy;

  /// The learner changed the setting. Saved for the signed-in account (and
  /// as this device's default). Learning data is not touched.
  Future<void> setExperience(LearningExperience experience) =>
      setValue(experience);

  /// Whether the signed-in learner closed the tip [tipId].
  Future<bool> isTipDismissed(String tipId) async {
    final uid = this.uid;
    if (uid == null) return false;
    return await guard(() => _tips.isTipDismissed(uid, tipId)) ?? false;
  }

  Future<void> dismissTip(String tipId) async {
    final uid = this.uid;
    if (uid == null) return;
    await guard(() => _tips.dismissTip(uid, tipId));
  }
}

/// Makes the [LearningExperienceController] available below it.
class LearningExperienceScope
    extends InheritedNotifier<LearningExperienceController> {
  const LearningExperienceScope({
    required LearningExperienceController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  /// The current experience; [LearningExperience.standard] when no scope
  /// exists (tests, the admin interface). Rebuilds the caller on change.
  static LearningExperience of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<LearningExperienceScope>()
          ?.notifier
          ?.experience ??
      LearningExperience.standard;

  static bool isEasy(BuildContext context) =>
      of(context) == LearningExperience.easy;

  /// The controller, without subscribing the caller to changes.
  static LearningExperienceController? controllerOf(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<LearningExperienceScope>()
          ?.notifier;
}
