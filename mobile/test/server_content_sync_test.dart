import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _module(int id, String title, {int lessons = 1}) => {
  'id': id,
  'title': title,
  'description': '$title description',
  'updated_at': '2026-11-22T00:00:00+00:00',
  'lesson_count': lessons,
  'lessons': [
    for (var i = 0; i < lessons; i++)
      {
        'index': i,
        'title': '$title lesson ${i + 1}',
        'content': 'Content ${i + 1}',
        'phrase': null,
        'keywords': <String>[],
        'quiz': [
          {
            'question': 'Q${i + 1}?',
            'choices': ['a', 'b'],
            'correct_answer_index': 1,
            'explanation': null,
          },
        ],
      },
  ],
};

Map<String, dynamic> _entry(int id, String word, {bool verified = false}) => {
  'id': id,
  'subanen_word': word,
  'english_translation': 'English $word',
  'bisaya_translation': null,
  'definition': 'Meaning of $word',
  'example_sentence': null,
  'pronunciation': null,
  'module': 'Greetings',
  'topic': null,
  'source': verified ? 'Elder A' : null,
  'review_status': verified ? 'verified' : 'pending_review',
  'is_verified': verified,
  'is_active': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late LearningDatabase database;

  setUp(() async {
    database = LearningDatabase(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    await database.database;
  });

  tearDown(() => database.close());

  Future<List<Map<String, Object?>>> published() =>
      database.modules(uid: null);

  test('stores server modules and dictionary entries offline', () async {
    final counts = await database.applyServerContent(
      modules: [_module(7, 'Greetings', lessons: 2)],
      dictionary: [_entry(3, 'Kumusta', verified: true), _entry(4, 'Salamat')],
    );
    expect(counts.modules, 1);
    expect(counts.entries, 2);

    final modules = await published();
    final synced = modules.singleWhere((m) => m['title'] == 'Greetings');
    final lessons = synced['lessons']! as List;
    expect(lessons, hasLength(2));
    expect(((lessons.first as Map)['quiz'] as List).single, containsPair('correct_answer_index', 1));

    final catalog = await database.vocabularyCatalog();
    final words = {for (final e in catalog.vocabulary) e.subanen: e};
    expect(words['Kumusta']!.reviewStatus, 'Verified');
    expect(words['Salamat']!.reviewStatus, 'Pending review');
    expect(words['Kumusta']!.notes, 'Meaning of Kumusta');
    expect(await database.lastServerSync(), isNotNull);
  });

  test('updates in place and keeps learner progress', () async {
    await database.applyServerContent(modules: [_module(7, 'Greetings')], dictionary: []);
    final localId = (await published()).singleWhere((m) => m['title'] == 'Greetings')['id']! as int;

    await database.createLearner(
      uid: 'learner-1',
      email: 'learner@example.com',
      username: 'learner1',
      fullName: 'Learner One',
      learningPreference: 'both',
    );
    await database.completeLesson('learner-1', localId, 0);

    await database.applyServerContent(
      modules: [_module(7, 'Greetings, revised', lessons: 2)],
      dictionary: [],
    );
    final modules = await database.modules(uid: 'learner-1');
    final updated = modules.singleWhere((m) => m['id'] == localId);
    expect(updated['title'], 'Greetings, revised');
    expect(updated['lesson_count'], 2);
    expect(updated['completed_lessons'], 1);
  });

  test('unpublishes removed modules and hides removed entries, then restores them', () async {
    await database.applyServerContent(
      modules: [_module(7, 'Greetings'), _module(8, 'Numbers')],
      dictionary: [_entry(3, 'Kumusta'), _entry(4, 'Salamat')],
    );

    final counts = await database.applyServerContent(
      modules: [_module(7, 'Greetings')],
      dictionary: [_entry(3, 'Kumusta')],
    );
    expect(counts.unpublishedModules, 1);
    expect(counts.hiddenEntries, 1);
    expect((await published()).map((m) => m['title']), isNot(contains('Numbers')));
    expect(
      (await database.vocabularyCatalog()).vocabulary.map((e) => e.subanen),
      isNot(contains('Salamat')),
    );

    await database.applyServerContent(
      modules: [_module(7, 'Greetings'), _module(8, 'Numbers')],
      dictionary: [_entry(3, 'Kumusta'), _entry(4, 'Salamat')],
    );
    expect((await published()).map((m) => m['title']), contains('Numbers'));
    expect(
      (await database.vocabularyCatalog()).vocabulary.map((e) => e.subanen),
      contains('Salamat'),
    );
  });

  test('invalid server content changes nothing', () async {
    await database.applyServerContent(modules: [_module(7, 'Greetings')], dictionary: []);
    final broken = _module(8, 'Broken');
    ((broken['lessons'] as List).first as Map)['quiz'] = [
      {'question': 'Q?', 'choices': ['only one'], 'correct_answer_index': 0},
    ];
    await expectLater(
      database.applyServerContent(modules: [broken], dictionary: []),
      throwsFormatException,
    );
    final titles = (await published()).map((m) => m['title']);
    expect(titles, contains('Greetings'));
    expect(titles, isNot(contains('Broken')));
  });

  test('stores lesson and word media and points content at it', () async {
    final module = _module(7, 'Greetings');
    final lesson = (module['lessons'] as List).first as Map<String, dynamic>;
    lesson['audio_url'] = '/resources/aud-1';
    lesson['image_url'] = '/resources/img-1';
    final entry = _entry(3, 'Kumusta')..['audio_url'] = '/resources/word-1';

    final counts = await database.applyServerContent(
      modules: [module],
      dictionary: [entry],
      media: {
        'aud-1': const ServerMedia(mediaType: 'audio/mpeg', bytes: [1, 2, 3]),
        'img-1': const ServerMedia(mediaType: 'image/png', bytes: [4, 5]),
        'word-1': const ServerMedia(mediaType: 'audio/mpeg', bytes: [6]),
      },
    );
    expect(counts.mediaDownloaded, 3);

    final stored = (await published()).singleWhere((m) => m['title'] == 'Greetings');
    final storedLesson = (stored['lessons']! as List).first as Map;
    expect(storedLesson['audio_url'], 'local://resource/server-aud-1');
    expect(storedLesson['image_url'], 'local://resource/server-img-1');
    expect(await database.resourceBytes('server-aud-1'), [1, 2, 3]);
    final db = await database.database;
    final word = await db.query('vocabulary', where: 'source_key = ?', whereArgs: ['server:3']);
    expect(word.single['audio_url'], 'local://resource/server-word-1');
    expect(await database.serverMediaSizes(), {'aud-1': 3, 'img-1': 2, 'word-1': 1});
    expect(await database.storedBytes(), 6);

    // Next sync: the image is removed from the lesson; the audio is unchanged.
    lesson.remove('image_url');
    final second = await database.applyServerContent(
      modules: [module],
      dictionary: [entry],
      media: {
        'aud-1': const ServerMedia(mediaType: 'audio/mpeg'),
        'word-1': const ServerMedia(mediaType: 'audio/mpeg'),
      },
    );
    expect(second.mediaDownloaded, 0);
    expect(second.mediaRemoved, 1);
    expect(await database.resourceBytes('server-img-1'), isNull);
    expect(await database.resourceBytes('server-aud-1'), [1, 2, 3]);
  });

  test('a lesson URL with no downloaded file is dropped', () async {
    final module = _module(7, 'Greetings');
    ((module['lessons'] as List).first as Map)['audio_url'] = '/resources/missing';
    await database.applyServerContent(modules: [module], dictionary: []);
    final stored = (await published()).singleWhere((m) => m['title'] == 'Greetings');
    expect(((stored['lessons']! as List).first as Map)['audio_url'], isNull);
  });

  group('ServerContentSync', () {
    http.Request? lastRequest;
    setUp(() => lastRequest = null);

    ServerContentSync client(
      MockClientHandler handler, {
      String apiBaseUrl = 'http://192.168.1.20:8000',
      bool releaseMode = false,
      bool allowLanHttp = false,
      Future<String?> Function()? token,
    }) => ServerContentSync(
      database: database,
      idTokenProvider: token ?? () async => 'id-token',
      apiBaseUrl: apiBaseUrl,
      client: MockClient((request) {
        lastRequest = request;
        return handler(request);
      }),
      releaseMode: releaseMode,
      allowLanHttp: allowLanHttp,
    );

    test('downloads content with the Firebase token', () async {
      final sync = client(
        (_) async => http.Response(
          jsonEncode({
            'generated_at': '2026-11-22T00:00:00+00:00',
            'modules': [_module(7, 'Greetings')],
            'dictionary': [_entry(3, 'Kumusta')],
          }),
          200,
        ),
      );
      final result = await sync.sync();
      expect(lastRequest!.url.toString(), 'http://192.168.1.20:8000/content/sync');
      expect(lastRequest!.headers['Authorization'], 'Bearer id-token');
      expect(result.counts.modules, 1);
      expect(result.summary, contains('1 module'));
      expect((await published()).map((m) => m['title']), contains('Greetings'));
    });

    test('downloads only new media files', () async {
      final requested = <String>[];
      final module = _module(7, 'Greetings');
      ((module['lessons'] as List).first as Map)['audio_url'] = '/resources/aud-1';
      final body = jsonEncode({
        'modules': [module],
        'dictionary': <Object>[],
        'resources': [
          {'id': 'aud-1', 'media_type': 'audio/mpeg', 'size_bytes': 3, 'url': '/content/resources/aud-1'},
        ],
      });
      final sync = client((request) async {
        requested.add(request.url.path);
        if (request.url.path == '/content/resources/aud-1') {
          expect(request.headers['Authorization'], 'Bearer id-token');
          return http.Response.bytes([1, 2, 3], 200, headers: {'content-type': 'audio/mpeg'});
        }
        return http.Response(body, 200);
      });

      final first = await sync.sync();
      expect(first.counts.mediaDownloaded, 1);
      expect(first.summary, contains('1 audio or picture file'));
      expect(await database.resourceBytes('server-aud-1'), [1, 2, 3]);

      requested.clear();
      final second = await sync.sync();
      expect(second.counts.mediaDownloaded, 0);
      expect(requested, ['/content/sync']);
    });

    test('reports measured progress: checking, each file, saving', () async {
      final module = _module(7, 'Greetings');
      final lesson = (module['lessons'] as List).first as Map;
      lesson['audio_url'] = '/resources/aud-1';
      lesson['image_url'] = '/resources/img-1';
      final body = jsonEncode({
        'modules': [module],
        'dictionary': <Object>[],
        'resources': [
          {'id': 'aud-1', 'media_type': 'audio/mpeg', 'size_bytes': 3},
          {'id': 'img-1', 'media_type': 'image/png', 'size_bytes': 2},
        ],
      });
      final sync = client((request) async {
        if (request.url.path == '/content/resources/aud-1') {
          return http.Response.bytes([1, 2, 3], 200);
        }
        if (request.url.path == '/content/resources/img-1') {
          return http.Response.bytes([1, 2], 200);
        }
        return http.Response(body, 200);
      });
      final seen = <ContentSyncProgress>[];
      await sync.sync(onProgress: seen.add);

      expect(seen.first.stage, ContentSyncStage.checking);
      expect(seen.first.fraction, isNull);
      final downloads = seen
          .where((p) => p.stage == ContentSyncStage.downloading)
          .toList();
      expect(downloads.map((p) => p.fraction), [0.0, 0.5, 1.0]);
      expect(downloads.last.detail, '2 of 2 files');
      expect(seen.last.stage, ContentSyncStage.saving);
      expect(seen.last.fraction, isNull);

      // Nothing new to download: no download stage, no invented progress.
      seen.clear();
      await sync.sync(onProgress: seen.add);
      expect(
        seen.map((p) => p.stage),
        isNot(contains(ContentSyncStage.downloading)),
      );
    });

    test('a failed media download changes nothing', () async {
      final module = _module(7, 'Greetings');
      ((module['lessons'] as List).first as Map)['audio_url'] = '/resources/aud-1';
      final sync = client((request) async {
        if (request.url.path.startsWith('/content/resources/')) {
          return http.Response(jsonEncode({'detail': 'Resource not found.'}), 404);
        }
        return http.Response(
          jsonEncode({
            'modules': [module],
            'dictionary': <Object>[],
            'resources': [
              {'id': 'aud-1', 'media_type': 'audio/mpeg', 'size_bytes': 3},
            ],
          }),
          200,
        );
      });
      await expectLater(sync.sync(), throwsA(isA<ContentSyncFailure>()));
      expect((await published()).map((m) => m['title']), isNot(contains('Greetings')));
      expect(await database.lastServerSync(), isNull);
    });

    test('refuses unsafe media IDs', () async {
      final sync = client(
        (_) async => http.Response(
          jsonEncode({
            'modules': <Object>[],
            'dictionary': <Object>[],
            'resources': [
              {'id': '../../secret', 'media_type': 'audio/mpeg', 'size_bytes': 1},
            ],
          }),
          200,
        ),
      );
      await expectLater(sync.sync(), throwsA(isA<ContentSyncFailure>()));
    });

    test('explains server errors without changing content', () async {
      final sync = client(
        (_) async => http.Response(jsonEncode({'detail': 'Not Found'}), 404),
      );
      await expectLater(
        sync.sync(),
        throwsA(
          isA<ContentSyncFailure>().having(
            (f) => f.message,
            'message',
            contains('does not offer content sync'),
          ),
        ),
      );
      expect(await database.lastServerSync(), isNull);
    });

    test('needs a signed-in learner', () async {
      final sync = client(
        (_) async => http.Response('{}', 200),
        token: () async => null,
      );
      await expectLater(sync.sync(), throwsA(isA<ContentSyncFailure>()));
      expect(lastRequest, isNull);
    });

    test('release builds need HTTPS unless LAN HTTP is allowed', () {
      expect(client((_) async => http.Response('', 200), releaseMode: true).isConfigured, isFalse);
      expect(
        client((_) async => http.Response('', 200), releaseMode: true, allowLanHttp: true).isConfigured,
        isTrue,
      );
      expect(client((_) async => http.Response('', 200), apiBaseUrl: '').isConfigured, isFalse);
    });

    test('automatic sync waits between runs and never throws', () async {
      var calls = 0;
      final sync = client((_) async {
        calls++;
        return http.Response(
          jsonEncode({'modules': <Object>[], 'dictionary': <Object>[]}),
          200,
        );
      });
      expect(await sync.syncIfDue(), isNotNull);
      expect(await sync.syncIfDue(), isNull);
      expect(calls, 1);
    });

    test('automatic sync stays quiet when the server is offline', () async {
      final failing = client((_) async => throw http.ClientException('offline'));
      expect(await failing.syncIfDue(), isNull);
      expect(lastRequest, isNotNull);
      expect(await database.lastServerSync(), isNull);
    });
  });

  // ---- Progress reports to the classroom server (decision D8) ----

  group('progress report', () {
    final content = jsonEncode({
      'modules': [_module(7, 'Greetings', lessons: 2)],
      'dictionary': [_entry(3, 'Kumusta')],
    });

    ServerContentSync reporting(
      List<http.Request> sent, {
      int reportStatus = 200,
      int syncStatus = 200,
      Future<Map<String, Object?>?> Function()? report,
    }) => ServerContentSync(
      database: database,
      idTokenProvider: () async => 'id-token',
      apiBaseUrl: 'http://192.168.1.20:8000',
      releaseMode: false,
      progressReport: report ?? () async => {'xp': 5},
      client: MockClient((request) async {
        sent.add(request);
        if (request.url.path == '/content/progress') {
          return http.Response('{"received_at": "x"}', reportStatus);
        }
        return http.Response(syncStatus == 200 ? content : '{"detail": "down"}', syncStatus);
      }),
    );

    test('are off in this release unless the build opts in', () async {
      expect(ServerContentSync.progressReportsEnabled, isFalse);

      // The app wires no report when the flag is off: a sync sends nothing.
      final sent = <http.Request>[];
      await ServerContentSync(
        database: database,
        idTokenProvider: () async => 'id-token',
        apiBaseUrl: 'http://192.168.1.20:8000',
        releaseMode: false,
        client: MockClient((request) async {
          sent.add(request);
          return http.Response(content, 200);
        }),
      ).sync();
      expect(sent, isNotEmpty);
      expect(sent.where((r) => r.url.path == '/content/progress'), isEmpty);
      expect(sent.every((r) => r.method == 'GET'), isTrue);
    });

    test('is sent with the Firebase token after a successful sync', () async {
      final sent = <http.Request>[];
      final result = await reporting(sent).sync();
      final post = sent.singleWhere((r) => r.url.path == '/content/progress');
      expect(post.method, 'POST');
      expect(post.headers['Authorization'], 'Bearer id-token');
      expect(jsonDecode(post.body), {'xp': 5});
      expect(result.progressReported, isTrue);
    });

    test('a refused or failed report never fails the sync', () async {
      final sent = <http.Request>[];
      final result = await reporting(sent, reportStatus: 500).sync();
      expect(result.counts.modules, 1);
      expect(result.progressReported, isFalse);

      final throwing = await reporting(<http.Request>[], report: () async => throw StateError('db')).sync();
      expect(throwing.progressReported, isFalse);
    });

    test('nothing is sent without a report or when the sync fails', () async {
      final sent = <http.Request>[];
      await reporting(sent, report: () async => null).sync();
      expect(sent.where((r) => r.url.path == '/content/progress'), isEmpty);

      final failed = <http.Request>[];
      await expectLater(reporting(failed, syncStatus: 503).sync(), throwsA(isA<ContentSyncFailure>()));
      expect(failed.where((r) => r.url.path == '/content/progress'), isEmpty);
    });

    test('summarises lessons, quizzes and missed words without answers', () async {
      await database.createLearner(
        uid: 'ana',
        email: 'ana@example.test',
        username: 'ana',
        fullName: 'Ana Reyes',
        learningPreference: 'both',
      );
      await database.applyServerContent(
        modules: [_module(7, 'Greetings', lessons: 2)],
        dictionary: const [],
      );
      final local = (await published()).singleWhere((m) => m['title'] == 'Greetings')['id']! as int;
      await database.submitQuiz('ana', local, 0, [1]); // correct
      await database.submitQuiz('ana', local, 0, [0]); // retry, wrong
      await database.addHistory(
        id: 'ana_vq_1',
        uid: 'ana',
        eventType: 'vocabulary_quiz_completed',
        eventData: {
          'category': 'all',
          'responses': [
            {'english': 'water', 'selected_answer': 'apuy', 'correct_answer': 'sawa'},
            {'english': 'water', 'selected_answer': 'tubig', 'correct_answer': 'sawa'},
            {'english': 'fire', 'selected_answer': 'apuy', 'correct_answer': 'apuy'},
          ],
        },
      );

      final report = await database.progressReport('ana', streakDays: 2);
      expect(report['display_name'], 'Ana Reyes');
      expect(report['streak_days'], 2);
      expect(report['lessons_completed'], 1);
      expect(report['quiz_attempts'], 2);
      expect(report['quiz_average_percent'], 100, reason: 'best score per lesson');
      expect(report['vocabulary_quizzes'], 1);
      final greetings = (report['modules']! as List).cast<Map>().singleWhere((m) => m['title'] == 'Greetings');
      expect(greetings['server_module_id'], 7);
      expect(greetings['lessons_total'], 2);
      expect(greetings['lessons_completed'], 1);
      expect(greetings['best_quiz_percent'], 100);
      expect(report['missed_words'], [
        {'word': 'water', 'answer': 'sawa', 'misses': 2},
      ]);
      // Only summaries: no individual answers leave the phone.
      expect(jsonEncode(report), isNot(contains('apuy')));
      expect(jsonEncode(report), isNot(contains('tubig')));
    });
  });
}
