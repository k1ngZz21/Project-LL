import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';

/// The original 64-bit implementation (Dart VM only). Fnv1a64 must match it
/// exactly, so devices that stored the old fingerprint do not re-import.
String reference(Iterable<int> values) {
  var hash = 0xcbf29ce484222325;
  void mix(int value) {
    hash ^= value & 0xff;
    hash *= 0x100000001b3;
    hash ^= (value >> 8) & 0xff;
    hash *= 0x100000001b3;
  }

  values.forEach(mix);
  return hash.toUnsigned(64).toRadixString(16);
}

String split(Iterable<int> values) {
  final hash = Fnv1a64();
  values.forEach(hash.mix);
  return hash.hex;
}

void main() {
  test('Fnv1a64 matches the original 64-bit fingerprint', () {
    final inputs = <List<int>>[
      [],
      [1],
      [1, 0x1f],
      'gempya seselem'.codeUnits,
      'Ñ ñ é – “quotes” 漢字 🙂'.codeUnits,
      List<int>.generate(5000, (i) => (i * 7919) % 0x10000),
    ];
    for (final values in inputs) {
      expect(split(values), reference(values), reason: 'input length ${values.length}');
    }
  });
}
