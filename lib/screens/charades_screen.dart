import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/oda_backend.dart';
import '../services/room_presence.dart';
import '../services/room_session_store.dart';

class CharadesScreen extends StatefulWidget {
  const CharadesScreen({super.key, required this.roomId, required this.isHost});
  final String roomId;
  final bool isHost;

  @override
  State<CharadesScreen> createState() => _CharadesScreenState();
}

class _CharadesScreenState extends State<CharadesScreen> {
  Map<String, dynamic>? _state;
  RealtimeChannel? _channel;
  Timer? _ticker;
  Timer? _syncTimer;
  bool _fetchingState = false;
  int _remaining = 60;
  bool _loading = true;
  bool _busy = false;
  bool _isHost = false;
  late final RoomPresenceService _presence;
  bool _autoFinishTriggered = false;
  String? _lastTurnEnd;
  String? _error;

  @override
  void initState() {
    super.initState();
    _isHost = widget.isHost;
    _presence = RoomPresenceService(
      roomId: widget.roomId,
      initialIsHost: widget.isHost,
      onHostChanged: (value) {
        if (mounted) setState(() => _isHost = value);
      },
      onResumed: _load,
    );
    _load();
    _channel = OdaBackend.watchCharades(widget.roomId, _load);
    // Realtime is the fast path; polling is a fallback for missed mobile/web events.
    _syncTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_busy) unawaited(_load());
    });
    _ticker = Timer.periodic(const Duration(milliseconds: 400), (_) => _tick());
  }

  @override
  void dispose() {
    _presence.dispose();
    _ticker?.cancel();
    _syncTimer?.cancel();
    if (_channel != null) OdaBackend.leaveChannel(_channel!);
    super.dispose();
  }

  Future<void> _load() async {
    if (_fetchingState) return;
    _fetchingState = true;
    try {
      final value = await OdaBackend.fetchCharadesState(widget.roomId);
      if (!mounted) return;

      // A completed match must never remain as the browser's resumable room.
      // Clear it as soon as any client observes the finished game phase.
      if (value['phase'] == 'finished') {
        await RoomSessionStore.clear();
      }

      final turnEnd = value['turn_ends_at'] as String?;
      if (turnEnd != _lastTurnEnd) {
        _lastTurnEnd = turnEnd;
        _autoFinishTriggered = false;
      }
      setState(() {
        _state = value;
        _loading = false;
        _error = null;
      });
      _tick();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Oyun bilgileri alınamadı. Bağlantıyı kontrol edip yeniden dene.';
      });
    } finally {
      _fetchingState = false;
    }
  }

  void _tick() {
    final raw = _state?['turn_ends_at'] as String?;
    final end = raw == null ? null : DateTime.tryParse(raw);
    if (end == null) return;
    final left = end.difference(DateTime.now().toUtc()).inSeconds.ceil().clamp(0, 60);
    if (mounted && left != _remaining) setState(() => _remaining = left);
    final players = List<Map<String, dynamic>>.from(_state?['players'] as List? ?? const []);
    final currentPlayerId = _state?['current_player_id'] as String?;
    final currentPlayerDisconnected = players.any((player) =>
        player['user_id'] == currentPlayerId && player['is_connected'] == false);
    if ((left == 0 || currentPlayerDisconnected) &&
        _state?['phase'] == 'playing' && !_autoFinishTriggered && !_busy) {
      _autoFinishTriggered = true;
      Future<void>.microtask(() => _run(
        () => OdaBackend.finishCharadesTurn(widget.roomId),
        'Süre doldu ancak sıra otomatik değiştirilemedi.',
      ));
    }
  }

  Future<void> _run(Future<void> Function() action, String errorText) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } catch (error) {
      if (!mounted) return;
      if (error.toString().contains('turn_not_advanceable')) {
        await _load();
        return;
      }
      final message = error.toString().contains('turn_expired')
          ? 'Süre doldu. Sıradaki oyuncunun turu bekleniyor.'
          : error.toString().contains('not_your_turn')
              ? 'Bu kart yalnızca sırası gelen oyuncuya ait.'
              : errorText;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_state == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('🎭 Anlat Bakalım')),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error ?? 'Oyun yüklenemedi.'),
          FilledButton(onPressed: _load, child: const Text('Yeniden dene')),
        ])),
      );
    }

    final data = _state!;
    final me = data['my_user_id'] as String? ?? '';
    final current = data['current_player_id'] as String? ?? '';
    final isMyTurn = me == current;
    final gameFinished = data['phase'] == 'finished';
    final team = data['current_team'] as int? ?? 1;
    final card = data['my_card'] is Map
        ? Map<String, dynamic>.from(data['my_card'] as Map)
        : null;
    final players = List<Map<String, dynamic>>.from(data['players'] as List? ?? const []);
    final scores = List<Map<String, dynamic>>.from(data['scores'] as List? ?? const []);
    final team1Scores = scores.where((item) => item['team'] == 1)
        .map((item) => item['score'] as int? ?? 0).toList();
    final team2Scores = scores.where((item) => item['team'] == 2)
        .map((item) => item['score'] as int? ?? 0).toList();
    final team1Score = team1Scores.isEmpty ? 0 : team1Scores.first;
    final team2Score = team2Scores.isEmpty ? 0 : team2Scores.first;
    final winnerText = team1Score == team2Score
        ? 'Berabere!'
        : team1Score > team2Score
            ? 'Mor Takım kazandı!'
            : 'Turkuaz Takım kazandı!';
    final currentNames = players
        .where((player) => player['user_id'] == current)
        .map((player) => player['display_name'] as String? ?? 'Oyuncu')
        .toList();
    final currentName = currentNames.isEmpty ? 'Oyuncu' : currentNames.first;
    final currentPlayerDisconnected = players.any((player) =>
        player['user_id'] == current && player['is_connected'] == false);
    final forbidden = List<String>.from(card?['forbidden_words'] as List? ?? const []);
    final target = card?['target_word'] as String? ?? '';
    final category = card?['category'] as String? ?? 'Genel';

    return Scaffold(
      appBar: AppBar(title: const Text('🎭 Anlat Bakalım')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_error != null) Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFF4A3425), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                const Expanded(child: Text('Bağlantı yenilenemedi. İnternet geldiğinde tekrar deneyebilirsin.', style: TextStyle(color: Colors.white70, fontSize: 12))),
                TextButton(onPressed: _load, child: const Text('Yenile')),
              ]),
            ),
            Row(
              children: [
                Expanded(child: _scoreCard('MOR TAKIM', scores, 1)),
                const SizedBox(width: 10),
                Expanded(child: _scoreCard('TURKUAZ TAKIM', scores, 2)),
              ],
            ),
            const SizedBox(height: 20),
            if (gameFinished) ...[
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF263D35),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF67D6A3)),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.emoji_events, color: Color(0xFFFFD166), size: 42),
                    const SizedBox(height: 8),
                    const Text('OYUN TAMAMLANDI', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)), 
                    const SizedBox(height: 4),
                    const Text('Her oyuncu iki kez anlattı. Oyun tamamlandı.', style: TextStyle(color: Colors.white70)), 
                    const SizedBox(height: 8),
                    Text(winnerText, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFFFFD166))),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _returnHome,
                  icon: const Icon(Icons.home_rounded),
                  label: const Text('Ana sayfaya dön'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                ),
              ),
            ],
            if (!gameFinished) Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: team == 1
                      ? const [Color(0xFF513B9A), Color(0xFF29213F)]
                      : const [Color(0xFF245C68), Color(0xFF202D3B)],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                children: [
                  Text('TAKIM $team SIRASI', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
                  const SizedBox(height: 8),
                  Text(currentName, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
                  if (currentPlayerDisconnected) ...[
                    const SizedBox(height: 4),
                    const Text('Oyuncunun bağlantısı kesildi, tur atlanıyor...', style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                  ],
                  const SizedBox(height: 14),
                  Text('00:${_remaining.toString().padLeft(2, '0')}', style: TextStyle(fontSize: 42, fontWeight: FontWeight.w900, color: _remaining <= 10 ? Colors.orangeAccent : Colors.white)),
                  const SizedBox(height: 6),
                  Text('Bu turun doğru tahminleri: ${data['correct_count'] ?? 0}', style: const TextStyle(color: Colors.white70)),
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (!gameFinished && isMyTurn && card != null) ...[
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0xFF9B7BFF))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(category.toUpperCase(), style: const TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold, fontSize: 11)),
                    const SizedBox(height: 10),
                    const Text('ANLATILACAK KELİME', style: TextStyle(color: Colors.white60, fontSize: 11)),
                    const SizedBox(height: 4),
                    Text(target, style: const TextStyle(fontSize: 31, fontWeight: FontWeight.w900)),
                    const Divider(height: 28),
                    const Text('YASAKLI KELİMELER', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 11)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: forbidden.map((word) => Chip(
                        label: Text(word),
                        backgroundColor: const Color(0xFF512C3B),
                        side: BorderSide.none,
                      )).toList(),
                    ),
                    const SizedBox(height: 8),
                    const Text('Kelimeyi ve yasaklı kelimeleri söylemeden takımına anlat.', style: TextStyle(color: Colors.white60, height: 1.4)),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || _remaining == 0 ? null : () => _run(
                        () => OdaBackend.charadesCardAction(roomId: widget.roomId, action: 'skip'),
                        'Kart geçilemedi.',
                      ),
                      icon: const Icon(Icons.skip_next),
                      label: const Text('Pas geç'),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy || _remaining == 0 ? null : () => _run(
                        () => OdaBackend.charadesCardAction(roomId: widget.roomId, action: 'correct'),
                        'Puan eklenemedi.',
                      ),
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Doğru bildi'),
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy || _remaining == 0 ? null : () => _run(
                    () => OdaBackend.charadesCardAction(roomId: widget.roomId, action: 'wrong'),
                    'Ceza puanı uygulanamadı.',
                  ),
                  icon: const Icon(Icons.remove_circle_outline),
                  label: const Text('Yanlış kelime  -1 puan'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: const BorderSide(color: Colors.redAccent),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ] else
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(18)),
                child: Text(
                  gameFinished
                      ? 'Oyun tamamlandı. Son skorlar yukarıda.'
                      : '$currentName kelimeyi anlatıyor. Kart yalnızca sırası gelen oyuncuda görünür.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.5),
                ),
              ),
            if (_isHost && !gameFinished) ...[
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: _busy ? null : () => _run(
                  () => OdaBackend.finishCharadesTurn(widget.roomId),
                  'Sıra değiştirilemedi.',
                ),
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: Text(_remaining == 0 ? 'Süre bitti, sırayı değiştir' : 'Turu bitir ve sırayı değiştir'),
                ),
              ),
            ],
            const SizedBox(height: 22),
            const Text('OYUNCULAR', style: TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...players.map((player) {
              final playerId = player['user_id'] as String? ?? '';
              final playerTeam = player['team'] as int? ?? 1;
              final active = playerId == current;
              return ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                tileColor: active ? const Color(0xFF3A3158) : const Color(0xFF211D38),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: CircleAvatar(
                  radius: 15,
                  backgroundColor: playerTeam == 1 ? const Color(0xFF8061F0) : const Color(0xFF278A9B),
                  child: Text(playerTeam.toString()),
                ),
                title: Text(player['display_name'] as String? ?? 'Oyuncu'),
                trailing: active ? const Icon(Icons.record_voice_over, color: Color(0xFFB7A5FF)) : null,
              );
            }),
            const SizedBox(height: 10),
            const Text('Kurallar: Her oyuncu 2 kez, 60 saniye anlatır. Doğru cevap +1, yanlış kelime -1 puan (takım puanı 0\'ın altına düşmez); pas puanı değiştirmez.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.5)),
          ],
        ),
      ),
    );
  }

  Future<void> _returnHome() async {
    await RoomSessionStore.clear();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _scoreCard(String title, List<Map<String, dynamic>> scores, int team) {
    final teamScores = scores.where((item) => item['team'] == team)
        .map((item) => item['score'] as int? ?? 0).toList();
    final score = teamScores.isEmpty ? 0 : teamScores.first;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(15)),
      child: Column(children: [
        Text(title, style: const TextStyle(fontSize: 10, color: Colors.white60, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(score.toString(), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
      ]),
    );
  }
}
