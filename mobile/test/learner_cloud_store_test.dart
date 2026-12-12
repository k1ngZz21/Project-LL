import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learner_cloud_store.dart';

/// Fails the test on any use: proves a write was refused before Firestore
/// was contacted.
class _UntouchedFirestore implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Firestore was used: ${invocation.memberName}');
}

const _emoji = '\u{1F600}'; // Two UTF-16 code units, four UTF-8 bytes.

bool _isHigh(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
bool _isLow(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// Each part as it arrives after travelling on its own as UTF-8 (what
/// Firestore stores), joined again as the reader does.
String _throughFirestore(List<String> parts) =>
    parts.map((part) => utf8.decode(utf8.encode(part))).join();

/// The pieces are whole: joined they give [json], each is at most [size]
/// code units, none splits a surrogate pair, and each survives UTF-8.
void _expectWhole(List<String> parts, String json, int size) {
  expect(parts.join(), json);
  for (final part in parts) {
    expect(part.length, lessThanOrEqualTo(size));
    expect(_isHigh(part.codeUnitAt(part.length - 1)), isFalse);
    expect(_isLow(part.codeUnitAt(0)), isFalse);
    expect(utf8.decode(utf8.encode(part)), part);
  }
  expect(_throughFirestore(parts), json);
  expect(_throughFirestore(parts).contains('�'), isFalse);
}

void main() {
  group('backup pieces keep every character', () {
    const size = 10;
    // The emoji's two halves land at indexes [at] and [at] + 1.
    String withEmojiAt(int at) =>
        '${'a' * at}$_emoji${'b' * (2 * size - at - 2)}';

    test('emoji ending just before a boundary', () {
      final json = withEmojiAt(size - 2);
      _expectWhole(FirestoreLearnerCloudStore.splitBackup(json, size: size),
          json, size);
    });

    test('emoji across a boundary moves whole to the next piece', () {
      final json = withEmojiAt(size - 1);
      final parts = FirestoreLearnerCloudStore.splitBackup(json, size: size);
      _expectWhole(parts, json, size);
      expect(parts.first.length, size - 1);
      expect(parts[1].startsWith(_emoji), isTrue);
    });

    test('emoji starting just after a boundary', () {
      final json = withEmojiAt(size);
      _expectWhole(FirestoreLearnerCloudStore.splitBackup(json, size: size),
          json, size);
    });

    test('text made only of emoji, with an odd piece size', () {
      final json = _emoji * 25;
      _expectWhole(FirestoreLearnerCloudStore.splitBackup(json, size: 7),
          json, 7);
    });

    test('a real backup with an emoji at the 250000th character', () {
      // {"n":"aaa…😀b"}: the emoji's first half is the 250000th unit.
      const prefix = '{"n":"';
      final backup = <String, Object?>{
        'n': '${'a' * (249999 - prefix.length)}$_emoji b',
      };
      final json = jsonEncode(backup);
      expect(json.codeUnitAt(249999), _emoji.codeUnitAt(0));
      final parts = FirestoreLearnerCloudStore.uploadParts(backup);
      expect(parts, hasLength(2));
      _expectWhole(parts, json, FirestoreLearnerCloudStore.partCharacters);
      expect(jsonDecode(_throughFirestore(parts)), backup);
    });

    test('a backup of 300000 emoji round-trips unchanged', () {
      final backup = <String, Object?>{'format': 1, 'n': _emoji * 300000};
      final parts = FirestoreLearnerCloudStore.uploadParts(backup);
      _expectWhole(parts, jsonEncode(backup),
          FirestoreLearnerCloudStore.partCharacters);
      expect(jsonDecode(_throughFirestore(parts)), backup);
    });

    test('an unpaired surrogate is escaped by jsonEncode, not replaced', () {
      final backup = <String, Object?>{
        'format': 1,
        'lone_high': 'x\uD83D',
        'lone_low': '\uDE00y',
        'after_backslash': '\\\uD800',
        'pair': _emoji,
      };
      final json = jsonEncode(backup);
      expect(json, contains(r'\ud83d'));
      expect(json, contains(r'\ude00'));
      expect(json, contains(_emoji));
      final parts = FirestoreLearnerCloudStore.splitBackup(json, size: 7);
      _expectWhole(parts, json, 7);
      expect(jsonDecode(_throughFirestore(parts)), backup);
    });
  });

  group('the 40-part limit', () {
    // {"n":"aaa…"} is the string's length plus 8 characters.
    Map<String, Object?> backupOf(int characters) => {'n': 'a' * (characters - 8)};

    test('a backup of exactly 40 full parts is accepted', () {
      final backup = backupOf(40 * FirestoreLearnerCloudStore.partCharacters);
      expect(FirestoreLearnerCloudStore.uploadParts(backup), hasLength(40));
    });

    test('a backup needing 41 parts is refused before Firestore is used',
        () async {
      final backup =
          backupOf(40 * FirestoreLearnerCloudStore.partCharacters + 1);
      expect(
        () => FirestoreLearnerCloudStore.uploadParts(backup),
        throwsA(isA<LearnerBackupTooLargeException>()
            .having((error) => error.parts, 'parts', 41)),
      );
      final store = FirestoreLearnerCloudStore(_UntouchedFirestore());
      await expectLater(
        store.write('learner-a', backup),
        throwsA(isA<LearnerBackupTooLargeException>()),
      );
      expect(
        const LearnerBackupTooLargeException(parts: 41, characters: 1)
            .toString(),
        contains('Nothing was uploaded'),
      );
    });
  });
}
