import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:oda_party_game/services/room_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('saves and restores the last room session', () async {
    await RoomSessionStore.save(roomId: 'room-123', playerName: 'Samet');

    final session = await RoomSessionStore.load();

    expect(session?.roomId, 'room-123');
    expect(session?.playerName, 'Samet');
  });

  test('returns null when no room is saved', () async {
    expect(await RoomSessionStore.load(), isNull);
  });

  test('clears the saved room session', () async {
    await RoomSessionStore.save(roomId: 'room-123', playerName: 'Samet');

    await RoomSessionStore.clear();

    expect(await RoomSessionStore.load(), isNull);
  });
}
