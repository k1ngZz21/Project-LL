import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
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

/// Cloud Firestore: `learner_backups/{uid}` holds the revision and part
/// count; `learner_backups/{uid}/parts/{n}` holds the JSON in pieces, so a
/// long history never reaches Firestore's 1 MiB document limit. Only the
/// signed-in owner may read or write it (firestore.rules).
class FirestoreLearnerCloudStore implements LearnerCloudStore {
  FirestoreLearnerCloudStore(this.firestore);

  final FirebaseFirestore firestore;

  static const collection = 'learner_backups';
  static const partCharacters = 250000;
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

  @override
  Future<void> write(String uid, Map<String, Object?> backup) async {
    final json = jsonEncode(backup);
    final revision = const Uuid().v4();
    final parts = [
      for (var start = 0; start < json.length; start += partCharacters)
        json.substring(
          start,
          start + partCharacters > json.length
              ? json.length
              : start + partCharacters,
        ),
    ];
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
