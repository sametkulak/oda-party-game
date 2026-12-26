import 'package:shared_preferences/shared_preferences.dart';

/// Stores only the current room pointer and display name, never credentials.
class RoomSessionStore {
  RoomSessionStore._();

  static const _roomIdKey = 'oda_last_room_id';
  static const _playerNameKey = 'oda_last_player_name';

  static Future<void> save({
    required String roomId,
    required String playerName,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_roomIdKey, roomId);
    await preferences.setString(_playerNameKey, playerName);
  }

  static Future<({String roomId, String playerName})?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final roomId = preferences.getString(_roomIdKey);
    if (roomId == null || roomId.isEmpty) return null;
    return (
      roomId: roomId,
      playerName: preferences.getString(_playerNameKey) ?? 'Oyuncu',
    );
  }

  static Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_roomIdKey);
    await preferences.remove(_playerNameKey);
  }
}
