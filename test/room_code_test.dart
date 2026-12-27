import 'package:flutter_test/flutter_test.dart';
import 'package:oda_party_game/utils/room_code.dart';

void main() {
  group('extractRoomCode', () {
    test('accepts a plain six-character room code', () {
      expect(extractRoomCode('ABCD23'), 'ABCD23');
    });

    test('extracts a room code from a SAKU invite QR payload', () {
      expect(
        extractRoomCode('saku://join?code=KLMN45'),
        'KLMN45',
      );
    });

    test('still accepts older ODA invite QR payloads', () {
      expect(extractRoomCode('oda://join?code=KLMN45'), 'KLMN45');
    });

    test('normalizes lowercase codes', () {
      expect(extractRoomCode('abcd23'), 'ABCD23');
    });

    test('rejects invalid characters and extra text', () {
      expect(extractRoomCode('ABC012'), isNull);
      expect(extractRoomCode('Oda room ABCD23'), isNull);
      expect(extractRoomCode(null), isNull);
    });
  });
}
