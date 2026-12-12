import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../preferences/account_preference.dart';
import 'translations_ceb.dart';
import 'translations_fil.dart';

/// The languages LearnLite's interface can be shown in.
///
/// This is an interface preference only: it changes the words on buttons,
/// labels and messages. Lesson content, Subanen words and dictionary entries
/// are never translated by it. It is not an account role and is never sent
/// to Firebase, Firestore or the classroom server.
enum AppLanguage {
  english('en', 'English', 'English'),
  cebuano('ceb', 'Cebuano', 'Binisaya'),
  filipino('fil', 'Filipino', 'Filipino');

  const AppLanguage(this.code, this.englishName, this.nativeName);

  /// The value saved on the device (`en | ceb | fil`).
  final String code;

  /// The language's name in English.
  final String englishName;

  /// The language's name in that language, as shown to learners.
  final String nativeName;

  String get storageValue => code;

  /// Reads a saved value. Anything missing or unknown is [english], so
  /// accounts created before this setting existed keep English.
  static AppLanguage parse(String? value) {
    for (final language in values) {
      if (language.code == value) return language;
    }
    return english;
  }
}

/// Translates LearnLite's English interface text.
///
/// The English text itself is the key (gettext style), so a missing
/// translation simply shows the English. Placeholders are written
/// `{name}` and filled from [call]'s `args`.
class AppTranslator {
  const AppTranslator(this.language);

  static const english = AppTranslator(AppLanguage.english);

  final AppLanguage language;

  bool get isEnglish => language == AppLanguage.english;

  /// The translation table for [language] (empty for English).
  static Map<String, String> tableFor(AppLanguage language) =>
      switch (language) {
        AppLanguage.english => const {},
        AppLanguage.cebuano => cebuanoTranslations,
        AppLanguage.filipino => filipinoTranslations,
      };

  /// [english] in [language], with `{placeholders}` filled from [args].
  /// Falls back to the English text when no translation exists.
  String call(String english, [Map<String, Object?> args = const {}]) {
    final found = tableFor(language)[english];
    var text = (found == null || found.isEmpty) ? english : found;
    for (final entry in args.entries) {
      text = text.replaceAll('{${entry.key}}', '${entry.value}');
    }
    return text;
  }

  /// Whether [english] has a translation in [language].
  bool has(String english) =>
      isEnglish || (tableFor(language)[english]?.isNotEmpty ?? false);
}

/// Device storage, one language per account (`SharedPreferences`), next to
/// the Learning Experience setting.
///
/// Nothing here touches the SQLite learning database or the Firestore
/// learner backup, so no learning record can be changed by it.
class SharedPreferencesLanguageStore
    implements AccountPreferenceStore<AppLanguage> {
  const SharedPreferencesLanguageStore();

  static String accountKey(String uid) => 'app_language.$uid';
  static const deviceKey = 'app_language.device';

  @override
  Future<AppLanguage?> read(String uid) async {
    final value = (await SharedPreferences.getInstance()).getString(
      accountKey(uid),
    );
    return value == null ? null : AppLanguage.parse(value);
  }

  @override
  Future<void> write(String uid, AppLanguage value) async {
    await (await SharedPreferences.getInstance()).setString(
      accountKey(uid),
      value.storageValue,
    );
  }

  @override
  Future<AppLanguage?> readDeviceDefault() async {
    final value = (await SharedPreferences.getInstance()).getString(deviceKey);
    return value == null ? null : AppLanguage.parse(value);
  }

  @override
  Future<void> writeDeviceDefault(AppLanguage value) async {
    await (await SharedPreferences.getInstance()).setString(
      deviceKey,
      value.storageValue,
    );
  }
}

/// In-memory storage for tests.
class MemoryLanguageStore implements AccountPreferenceStore<AppLanguage> {
  final Map<String, AppLanguage> accounts = {};
  AppLanguage? deviceDefault;

  @override
  Future<AppLanguage?> read(String uid) async => accounts[uid];

  @override
  Future<void> write(String uid, AppLanguage value) async =>
      accounts[uid] = value;

  @override
  Future<AppLanguage?> readDeviceDefault() async => deviceDefault;

  @override
  Future<void> writeDeviceDefault(AppLanguage value) async =>
      deviceDefault = value;
}

/// The one source of the current interface language.
///
/// Before sign-in it shows the language last used on this device. After
/// sign-in it shows the account's own language; an account that never chose
/// one is shown in English.
class LanguageController extends AccountPreferenceController<AppLanguage> {
  LanguageController({AccountPreferenceStore<AppLanguage>? store})
    : super(
        store: store ?? const SharedPreferencesLanguageStore(),
        fallback: AppLanguage.english,
        logLabel: 'language',
      );

  AppLanguage get language => value;
  AppTranslator get translator => AppTranslator(value);

  /// The learner picked a language. Applied at once everywhere; saved for
  /// the signed-in account (and as this device's default).
  Future<void> setLanguage(AppLanguage language) => setValue(language);
}

/// Makes the [LanguageController] available below it.
class LanguageScope extends InheritedNotifier<LanguageController> {
  const LanguageScope({
    required LanguageController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  /// The current language; English when no scope exists (tests, the admin
  /// interface). Rebuilds the caller on change.
  static AppLanguage of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<LanguageScope>()
          ?.notifier
          ?.language ??
      AppLanguage.english;

  /// The controller, without subscribing the caller to changes.
  static LanguageController? controllerOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LanguageScope>()?.notifier;
}

/// `context.tr('English text')`: the text in the current language.
extension AppTranslation on BuildContext {
  AppTranslator get translator => AppTranslator(LanguageScope.of(this));

  String tr(String english, [Map<String, Object?> args = const {}]) =>
      translator(english, args);
}

/// A [Text] whose English [data] is shown in the current language.
///
/// Const-constructible, so `const Text('Sign out')` can become
/// `const TrText('Sign out')` without changing the widget tree.
class TrText extends StatelessWidget {
  const TrText(
    this.data, {
    this.args = const {},
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.semanticsLabel,
    super.key,
  });

  final String data;
  final Map<String, Object?> args;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.translator;
    final label = semanticsLabel;
    return Text(
      t(data, args),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
      semanticsLabel: label == null ? null : t(label, args),
    );
  }
}
