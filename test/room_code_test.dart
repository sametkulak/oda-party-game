import 'package:flutter_test/flutter_test.dart';
import 'package:oda_party_game/utils/room_code.dart';

void main() {
  group('extractOdaRoomCode', () {
    test('accepts a plain six-character room code', () {
      expect(extractOdaRoomCode('ABCD23'), 'ABCD23');
    });

    test('extracts a room code from an ODA invite QR payload', () {
      expect(
        extractOdaRoomCode('oda://join?code=KLMN45'),
        'KLMN45',
      );
    });

    test('normalizes lowercase codes', () {
      expect(extractOdaRoomCode('abcd23'), 'ABCD23');
    });

    test('rejects invalid characters and extra text', () {
      expect(extractOdaRoomCode('ABC012'), isNull);
      expect(extractOdaRoomCode('Oda room ABCD23'), isNull);
      expect(extractOdaRoomCode(null), isNull);
    });
  });
}
