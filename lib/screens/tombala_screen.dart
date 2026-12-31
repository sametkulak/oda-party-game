import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/oda_backend.dart';
import '../services/room_presence.dart';
import '../services/room_session_store.dart';

class TombalaScreen extends StatefulWidget {
  const TombalaScreen({super.key, required this.roomId, required this.isHost});
  final String roomId;
  final bool isHost;

  @override
  State<TombalaScreen> createState() => _TombalaScreenState();
}

class _TombalaScreenState extends State<TombalaScreen> {
  Map<String, dynamic>? _state;
  RealtimeChannel? _channel;
  Timer? _syncTimer;
  bool _fetching = false;
  bool _busy = false;
  bool _loading = true;
  bool _isHost = false;
  late final RoomPresenceService _presence;
  String? _error;

  static const _panel = Color(0xFF211D38);
  static const _mutedPanel = Color(0xFF2B2645);
  static const _mint = Color(0xFF67D6A3);
  static const _gold = Color(0xFFFFC857);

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
    _channel = OdaBackend.watchTombala(widget.roomId, _load);
    _syncTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_busy) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _presence.dispose();
    _syncTimer?.cancel();
    final channel = _channel;
    if (channel != null) OdaBackend.leaveChannel(channel);
    super.dispose();
  }

  Future<void> _load() async {
    if (_fetching) return;
    _fetching = true;
    try {
      final value = await OdaBackend.fetchTombalaState(widget.roomId);
      if (!mounted) return;
      if (value['phase'] == 'finished') await RoomSessionStore.clear();
      setState(() {
        _state = value;
        _isHost = value['is_host'] == true;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Tombala bilgileri alınamadı. Bağlantıyı kontrol edip yenile.';
      });
    } finally {
      _fetching = false;
    }
  }

  Future<void> _returnHome() async {
    await RoomSessionStore.clear();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _drawNumber() async {
    final current = _state;
    if (_busy || !_isHost || current == null || current['phase'] != 'playing') return;
    setState(() => _busy = true);
    try {
      await OdaBackend.drawTombalaNumber(widget.roomId);
      await _load();
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().contains('host_only')
          ? 'Numarayı yalnızca oda sahibi çekebilir.'
          : error.toString().contains('tombala_not_playing')
              ? 'Tombala oyunu tamamlandı.'
              : 'Numara çekilemedi. Tekrar dene.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<int> _drawnNumbers() {
    final values = _state?['drawn_numbers'] as List? ?? const [];
    return values.map((value) => (value as num).toInt()).toList();
  }

  List<Map<String, dynamic>> _winners(String key) {
    final values = _state?[key] as List? ?? const [];
    return values.map((value) => Map<String, dynamic>.from(value as Map)).toList();
  }

  List<Map<String, dynamic>> _players() {
    final values = _state?['players'] as List? ?? const [];
    return values.map((value) => Map<String, dynamic>.from(value as Map)).toList();
  }

  List<List<int?>> _myCard() {
    final values = _state?['my_card'] as List? ?? const [];
    return values.map((row) => (row as List).map<int?>(
      (cell) => cell is num ? cell.toInt() : null,
    ).toList()).toList();
  }

  Set<String> _winnerIds() {
    final ids = <String>{};
    for (final key in ['first_chinko_winners', 'second_chinko_winners', 'tombala_winners']) {
      for (final winner in _winners(key)) {
        ids.add(winner['user_id']?.toString() ?? '');
      }
    }
    return ids;
  }

  String _winnerNames(String key) {
    final names = _winners(key)
        .map((winner) => winner['display_name']?.toString() ?? 'Oyuncu')
        .toSet()
        .toList();
    return names.isEmpty ? 'Henüz kazanan yok' : names.join(', ');
  }

  Widget _sectionTitle(String title, {String? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: .7))),
        if (trailing != null) Text(trailing, style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ]),
    );
  }

  Widget _stageCard(String title, String subtitle, bool complete, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: complete ? const Color(0xFF174B3A) : _mutedPanel,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: complete ? _mint.withValues(alpha: .7) : Colors.white10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 19, color: complete ? _mint : Colors.white54),
          const SizedBox(height: 7),
          Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
          const SizedBox(height: 3),
          Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, height: 1.25, color: complete ? Colors.white : Colors.white54)),
        ]),
      ),
    );
  }

  Widget _myCardBoard(Set<int> drawn) {
    final card = _myCard();
    if (card.length != 3 || card.any((row) => row.length != 9)) {
      return const Text('Kart yüklenemedi. Ekranı yenile.', style: TextStyle(color: Colors.orangeAccent));
    }
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF343056), Color(0xFF211D38)]),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF8F7AE8).withValues(alpha: .45)),
      ),
      child: Column(children: List.generate(3, (rowIndex) {
        return Row(children: List.generate(9, (columnIndex) {
          final number = card[rowIndex][columnIndex];
          final marked = number != null && drawn.contains(number);
          return Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              height: 43,
              margin: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: number == null ? const Color(0xFF171329).withValues(alpha: .55)
                    : marked ? const Color(0xFF17634C) : const Color(0xFF494266),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: marked ? _mint : Colors.white.withValues(alpha: .07), width: marked ? 1.5 : 1),
                boxShadow: marked ? [BoxShadow(color: _mint.withValues(alpha: .16), blurRadius: 8)] : const [],
              ),
              alignment: Alignment.center,
              child: number == null ? const SizedBox.shrink() : Text(
                '$number',
                style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900,
                    decoration: marked ? TextDecoration.lineThrough : null),
              ),
            ),
          );
        }));
      })),
    );
  }

  Widget _numberBoard(Set<int> drawn, int? current) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 90,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 10, crossAxisSpacing: 5, mainAxisSpacing: 5, childAspectRatio: 1.18,
      ),
      itemBuilder: (context, index) {
        final number = index + 1;
        final called = drawn.contains(number);
        final isCurrent = current == number;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isCurrent ? _gold : called ? const Color(0xFF17634C) : _mutedPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isCurrent ? Colors.white : called ? _mint.withValues(alpha: .7) : Colors.white.withValues(alpha: .05),
              width: isCurrent ? 1.8 : 1,
            ),
          ),
          child: Text('$number', style: TextStyle(
            color: isCurrent ? const Color(0xFF211D38) : Colors.white,
            fontSize: 12, fontWeight: called ? FontWeight.w900 : FontWeight.w600,
          )),
        );
      },
    );
  }

  Widget _playersPanel() {
    final winners = _winnerIds();
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(16)),
      child: Column(children: _players().map((player) {
        final id = player['user_id']?.toString() ?? '';
        final isWinner = winners.contains(id);
        final isMe = id == _state?['my_user_id']?.toString();
        final connected = player['is_connected'] != false;
        final playerName = player['display_name'] ?? 'Oyuncu';
        final suffix = isMe ? ' (Sen)' : '';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: isWinner ? const Color(0xFF17634C) : const Color(0xFF51458A),
              child: Icon(isWinner ? Icons.emoji_events_rounded : Icons.person_rounded,
                  size: 17, color: isWinner ? _gold : Colors.white),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(
              '$playerName$suffix',
              style: TextStyle(fontWeight: isMe || isWinner ? FontWeight.w900 : FontWeight.w600,
                  color: connected ? Colors.white : Colors.white54),
            )),
            if (player['is_host'] == true)
              const Padding(padding: EdgeInsets.only(right: 8),
                child: Text('ÇEKİLİŞÇİ', style: TextStyle(color: _gold, fontSize: 9, fontWeight: FontWeight.w900))),
            Icon(Icons.circle, size: 8, color: connected ? _mint : Colors.orangeAccent),
            const SizedBox(width: 5),
            if (isWinner) const Text('Çinko!', style: TextStyle(color: _mint, fontSize: 11, fontWeight: FontWeight.w900)),
          ]),
        );
      }).toList()),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final state = _state;
    if (state == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('🎱 Tombala')),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error ?? 'Oyun bilgileri alınamadı.'),
          const SizedBox(height: 12),
          FilledButton(onPressed: _load, child: const Text('Yeniden dene')),
        ])),
      );
    }

    final drawnList = _drawnNumbers();
    final drawn = drawnList.toSet();
    final count = (state['draw_count'] as num?)?.toInt() ?? drawn.length;
    final current = (state['current_number'] as num?)?.toInt();
    final finished = state['phase'] == 'finished';
    final first = _winners('first_chinko_winners');
    final second = _winners('second_chinko_winners');
    final tombala = _winners('tombala_winners');

    return Scaffold(
      appBar: AppBar(
        title: const Text('🎱 Tombala'),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Yenile')],
      ),
      body: SafeArea(child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(17),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                  colors: [Color(0xFF49347E), Color(0xFF211D38)]),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF9B7BFF).withValues(alpha: .45)),
            ),
            child: Row(children: [
              Container(
                width: 54, height: 54,
                decoration: BoxDecoration(
                  color: const Color(0xFF171329), shape: BoxShape.circle,
                  border: Border.all(color: _gold, width: 2),
                  boxShadow: [BoxShadow(color: _gold.withValues(alpha: .18), blurRadius: 15)],
                ),
                alignment: Alignment.center,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                  child: Text(current?.toString() ?? '—', key: ValueKey(current),
                      style: const TextStyle(color: _gold, fontSize: 23, fontWeight: FontWeight.w900)),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(finished ? (tombala.isNotEmpty ? 'TOMBALA!' : 'OYUN TAMAMLANDI') : 'SON ÇEKİLEN NUMARA',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFD9CBFF), fontWeight: FontWeight.w900, letterSpacing: .8)),
                const SizedBox(height: 4),
                Text(current == null ? 'İlk numara bekleniyor' : '$current numarası çekildi',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                const SizedBox(height: 2),
                Text('$count / 90 numara çekildi', style: const TextStyle(color: Colors.white60, fontSize: 11)),
              ])),
            ]),
          ),
          if (tombala.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF725015), Color(0xFF3C2D22)]),
                borderRadius: BorderRadius.circular(17), border: Border.all(color: _gold.withValues(alpha: .7)),
              ),
              child: Column(children: [
                const Icon(Icons.emoji_events_rounded, color: _gold, size: 38),
                const SizedBox(height: 5),
                const Text('TOMBALA!', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 24, color: _gold)),
                const SizedBox(height: 5),
                Text(tombala.map((winner) => winner['display_name'] ?? 'Oyuncu').join(', '),
                    textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
              ]),
            ),
          ],
          const SizedBox(height: 16),
          Row(children: [
            _stageCard('1. ÇİNKO', first.isEmpty ? 'Bir sıra tamamlanmalı' : _winnerNames('first_chinko_winners'), first.isNotEmpty, Icons.looks_one_rounded),
            _stageCard('2. ÇİNKO', second.isEmpty ? 'İki sıra tamamlanmalı' : _winnerNames('second_chinko_winners'), second.isNotEmpty, Icons.looks_two_rounded),
            _stageCard('TOMBALA', tombala.isEmpty ? 'Kartın tamamı' : _winnerNames('tombala_winners'), tombala.isNotEmpty, Icons.emoji_events_rounded),
          ]),
          const SizedBox(height: 18),
          if (_isHost && !finished)
            SizedBox(
              height: 54,
              child: FilledButton.icon(
                onPressed: _busy ? null : _drawNumber,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.casino_rounded),
                label: Text(_busy ? 'NUMARA ÇEKİLİYOR...' : 'NUMARA ÇEK'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF7657E8), foregroundColor: Colors.white,
                  textStyle: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: .8),
                ),
              ),
            )
          else if (!finished)
            const Text('Numaraları oda sahibi çekiyor. Kartındaki sayılar otomatik işaretlenir.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white60, fontSize: 12)),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.orangeAccent), textAlign: TextAlign.center),
          ],
          const SizedBox(height: 19),
          _sectionTitle('TOMBALA KARTIN', trailing: '3 sıra • 15 sayı'),
          _myCardBoard(drawn),
          const SizedBox(height: 19),
          _sectionTitle('ÇEKİLEN NUMARALAR', trailing: '$count / 90'),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(16)),
            child: _numberBoard(drawn, current),
          ),
          const SizedBox(height: 19),
          _sectionTitle('OYUNCULAR', trailing: '${_players().length} kişi'),
          _playersPanel(),
          const SizedBox(height: 16),
          if (finished)
            FilledButton.icon(
              onPressed: _returnHome,
              icon: const Icon(Icons.home_rounded),
              label: const Text('ANA EKRANA DÖN'),
            ),
        ],
      )),
    );
  }
}
