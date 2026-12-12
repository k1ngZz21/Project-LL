import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/admin/glassy/glassy.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/widgets/formatted_text.dart';
import 'package:learnlite/widgets/learnlite_search_field.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('formatted text', () {
    test('removes heading marks, hashtags, bold and bullet symbols', () {
      const reply =
          '### Greetings\n'
          '**Hello** is a greeting. #Subanen #learn\n'
          '- first\n'
          '* second\n'
          '---\n'
          'Use `code` and *care*.';
      expect(
        formattedPlain(reply),
        'Greetings\n'
        'Hello is a greeting. Subanen learn\n'
        '•  first\n'
        '•  second\n'
        'Use code and care.',
      );
    });

    test('leaves ordinary text, numbers and C# untouched', () {
      const text = 'Lesson #1 costs 5 * 3 points in C#.';
      expect(formattedPlain(text), text);
    });

    test('heading and bold become bold spans', () {
      final spans = formattedSpans('# Title\n**b** x', const TextStyle());
      final bold = spans
          .whereType<TextSpan>()
          .where((s) => s.style?.fontWeight == FontWeight.w700)
          .map((s) => s.text)
          .toList();
      expect(bold, ['Title', 'b']);
    });
  });

  group('search field', () {
    testWidgets('clear button appears with text, clears and closes keyboard', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var cleared = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LearnLiteSearchField(
              controller: controller,
              hint: 'Search',
              onCleared: () => cleared++,
            ),
          ),
        ),
      );
      expect(find.byTooltip('Clear search'), findsNothing);

      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'tubig');
      await tester.pump();
      expect(find.byTooltip('Clear search'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(controller.text, isEmpty);
      expect(cleared, 1);
      expect(find.byTooltip('Clear search'), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
    });
  });

  testWidgets('admin search clears with its own button', (tester) async {
    final changes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlassTextField(
            hint: 'Search learners',
            clearable: true,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    expect(find.byTooltip('Clear search'), findsNothing);
    await tester.enterText(find.byType(TextFormField), 'ana');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(changes.last, '');
    expect(find.text('ana'), findsNothing);
    expect(find.byTooltip('Clear search'), findsNothing);
  });

  group('usernames on this phone', () {
    late LearningDatabase database;

    setUp(() async {
      database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await database.database;
    });

    tearDown(() => database.close());

    Future<void> create(String uid, String username) => database.createLearner(
      uid: uid,
      email: '$uid@example.com',
      username: username,
      fullName: 'Learner',
      learningPreference: 'both',
    );

    test('an abandoned sign-up does not keep its username', () async {
      await create('old', 'juan');
      expect(await database.usernameAvailable('Juan'), isTrue);

      await database.releaseAbandonedUsername('juan');
      await create('new', 'juan');
      expect((await database.learner('new'))!['username'], 'juan');
      expect((await database.learner('old'))!['username'], 'learner_old');
    });

    test('a used profile keeps its username', () async {
      await create('used', 'maria');
      await database.updateLearner('used', {'avatar_completed': 1});
      expect(await database.usernameAvailable('maria'), isFalse);

      await database.releaseAbandonedUsername('maria');
      expect((await database.learner('used'))!['username'], 'maria');
    });

    test('finds the email for a username, ignoring case', () async {
      await create('u1', 'Pedro_1');
      expect(await database.emailForUsername('pedro_1'), 'u1@example.com');
      expect(await database.emailForUsername('nobody'), isNull);
    });
  });
}
