import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

/// Where each account's learner backup is kept online, so a reinstalled app
/// gets its profile and progress back (see `LearnerBackup`).
abstract interface class LearnerCloudStore {
  /// The account's backup, or `null` when it has none. Throws when the
  /// store cannot be reached.
  Future<Map<String, Object?>?> read(String uid);

  Future<void> write(String uid, Map<String, Object?> backup);

  Future<void> delete(String uid);
}

/// A backup too large to upload: it would need more than
/// [FirestoreLearnerCloudStore.maxParts] parts. Thrown before anything is
/// sent, so the previous online backup and this phone's data are unchanged.
class LearnerBackupTooLargeException implements Exception {
  const LearnerBackupTooLargeException({
    required this.parts,
    required this.characters,
  });

  /// Parts the backup would need.
  final int parts;

  /// Length of the backup's JSON, in UTF-16 code units.
  final int characters;

  @override
  String toString() =>
      'LearnerBackupTooLargeException: the backup is $characters characters '
      'and would need $parts parts; at most '
      '${FirestoreLearnerCloudStore.maxParts} parts of '
      '${FirestoreLearnerCloudStore.partCharacters} characters are allowed. '
      'Nothing was uploaded: the previous online backup and the progress on '
      'this phone are unchanged.';
}

/// Cloud Firestore: `learner_backups/{uid}` holds the revision and part
/// count; `learner_backups/{uid}/parts/{n}` holds the JSON in pieces, so a
/// long history never reaches Firestore's 1 MiB document limit. Only the
/// signed-in owner may read or write it (firestore.rules).
class FirestoreLearnerCloudStore implements LearnerCloudStore {
  FirestoreLearnerCloudStore(this.firestore);

  final FirebaseFirestore firestore;

  static const collection = 'learner_backups';
  /// Longest part, in UTF-16 code units (`data.size()` in firestore.rules).
  static const partCharacters = 250000;

  /// Most parts in one backup (part IDs "0" to "39" in firestore.rules).
  static const maxParts = 40;
  static const _server = GetOptions(source: Source.server);

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      firestore.collection(collection).doc(uid);

  @override
  Future<Map<String, Object?>?> read(String uid) async {
    final head = await _doc(uid).get(_server);
    final data = head.data();
    if (data == null) return null;
    final count = data['parts'];
    final revision = data['revision'];
    if (count is! int || revision is! String) return null;
    final parts = await _doc(uid).collection('parts').get(_server);
    final byIndex = {for (final doc in parts.docs) doc.id: doc.data()};
    final buffer = StringBuffer();
    for (var index = 0; index < count; index++) {
      final part = byIndex['$index'];
      if (part == null || part['revision'] != revision) {
        throw StateError('The online backup is being updated. Try again.');
      }
      buffer.write(part['data'] as String);
    }
    final decoded = jsonDecode(buffer.toString());
    return decoded is Map ? Map<String, Object?>.from(decoded) : null;
  }

  /// [backup] as JSON in the pieces [write] uploads. Throws
  /// [LearnerBackupTooLargeException] when it needs more than [maxParts].
  @visibleForTesting
  static List<String> uploadParts(Map<String, Object?> backup) {
    // jsonEncode writes an unpaired surrogate as a \uXXXX escape (UTF-8
    // could not carry it), so every piece is valid text.
    final json = jsonEncode(backup);
    final parts = splitBackup(json);
    if (parts.length > maxParts) {
      throw LearnerBackupTooLargeException(
        parts: parts.length,
        characters: json.length,
      );
    }
    return parts;
  }

  /// [json] in pieces of at most [size] UTF-16 code units. A piece never
  /// ends between the two halves of a surrogate pair (an emoji), since each
  /// piece travels as UTF-8 on its own. Joined, the pieces are [json].
  @visibleForTesting
  static List<String> splitBackup(String json, {int size = partCharacters}) {
    assert(size >= 2);
    final parts = <String>[];
    var start = 0;
    while (start < json.length) {
      var end = start + size;
      if (end >= json.length) {
        end = json.length;
      } else if (_isHighSurrogate(json.codeUnitAt(end - 1))) {
        end--;
      }
      parts.add(json.substring(start, end));
      start = end;
    }
    return parts;
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

  @override
  Future<void> write(String uid, Map<String, Object?> backup) async {
    // Checked before anything is sent: an oversized backup leaves the
    // online one as it is.
    final parts = uploadParts(backup);
    final revision = const Uuid().v4();
    final existing = await _doc(uid).collection('parts').get(_server);
    final batch = firestore.batch();
    for (var index = 0; index < parts.length; index++) {
      batch.set(_doc(uid).collection('parts').doc('$index'), {
        'revision': revision,
        'data': parts[index],
      });
    }
    for (final doc in existing.docs) {
      final index = int.tryParse(doc.id);
      if (index == null || index >= parts.length) batch.delete(doc.reference);
    }
    batch.set(_doc(uid), {
      'format': backup['format'],
      'revision': revision,
      'parts': parts.length,
      'updated_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  @override
  Future<void> delete(String uid) async {
    final existing = await _doc(uid).collection('parts').get(_server);
    final batch = firestore.batch();
    for (final doc in existing.docs) {
      batch.delete(doc.reference);
    }
    batch.delete(_doc(uid));
    await batch.commit();
  }
}
