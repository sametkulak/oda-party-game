import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

class OdaRoom {
  const OdaRoom({
    required this.id,
    required this.code,
    required this.gameKey,
    required this.maxPlayers,
    required this.status,
    required this.hostId,
    required this.players,
    required this.pictionaryRounds,
  });

  final String id;
  final String code;
  final String gameKey;
  final int maxPlayers;
  final String status;
  final String hostId;
  final List<Map<String, dynamic>> players;
  final int pictionaryRounds;

  bool get isHost => Supabase.instance.client.auth.currentUser?.id == hostId;
}

class OdaBackend {
  OdaBackend._();

  static bool initialized = false;

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  static Future<void> initialize() async {
    if (!isConfigured) return;
    await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
    initialized = true;
  }

  static SupabaseClient get client => Supabase.instance.client;

  static Future<void> ensureSignedIn() async {
    if (client.auth.currentSession == null) {
      await client.auth.signInAnonymously();
    }
  }

  static String _newCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    return List.generate(6, (_) => chars[random.nextInt(chars.length)]).join();
  }

  static Future<String> createRoom({
    required String playerName,
    required String gameKey,
    required int maxPlayers,
    int pictionaryRounds = 1,
  }) async {
    await ensureSignedIn().timeout(const Duration(seconds: 15));
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final id = await client.rpc('create_room_with_options', params: {
          'p_code': _newCode(),
          'p_game_key': gameKey,
          'p_max_players': maxPlayers,
          'p_display_name': playerName.trim(),
          'p_pictionary_rounds': gameKey == 'pictionary' ? pictionaryRounds : 1,
        }).timeout(const Duration(seconds: 15));
        return id as String;
      } on PostgrestException catch (error) {
        if (error.code != '23505' || attempt == 3) rethrow;
      }
    }
    throw Exception('Oda oluşturulamadı. Tekrar dene.');
  }

  static Future<String> joinRoom({
    required String playerName,
    required String code,
  }) async {
    await ensureSignedIn();
    final id = await client.rpc('join_room', params: {
      'p_code': code.trim().toUpperCase(),
      'p_display_name': playerName.trim(),
    });
    return id as String;
  }

  static Future<OdaRoom> fetchRoom(String roomId) async {
    final room = await client
        .from('rooms')
        .select('id, code, game_key, max_players, status, host_id, pictionary_rounds')
        .eq('id', roomId)
        .single();
    final players = await client
        .from('room_players')
        .select('id, user_id, display_name, is_host, is_ready, is_connected, last_seen_at, joined_at')
        .eq('room_id', roomId)
        .order('joined_at');
    return OdaRoom(
      id: room['id'] as String,
      code: room['code'] as String,
      gameKey: room['game_key'] as String,
      maxPlayers: room['max_players'] as int,
      status: room['status'] as String,
      hostId: room['host_id'] as String,
      players: List<Map<String, dynamic>>.from(players),
      pictionaryRounds: (room['pictionary_rounds'] as num?)?.toInt() ?? 1,
    );
  }

  static RealtimeChannel watchRoom(
    String roomId,
    void Function() onChanged,
  ) {
    return client
        .channel('oda-room-$roomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rooms',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'room_players',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  static Future<Map<String, dynamic>> heartbeatRoom(String roomId) async {
    final result = await client.rpc('heartbeat_room', params: {'p_room_id': roomId});
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> leaveRoom(String roomId) async {
    await client.rpc('leave_room', params: {'p_room_id': roomId});
  }

  static Future<Map<String, dynamic>> fetchCurrentQuizQuestion(String roomId) async {
    final result = await client.rpc(
      'get_current_quiz_question',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> submitQuizAnswer({
    required String roomId,
    required int selectedIndex,
  }) async {
    final result = await client.rpc(
      'submit_quiz_answer',
      params: {
        'p_room_id': roomId,
        'p_selected_index': selectedIndex,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> advanceQuizQuestion(String roomId) async {
    final result = await client.rpc(
      'advance_quiz_question',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>> fetchQuizScores(String roomId) async {
    final scores = await client
        .from('quiz_scores')
        .select('user_id, score')
        .eq('room_id', roomId)
        .order('score', ascending: false);
    final players = await client
        .from('room_players')
        .select('user_id, display_name, is_host')
        .eq('room_id', roomId);
    final names = <String, Map<String, dynamic>>{
      for (final player in players)
        player['user_id'] as String: Map<String, dynamic>.from(player),
    };
    return scores.map((score) {
      final player = names[score['user_id'] as String] ?? const <String, dynamic>{};
      return {
        ...Map<String, dynamic>.from(score),
        'display_name': player['display_name'] ?? 'Oyuncu',
        'is_host': player['is_host'] ?? false,
      };
    }).toList();
  }

  static Future<String> fetchRoomStatus(String roomId) async {
    final result = await client
        .from('rooms')
        .select('status')
        .eq('id', roomId)
        .single();
    return result['status'] as String;
  }

  static RealtimeChannel watchQuiz(
    String roomId,
    void Function() onChanged,
  ) {
    return client
        .channel('oda-quiz-$roomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'quiz_scores',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rooms',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  static Future<Map<String, dynamic>> fetchUndercoverCard(String roomId) async {
    final result = await client.rpc(
      'get_my_undercover_card',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> startUndercoverVoting(String roomId) async {
    await client.rpc(
      'start_undercover_voting',
      params: {'p_room_id': roomId},
    );
  }

  static Future<Map<String, dynamic>> submitUndercoverVote({
    required String roomId,
    required String targetId,
  }) async {
    final result = await client.rpc(
      'submit_undercover_vote',
      params: {
        'p_room_id': roomId,
        'p_target_id': targetId,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> resolveUndercoverVoting(String roomId) async {
    final result = await client.rpc(
      'resolve_undercover_voting',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static RealtimeChannel watchUndercover(
    String roomId,
    void Function() onChanged,
  ) {
    return client
        .channel('oda-undercover-$roomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'room_players',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rooms',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  static Future<void> startRoom(String roomId, {String? gameKey, String charadesDifficulty = 'mixed'}) async {
    if (gameKey == 'charades') {
      await client.rpc('start_charades_game', params: {'p_room_id': roomId, 'p_difficulty': charadesDifficulty});
    } else if (gameKey == 'pictionary') {
      await client.rpc('start_pictionary_game', params: {'p_room_id': roomId});
    } else if (gameKey == 'arena') {
      await client.rpc('start_arena_game', params: {'p_room_id': roomId});
    } else if (gameKey == 'tombala') {
      await client.rpc('start_tombala_game', params: {'p_room_id': roomId});
    } else {
      await client.rpc('start_room', params: {'p_room_id': roomId});
    }
  }

  static Future<Map<String, dynamic>> fetchTombalaState(String roomId) async {
    final result = await client.rpc(
      'get_tombala_state',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> drawTombalaNumber(String roomId) async {
    final result = await client.rpc(
      'draw_tombala_number',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static RealtimeChannel watchTombala(
    String roomId,
    void Function() onChanged,
  ) {
    return client
        .channel('oda-tombala-$roomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rooms',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  static Future<Map<String, dynamic>> fetchCharadesState(String roomId) async {
    final result = await client.rpc(
      'get_my_charades_state',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> charadesCardAction({
    required String roomId,
    required String action,
  }) async {
    await client.rpc('charades_card_action', params: {
      'p_room_id': roomId,
      'p_action': action,
    });
  }

  static Future<void> finishCharadesTurn(String roomId) async {
    await client.rpc('finish_charades_turn', params: {'p_room_id': roomId});
  }

  static RealtimeChannel watchCharades(
    String roomId,
    void Function() onChanged,
  ) {
    return client
        .channel('oda-charades-$roomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'room_players',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'charades_scores',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }


  static Future<Map<String, dynamic>> fetchPictionaryState(String roomId) async {
    final result = await client.rpc(
      'get_my_pictionary_state',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> savePictionaryStroke({
    required String roomId,
    required List<Map<String, double>> points,
    required String color,
    required double width,
    bool isEraser = false,
  }) async {
    await client.rpc('save_pictionary_stroke', params: {
      'p_room_id': roomId,
      'p_points': points,
      'p_color': color,
      'p_width': width,
      'p_is_eraser': isEraser,
    });
  }

  static Future<Map<String, dynamic>> submitPictionaryGuess({
    required String roomId,
    required String guess,
  }) async {
    final result = await client.rpc('submit_pictionary_guess', params: {
      'p_room_id': roomId,
      'p_guess': guess,
    });
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> finishPictionaryTurn(
    String roomId, {
    required int expectedTurnNumber,
  }) async {
    await client.rpc('finish_pictionary_turn', params: {
      'p_room_id': roomId,
      'p_expected_turn_number': expectedTurnNumber,
    });
  }

  static Future<void> clearPictionaryCanvas(String roomId) async {
    await client.rpc('clear_pictionary_canvas', params: {'p_room_id': roomId});
  }

  static Future<void> undoPictionaryStroke(String roomId) async {
    await client.rpc('undo_pictionary_stroke', params: {'p_room_id': roomId});
  }

  static Future<void> broadcastPictionaryPreview({
    required RealtimeChannel channel,
    required int turnNumber,
    required String userId,
    required List<Map<String, double>> points,
    required String color,
    required double width,
  }) async {
    try {
      await channel.sendBroadcastMessage(
        event: 'stroke_preview',
        payload: {
          'turn_number': turnNumber,
          'user_id': userId,
          'points': points,
          'color': color,
          'width': width,
        },
      );
    } catch (_) {
      // A dropped preview must never interrupt local drawing.
    }
  }

  static Future<void> broadcastPictionaryStrokeEnd(
    RealtimeChannel channel,
    String userId,
    int turnNumber,
  ) async {
    try {
      await channel.sendBroadcastMessage(
        event: 'stroke_end',
        payload: {'user_id': userId, 'turn_number': turnNumber},
      );
    } catch (_) {
      // The persisted stroke remains the source of truth.
    }
  }

  static RealtimeChannel watchPictionary(
    String roomId,
    void Function() onChanged, {
    required void Function(Map<String, dynamic>) onStrokePreview,
    required void Function(Map<String, dynamic>) onStrokeEnd,
  }) {
    return client
        .channel('oda-pictionary-$roomId')
        .onBroadcast(
          event: 'stroke_preview',
          callback: (payload) => onStrokePreview(
            Map<String, dynamic>.from(payload['payload'] is Map
                ? payload['payload'] as Map
                : payload),
          ),
        )
        .onBroadcast(
          event: 'stroke_end',
          callback: (payload) => onStrokeEnd(
            Map<String, dynamic>.from(payload['payload'] is Map
                ? payload['payload'] as Map
                : payload),
          ),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_sessions',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'room_id', value: roomId),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'drawing_strokes',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'room_id', value: roomId),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'drawing_scores',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'room_id', value: roomId),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'drawing_guesses',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'room_id', value: roomId),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  static Future<Map<String, dynamic>> fetchArenaState(String roomId) async {
    final result = await client.rpc(
      'get_arena_state',
      params: {'p_room_id': roomId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> eliminateArenaPlayer({
    required String roomId,
    required String targetId,
    required String reason,
  }) async {
    final result = await client.rpc('eliminate_arena_player', params: {
      'p_room_id': roomId,
      'p_target_id': targetId,
      'p_reason': reason,
    });
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> finishArenaGame(String roomId) async {
    await client.rpc('finish_arena_game', params: {'p_room_id': roomId});
  }

  static Future<void> broadcastArenaMove({
    required RealtimeChannel channel,
    required String userId,
    required double x,
    required double y,
    required bool jumping,
  }) async {
    try {
      await channel.sendBroadcastMessage(
        event: 'player_move',
        payload: {
          'user_id': userId,
          'x': x,
          'y': y,
          'jumping': jumping,
          'sent_at': DateTime.now().toUtc().toIso8601String(),
        },
      );
    } catch (_) {
      // A lost movement packet is corrected by the next position update.
    }
  }

  static Future<void> broadcastArenaPush({
    required RealtimeChannel channel,
    required List<Map<String, dynamic>> positions,
    required String sourceId,
  }) async {
    if (positions.isEmpty) return;
    try {
      await channel.sendBroadcastMessage(
        event: 'player_push',
        payload: {
          'source_id': sourceId,
          'positions': positions,
          'sent_at': DateTime.now().toUtc().toIso8601String(),
        },
      );
    } catch (_) {
      // The next movement packet will correct a missed push animation.
    }
  }

  static RealtimeChannel watchArena(
    String roomId,
    void Function() onChanged,
    void Function(Map<String, dynamic>) onPlayerMove, {
    void Function(Map<String, dynamic>)? onPlayerPush,
  }) {
    return client
        .channel('oda-arena-$roomId')
        .onBroadcast(
          event: 'player_move',
          callback: (payload) => onPlayerMove(
            Map<String, dynamic>.from(payload['payload'] is Map
                ? payload['payload'] as Map
                : payload),
          ),
        )
        .onBroadcast(
          event: 'player_push',
          callback: (payload) {
            final handler = onPlayerPush;
            if (handler == null) return;
            handler(Map<String, dynamic>.from(
              payload['payload'] is Map ? payload['payload'] as Map : payload,
            ));
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'arena_players',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'room_players',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_id',
            value: roomId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  static Future<void> leaveChannel(RealtimeChannel channel) async {
    await client.removeChannel(channel);
  }
}
