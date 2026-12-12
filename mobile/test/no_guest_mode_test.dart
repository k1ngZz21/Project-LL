import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';

void main() {
  // There is no guest mode: without a signed-in account the gateway neither
  // loads a profile nor reads or saves any learner data.
  group('signed out, no guest mode', () {
    final gateway = FirebaseAuthGateway();

    test('no learner profile is loaded', () {
      expect(
        gateway.fetchProfile(),
        throwsA(
          isA<AuthFailure>().having(
            (failure) => failure.message,
            'message',
            'Sign in to continue.',
          ),
        ),
      );
    });

    test('no learner activity is read', () {
      expect(gateway.fetchLearnerActivity(), throwsA(isA<AuthFailure>()));
    });

    test('no vocabulary quiz is saved', () {
      expect(
        gateway.fetchVocabularyQuizAttempts(),
        throwsA(isA<AuthFailure>()),
      );
    });
  });
}
