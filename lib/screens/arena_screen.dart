import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/oda_backend.dart';
import '../services/room_presence.dart';

const _practicePlayerId = 'oda-arena-practice-player';

const _arenaColors = <Color>[
  Color(0xFFFF6B6B), Color(0xFF50C8A8), Color(0xFFFFC857), Color(0xFF6CA6FF),
  Color(0xFFC18CFF), Color(0xFFFF8CC6), Color(0xFF8BD450), Color(0xFFFF995E),
];

class ArenaScreen extends StatefulWidget {
  const ArenaScreen({super.key, required this.roomId, required this.isHost})
      : practice = false,
        practiceName = 'Oyuncu';

  const ArenaScreen.practice({super.key, required this.practiceName})
      : roomId = null,
        isHost = true,
        practice = true;

  final String? roomId;
  final bool isHost;
  final bool practice;
  final String practiceName;

  @override
  State<ArenaScreen> createState() => _ArenaScreenState();
}

class _ArenaPlayer {
  _ArenaPlayer(this.id, this.name, this.x, this.y, this.colorIndex,
      {this.eliminated = false, this.reason, this.lives = 3})
      : targetX = x, targetY = y;
  final String id;
  final String name;
  final int colorIndex;
  double x, y, targetX, targetY;
  bool eliminated, jumping = false, connected = true, moving = false;
  int lives;
  double facingX = 1;
  String? reason;
  DateTime? damagedAt;
  DateTime jumpUntil = DateTime.fromMillisecondsSinceEpoch(0);
}

class _ArenaScreenState extends State<ArenaScreen> with TickerProviderStateMixin {
  static const int _columns = 8, _rows = 6;
  final Map<String, _ArenaPlayer> _players = {};
  final Set<String> _eliminating = {};
  final Set<LogicalKeyboardKey> _keys = {};
  final FocusNode _focusNode = FocusNode();
  final Map<String, DateTime> _nextDamageAt = {};
  late final AnimationController _ticker;
  RoomPresenceService? _presence;
  RealtimeChannel? _channel;
  Timer? _hudTimer, _refreshTimer;
  String _myId = '', _phase = 'loading';
  String? _winnerId, _error;
  DateTime? _startedAt;
  DateTime _now = DateTime.now(), _lastFrameAt = DateTime.now();
  DateTime _lastMoveSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastEliminationCheck = DateTime.fromMillisecondsSinceEpoch(0);
  Offset _joystick = Offset.zero;
  int _seed = 2317, _durationSeconds = 120;
  bool _isHost = false, _loading = true, _refreshBusy = false, _finishing = false;
  double _arenaAspectRatio = 1.38;

  @override
  void initState() {
    super.initState();
    _isHost = widget.practice ? true : widget.isHost;
    if (!widget.practice) {
      _presence = RoomPresenceService(
        roomId: widget.roomId!,
        initialIsHost: widget.isHost,
        onHostChanged: (v) { if (mounted) setState(() => _isHost = v); },
        onResumed: _load,
      );
    }
    _ticker = AnimationController(vsync: this, duration: const Duration(seconds: 1))
      ..addListener(_onFrame)
      ..repeat();
    _hudTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) setState(() => _now = DateTime.now());
      _checkTimeout();
    });
    if (widget.practice) {
      _resetPractice(notify: false);
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _presence?.dispose();
    _hudTimer?.cancel();
    _refreshTimer?.cancel();
    _ticker.removeListener(_onFrame);
    _ticker.dispose();
    _focusNode.dispose();
    final channel = _channel;
    if (channel != null) OdaBackend.leaveChannel(channel);
    super.dispose();
  }

  double get _elapsed => _startedAt == null ? 0 :
      math.max(0, _now.difference(_startedAt!).inMilliseconds / 1000).toDouble();
  int get _remaining => math.max(0, _durationSeconds - _elapsed.floor()).toInt();
  int get _alive => _players.values.where((p) => !p.eliminated).length;

  double _safeRadius(double seconds) =>
      0.48 - 0.455 * (seconds / 112).clamp(0.0, 1.0).toDouble();

  Future<void> _load() async {
    if (widget.practice) {
      _resetPractice();
      return;
    }
    if (_refreshBusy) return;
    _refreshBusy = true;
    try {
      final data = await OdaBackend.fetchArenaState(widget.roomId!);
      if (!mounted) return;
      final incoming = List<Map<String, dynamic>>.from(data['players'] as List? ?? const []);
      final ids = <String>{};
      for (final row in incoming) {
        final id = row['user_id']?.toString() ?? '';
        if (id.isEmpty) continue;
        ids.add(id);
        final existing = _players[id];
        if (existing == null) {
          _players[id] = _ArenaPlayer(
            id, row['display_name']?.toString() ?? 'Oyuncu',
            (row['spawn_x'] as num?)?.toDouble() ?? .5,
            (row['spawn_y'] as num?)?.toDouble() ?? .5,
            (row['color_index'] as num?)?.toInt() ?? 0,
            eliminated: row['is_eliminated'] == true,
            lives: (row['lives'] as num?)?.toInt() ?? 3,
            reason: row['elimination_reason']?.toString(),
          );
          _players[id]!.connected = row['is_connected'] != false;
        } else {
          existing.eliminated = row['is_eliminated'] == true;
          existing.connected = row['is_connected'] != false;
          final nextLives = (row['lives'] as num?)?.toInt() ?? existing.lives;
          if (nextLives < existing.lives) existing.damagedAt = DateTime.now();
          existing.lives = nextLives;
          existing.reason = row['elimination_reason']?.toString();
        }
      }
      _players.removeWhere((id, _) => !ids.contains(id));
      _myId = data['my_user_id']?.toString() ?? '';
      _phase = data['phase']?.toString() ?? 'playing';
      _winnerId = data['winner_user_id']?.toString();
      _startedAt = DateTime.tryParse(data['started_at']?.toString() ?? '');
      _durationSeconds = (data['duration_seconds'] as num?)?.toInt() ?? 120;
      _seed = (data['seed'] as num?)?.toInt() ?? (widget.roomId!.hashCode & 0x7fffffff);
      _loading = false;
      _error = null;
      _channel ??= OdaBackend.watchArena(widget.roomId!, _scheduleRefresh, _onPlayerMove);
      if (mounted) setState(() => _now = DateTime.now());
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Arena bilgileri alınamadı. Bağlantıyı yenile.'; });
    } finally {
      _refreshBusy = false;
    }
  }

  void _resetPractice({bool notify = true}) {
    void reset() {
      final now = DateTime.now();
      _players
        ..clear()
        ..[_practicePlayerId] = _ArenaPlayer(
          _practicePlayerId,
          widget.practiceName,
          .5,
          .76,
          0,
          lives: 3,
        );
      _eliminating.clear();
      _nextDamageAt.clear();
      _keys.clear();
      _myId = _practicePlayerId;
      _isHost = true;
      _phase = 'playing';
      _winnerId = null;
      _startedAt = now;
      _durationSeconds = 86400;
      _seed = now.microsecondsSinceEpoch & 0x7fffffff;
      _loading = false;
      _refreshBusy = false;
      _finishing = false;
      _error = null;
      _joystick = Offset.zero;
      _now = now;
      _lastFrameAt = now;
      _lastMoveSentAt = DateTime.fromMillisecondsSinceEpoch(0);
      _lastEliminationCheck = DateTime.fromMillisecondsSinceEpoch(0);
    }

    if (notify && mounted) {
      setState(reset);
    } else {
      reset();
    }
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 160), _load);
  }

  void _onPlayerMove(Map<String, dynamic> data) {
    final id = data['user_id']?.toString() ?? '';
    final p = _players[id];
    if (p == null || id == _myId || p.eliminated) return;
    final x = (data['x'] as num?)?.toDouble();
    final y = (data['y'] as num?)?.toDouble();
    if (x == null || y == null) return;
    p.targetX = x.clamp(0.0, 1.0).toDouble();
    p.targetY = y.clamp(0.0, 1.0).toDouble();
    p.moving = (p.targetX - p.x).abs() + (p.targetY - p.y).abs() > .003;
    if ((p.targetX - p.x).abs() > .002) p.facingX = (p.targetX - p.x).sign;
    p.jumping = data['jumping'] == true;
  }

  void _onFrame() {
    final now = DateTime.now();
    final dt = (now.difference(_lastFrameAt).inMicroseconds / 1000000).clamp(0.0, .05).toDouble();
    _lastFrameAt = now;
    _now = now;
    final own = _players[_myId];
    if (own != null && !own.eliminated && _phase == 'playing') {
      var move = _joystick;
      if (_keys.contains(LogicalKeyboardKey.keyA) || _keys.contains(LogicalKeyboardKey.arrowLeft)) move = Offset(move.dx - 1, move.dy);
      if (_keys.contains(LogicalKeyboardKey.keyD) || _keys.contains(LogicalKeyboardKey.arrowRight)) move = Offset(move.dx + 1, move.dy);
      if (_keys.contains(LogicalKeyboardKey.keyW) || _keys.contains(LogicalKeyboardKey.arrowUp)) move = Offset(move.dx, move.dy - 1);
      if (_keys.contains(LogicalKeyboardKey.keyS) || _keys.contains(LogicalKeyboardKey.arrowDown)) move = Offset(move.dx, move.dy + 1);
      if (move.distance > 1) move = move / move.distance;
      final jumping = now.isBefore(own.jumpUntil);
      own.moving = move.distance > .04;
      if (move.dx.abs() > .02) own.facingX = move.dx.sign;
      final speed = .34 * (jumping ? 1.28 : 1);
      own.x = (own.x + move.dx * speed * dt).clamp(.025, .975).toDouble();
      own.y = (own.y + move.dy * speed * dt).clamp(.035, .965).toDouble();
      own.jumping = jumping;
      _sendMove(own, now);
    }
    for (final p in _players.values) {
      if (p.id == _myId || p.eliminated) continue;
      final dx = p.targetX - p.x;
      final dy = p.targetY - p.y;
      p.moving = dx.abs() + dy.abs() > .002;
      if (dx.abs() > .001) p.facingX = dx.sign;
      p.x += dx * math.min(1.0, dt * 13).toDouble();
      p.y += dy * math.min(1.0, dt * 13).toDouble();
    }
    if (_isHost && _phase == 'playing' && now.difference(_lastEliminationCheck).inMilliseconds >= 180) {
      _lastEliminationCheck = now;
      _checkEliminations();
    }
  }

  void _sendMove(_ArenaPlayer p, DateTime now) {
    if (_channel == null || now.difference(_lastMoveSentAt).inMilliseconds < 110) return;
    _lastMoveSentAt = now;
    unawaited(OdaBackend.broadcastArenaMove(
      channel: _channel!, userId: p.id, x: p.x, y: p.y, jumping: p.jumping,
    ));
  }

  List<int> _dangerCells(int stage) {
    final random = math.Random(_seed + stage * 7919);
    final cells = <int>{};
    while (cells.length < 4) { cells.add(random.nextInt(_columns * _rows)); }
    return cells.toList();
  }

  bool _onDangerTile(_ArenaPlayer p, double seconds) {
    if (seconds % 12 < 9 || p.jumping) return false;
    final col = (p.x * _columns).floor().clamp(0, _columns - 1).toInt();
    final row = (p.y * _rows).floor().clamp(0, _rows - 1).toInt();
    return _dangerCells((seconds ~/ 12).toInt()).contains(row * _columns + col);
  }

  bool _onRotatingHazard(_ArenaPlayer p, double seconds) {
    if (p.jumping) return false;
    final aspect = _arenaAspectRatio;
    final dx = (p.x - .51) * (aspect >= 1 ? aspect : 1.0);
    final dy = (p.y - .34) * (aspect >= 1 ? 1.0 : 1.0 / aspect);
    final angle = seconds * 1.12;
    final along = dx * math.cos(angle) + dy * math.sin(angle);
    final across = -dx * math.sin(angle) + dy * math.cos(angle);
    const beamHalfLength = .24;
    const heroRadius = .052;
    const beamHalfWidth = .009;
    return along.abs() <= beamHalfLength + heroRadius &&
        across.abs() <= beamHalfWidth + heroRadius;
  }

  void _checkEliminations() {
    final seconds = _elapsed, radius = _safeRadius(_elapsed);
    for (final p in _players.values) {
      if (p.eliminated || _eliminating.contains(p.id)) continue;
      if (!p.connected) {
        _eliminate(p, 'Bağlantısı kesildi');
        continue;
      }
      final aspect = _arenaAspectRatio;
      final dx = (p.x - .5) * (aspect >= 1 ? aspect : 1.0);
      final dy = (p.y - .5) * (aspect >= 1 ? 1.0 : 1.0 / aspect);
      if (math.sqrt(dx * dx + dy * dy) > radius && _damageReady(p.id)) {
        _eliminate(p, 'Güvenli alanın dışında kaldı');
      } else if (_onDangerTile(p, seconds) && _damageReady(p.id)) {
        _eliminate(p, 'Zemin çöktü');
      } else if (_onRotatingHazard(p, seconds) && _damageReady(p.id)) {
        _eliminate(p, 'Dönen engel çarptı');
      }
    }
  }

  bool _damageReady(String playerId) {
    final next = _nextDamageAt[playerId];
    return next == null || !DateTime.now().isBefore(next);
  }

  Future<void> _eliminate(_ArenaPlayer p, String reason) async {
    if (!_isHost || _eliminating.contains(p.id)) return;
    _eliminating.add(p.id);
    if (reason != 'Bağlantısı kesildi') {
      _nextDamageAt[p.id] = DateTime.now().add(const Duration(milliseconds: 2500));
    }
    if (widget.practice) {
      p.lives = math.max(0, p.lives - 1).toInt();
      p.damagedAt = DateTime.now();
      if (p.lives == 0) {
        p.eliminated = true;
        p.reason = reason;
        _phase = 'results';
      }
      _eliminating.remove(p.id);
      if (mounted) setState(() {});
      return;
    }
    try {
      final result = await OdaBackend.eliminateArenaPlayer(
        roomId: widget.roomId!, targetId: p.id, reason: reason,
      );
      p.lives = (result['lives_remaining'] as num?)?.toInt() ?? p.lives;
      p.eliminated = result['is_eliminated'] == true;
      if (result['changed'] == true) p.damagedAt = DateTime.now();
      await _load();
    } catch (_) {
      // Realtime refresh will retry the authoritative state.
    } finally {
      _eliminating.remove(p.id);
    }
  }

  Future<void> _checkTimeout() async {
    if (widget.practice || !_isHost || _phase != 'playing' || _finishing || _remaining > 0) return;
    _finishing = true;
    try {
      await OdaBackend.finishArenaGame(widget.roomId!);
      await _load();
    } catch (_) { _finishing = false; }
  }

  void _jump() {
    final own = _players[_myId];
    if (own == null || own.eliminated || _phase != 'playing') return;
    own.jumpUntil = DateTime.now().add(const Duration(milliseconds: 650));
    own.jumping = true;
  }

  void _updateStick(Offset pos, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    var v = (pos - center) / (size.shortestSide * .34);
    if (v.distance > 1) v = v / v.distance;
    setState(() => _joystick = v);
  }

  void _handleKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _keys.add(event.logicalKey);
      if (event.logicalKey == LogicalKeyboardKey.space) _jump();
    } else if (event is KeyUpEvent) {
      _keys.remove(event.logicalKey);
    }
  }

  String get _warning {
    final phase = _elapsed % 12;
    if (phase >= 9) return '⚠️ ZEMİN ÇÖKÜYOR! KIRMIZI KARELERDEN KAÇ!';
    if (phase >= 7) return '🚨 TEHLİKELİ KARELER İŞARETLENİYOR';
    if (_elapsed > 28) return '🌪️ GÜVENLİ ALAN KÜÇÜLÜYOR!';
    return '🏃 HAYATTA KAL! KENARLARDAN UZAK DUR!';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null && _players.isEmpty) {
      return Scaffold(appBar: AppBar(title: const Text('ODA ARENA')),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!), const SizedBox(height: 12),
          FilledButton(onPressed: _load, child: const Text('Yeniden dene')),
        ])));
    }
    final own = _players[_myId];
    final finished = _phase == 'results';
    final winner = _winnerId == null ? null : _players[_winnerId!]?.name ?? 'Oyuncu';
    return KeyboardListener(
      focusNode: _focusNode, autofocus: true, onKeyEvent: _handleKey,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.practice ? '🏝️ ODA ARENA • ANTRENMAN' : '🏝️ ODA ARENA',
            style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1),
          ),
          actions: [
            IconButton(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              tooltip: widget.practice ? 'Antrenmanı baştan başlat' : 'Yenile',
            ),
          ],
        ),
        body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
          final compact = constraints.maxWidth < 520;
          _arenaAspectRatio = (compact ? 1.18 : 1.42) * .87 / .89;
          return Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Row(children: [
              _HudPill(
                icon: widget.practice ? Icons.fitness_center_rounded : Icons.timer_rounded,
                label: finished ? 'TAMAMLANDI' : widget.practice ? 'ANTRENMAN' :
                  '${(_remaining ~/ 60).toString().padLeft(2, '0')}:${(_remaining % 60).toString().padLeft(2, '0')}',
                color: const Color(0xFFFFC857),
              ),
              const SizedBox(width: 8),
              _HudPill(icon: Icons.groups_rounded, label: '$_alive / ${_players.length}',
                color: const Color(0xFF68E0B2)),
              const SizedBox(width: 8),
              _LivesPill(lives: own?.lives ?? 3),
              const Spacer(),
              if (_isHost && !finished && !widget.practice) const Text('OYUN YÖNETİCİSİ',
                style: TextStyle(fontSize: 9, letterSpacing: 1, color: Colors.white54, fontWeight: FontWeight.bold)),
            ])),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Center(
              child: AspectRatio(aspectRatio: compact ? 1.18 : 1.42,
                child: RepaintBoundary(child: CustomPaint(
                  painter: _ArenaPainter(players: _players.values.toList(), startedAt: _startedAt,
                    seed: _seed, repaint: _ticker),
                  child: const SizedBox.expand(),
                )),
              ),
            ))),
            if (finished)
              _ResultPanel(
                winner: winner,
                survivors: _players.values.where((p) => !p.eliminated).map((p) => p.name).toList(),
                title: widget.practice ? 'ANTRENMAN TAMAMLANDI' : null,
                subtitle: widget.practice
                    ? 'Üç canını da kullandın. Tekrar deneyip daha uzun süre hayatta kal!'
                    : null,
                onRetry: widget.practice ? _resetPractice : null,
                onExit: () async {
                  final navigator = Navigator.of(context);
                  if (!widget.practice) await OdaBackend.leaveRoom(widget.roomId!);
                  if (mounted) navigator.pop();
                },
              )
            else ...[
              Padding(padding: const EdgeInsets.fromLTRB(18, 4, 18, 2),
                child: Text(own?.eliminated == true ? 'ELENDİN! Diğer oyuncuların mücadelesini izle.' : _warning,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: own?.eliminated == true ? const Color(0xFFFF8585) : const Color(0xFFFFC857),
                    fontWeight: FontWeight.w800, fontSize: compact ? 11 : 13, letterSpacing: .4))),
              Padding(padding: EdgeInsets.fromLTRB(compact ? 20 : 34, 10, compact ? 20 : 34, 18),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  _Joystick(value: _joystick, enabled: own != null && !own.eliminated,
                    onStart: _updateStick, onMove: _updateStick,
                    onEnd: () => setState(() => _joystick = Offset.zero)),
                  Column(children: [
                    Text(own?.eliminated == true ? 'İZLEYİCİ MODU' : 'HAREKET ET',
                      style: const TextStyle(fontSize: 10, color: Colors.white54, fontWeight: FontWeight.bold, letterSpacing: 1)),
                    const SizedBox(height: 8),
                    const Text('Joystick / WASD', style: TextStyle(color: Colors.white38, fontSize: 10)),
                  ]),
                  _JumpButton(enabled: own != null && !own.eliminated, onPressed: _jump),
                ])),
            ],
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 6),
              child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 11))),
          ]);
        })),
      ),
    );
  }
}

class _HudPill extends StatelessWidget {
  const _HudPill({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: const Color(0xFF25223D), borderRadius: BorderRadius.circular(30),
      border: Border.all(color: color.withValues(alpha: .28))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 15, color: color), const SizedBox(width: 6),
      Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: .5)),
    ]),
  );
}

class _LivesPill extends StatelessWidget {
  const _LivesPill({required this.lives});
  final int lives;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFF25223D),
      borderRadius: BorderRadius.circular(30),
      border: Border.all(color: const Color(0xFFFF7188).withValues(alpha: .32)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < 3; i++) ...[
        Icon(Icons.favorite_rounded, size: 15,
          color: i < lives ? const Color(0xFFFF7188) : Colors.white24),
        if (i < 2) const SizedBox(width: 3),
      ],
    ]),
  );
}

class _Joystick extends StatelessWidget {
  const _Joystick({required this.value, required this.enabled, required this.onStart, required this.onMove, required this.onEnd});
  final Offset value;
  final bool enabled;
  final void Function(Offset, Size) onStart, onMove;
  final VoidCallback onEnd;
  @override
  Widget build(BuildContext context) {
    const size = Size(112, 112);
    return Opacity(opacity: enabled ? 1 : .35, child: GestureDetector(
      onPanStart: enabled ? (d) => onStart(d.localPosition, size) : null,
      onPanUpdate: enabled ? (d) => onMove(d.localPosition, size) : null,
      onPanEnd: enabled ? (_) => onEnd() : null,
      onPanCancel: onEnd,
      child: SizedBox(width: size.width, height: size.height, child: Stack(alignment: Alignment.center, children: [
        Container(decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF292642),
          border: Border.all(color: Colors.white24, width: 2),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 18, offset: Offset(0, 8))])),
        Container(width: 42, height: 42, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF463E6D))),
        Transform.translate(offset: Offset(value.dx * 34, value.dy * 34),
          child: Container(width: 43, height: 43, decoration: BoxDecoration(shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [Color(0xFFB4A1FF), Color(0xFF7255E8)]),
            border: Border.all(color: Colors.white70, width: 1.5),
            boxShadow: const [BoxShadow(color: Color(0x667255E8), blurRadius: 12, offset: Offset(0, 4))]))),
      ])),
    ));
  }
}

class _JumpButton extends StatelessWidget {
  const _JumpButton({required this.enabled, required this.onPressed});
  final bool enabled;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Opacity(opacity: enabled ? 1 : .35,
    child: GestureDetector(onTap: enabled ? onPressed : null,
      child: Container(width: 88, height: 88,
        decoration: BoxDecoration(shape: BoxShape.circle,
          gradient: const LinearGradient(colors: [Color(0xFFFFD36B), Color(0xFFFF8C45)]),
          border: Border.all(color: Colors.white70, width: 2),
          boxShadow: const [BoxShadow(color: Color(0x667D3C20), blurRadius: 16, offset: Offset(0, 7))]),
        child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.arrow_upward_rounded, color: Color(0xFF492A22), size: 30),
          Text('ZIPLA', style: TextStyle(color: Color(0xFF492A22), fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1)),
        ]))));
}

class _ArenaPainter extends CustomPainter {
  _ArenaPainter({
    required this.players,
    required this.startedAt,
    required this.seed,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<_ArenaPlayer> players;
  final DateTime? startedAt;
  final int seed;

  static const int columns = 8, rows = 6;
  static const List<Color> _tileColors = [
    Color(0xFF4DBB9B), Color(0xFF3CA98E), Color(0xFF56C5A3),
    Color(0xFF379B83), Color(0xFF48B294), Color(0xFF42A78C),
  ];

  double get elapsed => startedAt == null ? 0 :
      math.max(0, DateTime.now().difference(startedAt!).inMilliseconds / 1000).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final t = elapsed;
    _drawBackdrop(canvas, size, t);

    final arena = Rect.fromLTWH(
      size.width * .045, size.height * .045, size.width * .91, size.height * .91,
    );
    final outer = RRect.fromRectAndRadius(arena, const Radius.circular(27));
    canvas.drawRRect(outer.shift(const Offset(0, 12)),
      Paint()..color = const Color(0xAA050D20)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));
    canvas.drawRRect(outer.shift(const Offset(0, 8)),
      Paint()..shader = const LinearGradient(
        colors: [Color(0xFF263A5E), Color(0xFF101A32)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(arena));
    canvas.drawRRect(outer,
      Paint()..shader = const LinearGradient(
        colors: [Color(0xFF95E0CE), Color(0xFF3E8C88), Color(0xFF245A67)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ).createShader(arena));
    canvas.drawRRect(
      RRect.fromRectAndRadius(arena.deflate(5), const Radius.circular(23)),
      Paint()..color = const Color(0xFF183D50),
    );
    _drawIslandDepth(canvas, arena, t);

    const gap = 4.5;
    final board = arena.deflate(9);
    final tileW = (board.width - gap * (columns + 1)) / columns;
    final tileH = (board.height - gap * (rows + 1)) / rows;
    final cycle = t % 12;
    final stage = (t ~/ 12).toInt();
    final danger = _dangerCells(stage);

    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final index = row * columns + col;
        final rect = Rect.fromLTWH(
          board.left + gap + col * (tileW + gap),
          board.top + gap + row * (tileH + gap),
          tileW, tileH,
        );
        _drawTile(canvas, rect, row, col, danger.contains(index), cycle, t);
      }
    }

    _drawBoardTrim(canvas, arena, t);
    _drawSafeZone(canvas, arena, t);
    _drawRotatingHazard(canvas, arena, t);
    for (final player in players) {
      _drawPlayer(canvas, arena, player, t);
    }
    _drawCornerDecor(canvas, arena, t);
  }

  void _drawBackdrop(Canvas canvas, Size size, double t) {
    final bounds = Offset.zero & size;
    canvas.drawRect(bounds, Paint()..shader = const LinearGradient(
      colors: [Color(0xFF101C37), Color(0xFF182A49), Color(0xFF1B1838)],
      begin: Alignment.topLeft, end: Alignment.bottomRight,
    ).createShader(bounds));

    final random = math.Random(seed ^ 0x51A7);
    for (var i = 0; i < 54; i++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * size.height;
      final phase = (t * (0.7 + random.nextDouble()) + i) % math.pi;
      final alpha = .06 + math.sin(phase).abs() * .12;
      canvas.drawCircle(Offset(x, y), 1 + random.nextDouble() * 1.7,
        Paint()..color = const Color(0xFFBCEBFF).withValues(alpha: alpha));
    }

    for (var i = 0; i < 5; i++) {
      final x = size.width * (.08 + i * .21);
      final y = size.height * (i.isEven ? .88 : .12);
      final pulse = 1 + math.sin(t * 1.5 + i) * .12;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: 34 * pulse, height: 8 * pulse),
        Paint()..color = const Color(0xFF3BAFA8).withValues(alpha: .13),
      );
    }
  }

  void _drawTile(Canvas canvas, Rect rect, int row, int col,
      bool isDanger, double cycle, double t) {
    final warning = isDanger && cycle >= 6.8 && cycle < 9;
    final active = isDanger && cycle >= 9;
    final collapsed = isDanger && cycle >= 10.05;
    final base = _tileColors[(row * 3 + col * 2) % _tileColors.length];

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.shift(const Offset(0, 3)), const Radius.circular(8)),
      Paint()..color = const Color(0x66081924),
    );

    if (collapsed) {
      final hole = RRect.fromRectAndRadius(rect.deflate(2), const Radius.circular(7));
      canvas.drawRRect(hole, Paint()..shader = const LinearGradient(
        colors: [Color(0xFF100F22), Color(0xFF28152A), Color(0xFF0B1425)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ).createShader(rect));
      final molten = Rect.fromCenter(
        center: rect.center + Offset(0, rect.height * .18),
        width: rect.width * .72, height: rect.height * .34,
      );
      canvas.drawOval(molten, Paint()
        ..color = const Color(0xFFFF6A2F).withValues(alpha: .42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
      canvas.drawOval(molten, Paint()..shader = const RadialGradient(
        colors: [Color(0xFFFFE18A), Color(0xFFFF7136), Color(0xFF852C34)],
      ).createShader(molten));
      final edge = Paint()..color = const Color(0xFFFFA15A).withValues(alpha: .85)
        ..strokeWidth = 2..style = PaintingStyle.stroke;
      canvas.drawRRect(hole, edge);
      for (var i = 0; i < 4; i++) {
        final angle = i * math.pi / 2 + row * .4 + col * .3;
        final start = rect.center + Offset(math.cos(angle), math.sin(angle)) * rect.shortestSide * .27;
        final finish = rect.center + Offset(math.cos(angle + .22), math.sin(angle + .22)) * rect.shortestSide * .48;
        canvas.drawLine(start, finish,
          Paint()..color = const Color(0xFFFFC36C).withValues(alpha: .9)
            ..strokeWidth = 2.2..strokeCap = StrokeCap.round);
      }
      final spark = .6 + math.sin(t * 11 + row + col).abs() * .4;
      canvas.drawCircle(rect.center, 2.2 + spark,
        Paint()..color = const Color(0xFFFFE49A).withValues(alpha: spark));
      return;
    }

    final Gradient fill = active
      ? const LinearGradient(colors: [Color(0xFF7D263C), Color(0xFFD04C48), Color(0xFF812B42)])
      : warning
        ? const LinearGradient(colors: [Color(0xFF987044), Color(0xFFDBA24B), Color(0xFF87503D)])
        : LinearGradient(
            colors: [Color.lerp(base, Colors.white, .20)!, base, Color.lerp(base, Colors.black, .16)!],
            begin: Alignment.topLeft, end: Alignment.bottomRight,
          );

    final rounded = RRect.fromRectAndRadius(rect, const Radius.circular(8));
    canvas.drawRRect(rounded, Paint()..shader = fill.createShader(rect));
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(2), const Radius.circular(6)),
      Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: active ? .10 : .19),
    );

    final bevel = Paint()..color = Colors.white.withValues(alpha: .13)..strokeWidth = 1;
    canvas.drawLine(rect.topLeft + const Offset(7, 4), rect.topRight + const Offset(-7, 4), bevel);
    final stud = Paint()..color = const Color(0xFFCBF6DB).withValues(alpha: .34);
    canvas.drawCircle(rect.topLeft + const Offset(6, 6), 1.35, stud);
    canvas.drawCircle(rect.topRight + const Offset(-6, 6), 1.35, stud);

    if (!warning && !active && (row + col) % 3 == 0) {
      final center = rect.center;
      final rune = Paint()..color = const Color(0xFFA9F1DC).withValues(alpha: .11)
        ..style = PaintingStyle.stroke..strokeWidth = 1;
      canvas.drawCircle(center, math.min(rect.width, rect.height) * .16, rune);
      canvas.drawLine(center + const Offset(-4, 0), center + const Offset(4, 0), rune);
      canvas.drawLine(center + const Offset(0, -4), center + const Offset(0, 4), rune);
    }

    if (warning) {
      final pulse = .35 + (math.sin(t * 13).abs() * .55);
      canvas.drawRRect(rounded,
        Paint()..color = const Color(0xFFFFE27A).withValues(alpha: pulse)
          ..style = PaintingStyle.stroke..strokeWidth = 3.0);
      _drawWarningTriangle(canvas, rect.center, math.min(rect.width, rect.height) * .17);
    } else if (active) {
      canvas.drawRRect(rounded, Paint()
        ..color = const Color(0xFFFF653E).withValues(alpha: .24)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
      _drawCrackedTile(canvas, rect, t);
    }
  }

  void _drawWarningTriangle(Canvas canvas, Offset center, double size) {
    final path = Path()
      ..moveTo(center.dx, center.dy - size)
      ..lineTo(center.dx + size * .9, center.dy + size * .7)
      ..lineTo(center.dx - size * .9, center.dy + size * .7)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFFFFD76A));
    final text = TextPainter(
      text: const TextSpan(text: '!', style: TextStyle(
        color: Color(0xFF6C3926), fontSize: 11, fontWeight: FontWeight.w900,
      )),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, center - Offset(text.width / 2, text.height / 2 + 1));
  }

  void _drawCrackedTile(Canvas canvas, Rect rect, double t) {
    final center = rect.center;
    final crack = Paint()
      ..color = const Color(0xFFFFD18A).withValues(alpha: .95)
      ..strokeWidth = 2.2..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    final hot = Paint()
      ..color = const Color(0xFFFF8A3D).withValues(alpha: .7)
      ..strokeWidth = 5
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    final points = [
      center + Offset(-rect.width * .38, -rect.height * .42),
      center + Offset(-rect.width * .10, -rect.height * .08),
      center + Offset(rect.width * .05, rect.height * .08),
      center + Offset(rect.width * .36, rect.height * .40),
    ];
    for (var i = 0; i < points.length - 1; i++) {
      canvas.drawLine(points[i], points[i + 1], hot);
      canvas.drawLine(points[i], points[i + 1], crack);
    }
    canvas.drawCircle(center, 3 + math.sin(t * 10).abs() * 2,
      Paint()..color = const Color(0xFFFFB34E));
  }

  void _drawBoardTrim(Canvas canvas, Rect arena, double t) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(arena.deflate(3), const Radius.circular(23)),
      Paint()..color = const Color(0xFFBCEBDD).withValues(alpha: .22)
        ..style = PaintingStyle.stroke..strokeWidth = 1.8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(arena.deflate(1), const Radius.circular(25)),
      Paint()..color = const Color(0xFF6BE1C3).withValues(alpha: .18 + math.sin(t * 2).abs() * .08)
        ..style = PaintingStyle.stroke..strokeWidth = 4
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
  }

  void _drawSafeZone(Canvas canvas, Rect arena, double seconds) {
    final radius = (.48 - .455 * (seconds / 112).clamp(0.0, 1.0).toDouble()) *
        math.min(arena.width, arena.height).toDouble();
    final center = arena.center;
    final pulse = .82 + math.sin(seconds * 3.2) * .10;
    canvas.drawCircle(center, radius,
      Paint()..color = const Color(0xFF63E6C7).withValues(alpha: .09));
    canvas.drawCircle(center, radius + 5,
      Paint()..color = const Color(0xFF6FE8CE).withValues(alpha: .12)
        ..style = PaintingStyle.stroke..strokeWidth = 8
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    canvas.drawCircle(center, radius,
      Paint()..color = const Color(0xFFC5FFF1).withValues(alpha: pulse)
        ..style = PaintingStyle.stroke..strokeWidth = 2.6);
    canvas.drawCircle(center, radius - 4,
      Paint()..color = const Color(0xFF84F4D5).withValues(alpha: .35)
        ..style = PaintingStyle.stroke..strokeWidth = .9);
  }

  Set<int> _dangerCells(int stage) {
    final random = math.Random(seed + stage * 7919);
    final result = <int>{};
    while (result.length < 4) { result.add(random.nextInt(columns * rows)); }
    return result;
  }

  void _drawPlayer(Canvas canvas, Rect arena, _ArenaPlayer player, double t) {
    final point = Offset(
      arena.left + player.x * arena.width,
      arena.top + player.y * arena.height,
    );
    final bob = player.jumping
        ? -math.sin(t * 12 + player.colorIndex) * 8 - 12
        : (player.moving ? math.sin(t * 15 + player.colorIndex) * 3.5 : math.sin(t * 4 + player.colorIndex) * 1.5);
    final radius = math.min(arena.width / 24, arena.height / 16).toDouble();
    final shadowWidth = radius * (player.jumping ? 1.4 : 2.15);
    canvas.drawOval(
      Rect.fromCenter(center: point + Offset(0, radius * 1.15),
        width: shadowWidth, height: radius * .48),
      Paint()..color = Colors.black.withValues(alpha: player.jumping ? .19 : .35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    if (player.moving && !player.jumping) {
      final dust = Paint()..color = const Color(0xFFCFFFEF).withValues(alpha: .32);
      canvas.drawCircle(point + Offset(-player.facingX * radius * .9, radius * .45), 2.1, dust);
      canvas.drawCircle(point + Offset(-player.facingX * radius * 1.2, radius * .7), 1.2, dust);
    }

    final center = point + Offset(0, bob - radius * .28);
    _drawFallbackPlayer(canvas, center, radius, player, t);

    if (player.damagedAt != null) {
      final flashAge = DateTime.now().difference(player.damagedAt!).inMilliseconds;
      if (flashAge >= 0 && flashAge < 520) {
        final alpha = (1 - flashAge / 520).clamp(0.0, 1.0).toDouble();
        canvas.drawCircle(point, radius * (1.5 + flashAge / 520),
          Paint()..color = const Color(0xFFFF596B).withValues(alpha: alpha * .55)
            ..style = PaintingStyle.stroke..strokeWidth = 3);
        for (var i = 0; i < 8; i++) {
          final angle = i * math.pi / 4 + flashAge * .004;
          final distance = radius * (.9 + flashAge / 520 * .8);
          final spark = point + Offset(math.cos(angle), math.sin(angle)) * distance;
          canvas.drawCircle(spark, math.max(1.2, radius * .075 * alpha),
            Paint()..color = (i.isEven ? const Color(0xFFFFD783) : const Color(0xFFFF6875))
              .withValues(alpha: alpha));
        }
      }
    }

    _drawNameTag(canvas, player.eliminated ? 'ELENDİ' : player.name,
      point + Offset(0, radius * 1.45 + bob),
      player.eliminated ? const Color(0xFFFFA1A8) : Colors.white);
    _drawLifePips(canvas, point + Offset(0, radius * 1.88 + bob), player.lives);

    if (player.eliminated) {
      canvas.drawCircle(point, radius * 1.55, Paint()..color = const Color(0x99091322));
      final cross = Paint()..color = const Color(0xFFFF6579)
        ..strokeWidth = 3.0..strokeCap = StrokeCap.round;
      canvas.drawLine(point + Offset(-radius * .48, -radius * .48),
        point + Offset(radius * .48, radius * .48), cross);
      canvas.drawLine(point + Offset(radius * .48, -radius * .48),
        point + Offset(-radius * .48, radius * .48), cross);
    }
  }

  void _drawFallbackPlayer(
      Canvas canvas, Offset center, double radius, _ArenaPlayer player, double t) {
    final index = player.colorIndex % 8;
    final main = _arenaColors[index];
    final dark = Color.lerp(main, const Color(0xFF171A32), .34)!;
    final light = Color.lerp(main, Colors.white, .48)!;
    final stride = player.moving ? math.sin(t * 16 + index) : 0.0;
    final squash = player.jumping ? 1.10 : (player.moving ? 1.0 + stride.abs() * .025 : 1.0);
    final stretch = player.jumping ? .91 : (player.moving ? 1.0 - stride.abs() * .025 : 1.0);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(squash, stretch);

    // Feet and legs: layered highlights make the little heroes feel rounded.
    final footY = radius * 1.08;
    for (var side = -1; side <= 1; side += 2) {
      final swing = player.moving ? stride * side * radius * .13 : 0.0;
      final legRect = Rect.fromCenter(
        center: Offset(side * radius * .30 + swing * .35, radius * .78),
        width: radius * .29, height: radius * .62,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(legRect, Radius.circular(radius * .14)),
        Paint()..shader = LinearGradient(
          colors: [light, main, dark],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ).createShader(legRect),
      );
      final shoeRect = Rect.fromCenter(
        center: Offset(side * radius * .34 + swing, footY),
        width: radius * .74, height: radius * .40,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(shoeRect, Radius.circular(radius * .18)),
        Paint()..shader = const LinearGradient(
          colors: [Color(0xFFF9F5FF), Color(0xFFB9C4DB), Color(0xFF59627E)],
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
        ).createShader(shoeRect),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(shoeRect.deflate(1.2), Radius.circular(radius * .16)),
        Paint()..color = Colors.white.withValues(alpha: .55)
          ..style = PaintingStyle.stroke..strokeWidth = 1,
      );
    }

    // Back accessories and ears/wings sit behind the torso.
    if (index == 5) {
      final wingPaint = Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFE4A8FF), Color(0xFF8E55D8), Color(0xFF4D2A92)],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ).createShader(Rect.fromCenter(center: Offset.zero, width: radius * 2.8, height: radius * 1.8));
      final wing = Path()
        ..moveTo(-radius * .48, radius * .02)
        ..quadraticBezierTo(-radius * 1.85, -radius * .95, -radius * 1.45, radius * .62)
        ..quadraticBezierTo(-radius * .95, radius * .88, -radius * .42, radius * .56)
        ..close();
      canvas.drawPath(wing, wingPaint);
      canvas.drawPath(wing, Paint()..color = const Color(0xFFFFD8FF).withValues(alpha: .65)
        ..style = PaintingStyle.stroke..strokeWidth = 1.2);
      canvas.save();
      canvas.scale(-1, 1);
      canvas.drawPath(wing, wingPaint);
      canvas.drawPath(wing, Paint()..color = const Color(0xFFFFD8FF).withValues(alpha: .65)
        ..style = PaintingStyle.stroke..strokeWidth = 1.2);
      canvas.restore();
    } else {
      final backpack = Rect.fromCenter(
        center: Offset(0, radius * .25), width: radius * 1.85, height: radius * 1.25,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(backpack, Radius.circular(radius * .37)),
        Paint()..shader = LinearGradient(
          colors: [Color.lerp(main, Colors.white, .22)!, dark],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ).createShader(backpack),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(backpack.deflate(radius * .12), Radius.circular(radius * .28)),
        Paint()..color = Colors.white.withValues(alpha: .18)
          ..style = PaintingStyle.stroke..strokeWidth = 1,
      );
      canvas.drawCircle(Offset(-radius * .58, radius * .18), radius * .12,
        Paint()..color = const Color(0xFFFFD36B));
    }

    // Arms with rounded gloves.
    for (var side = -1; side <= 1; side += 2) {
      final armRect = Rect.fromCenter(
        center: Offset(side * radius * .72, radius * .36 + stride * side * radius * .06),
        width: radius * .44, height: radius * .95,
      );
      canvas.save();
      canvas.translate(armRect.center.dx, armRect.center.dy);
      canvas.rotate(side * (player.moving ? .22 + stride * .16 : .12));
      final local = Rect.fromCenter(center: Offset.zero, width: armRect.width, height: armRect.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(local, Radius.circular(radius * .22)),
        Paint()..shader = LinearGradient(
          colors: [light, main, dark],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ).createShader(local),
      );
      canvas.drawCircle(Offset(0, radius * .43), radius * .18,
        Paint()..shader = RadialGradient(
          colors: [Colors.white, light, main],
          stops: const [0, .35, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius * .2)));
      canvas.restore();
    }

    // Torso: bright top rim, deep lower shading and small costume details.
    final torso = Rect.fromCenter(
      center: Offset(0, radius * .46), width: radius * 1.36, height: radius * 1.47,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(torso.shift(Offset(0, radius * .07)), Radius.circular(radius * .43)),
      Paint()..color = Colors.black.withValues(alpha: .25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(torso, Radius.circular(radius * .43)),
      Paint()..shader = const LinearGradient(
        colors: [Color(0xFFF8FBFF), Color(0xFFD9E0F0), Color(0xFF8792B1)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ).createShader(torso),
    );
    final jacket = torso.deflate(radius * .10);
    canvas.drawRRect(
      RRect.fromRectAndRadius(jacket, Radius.circular(radius * .36)),
      Paint()..shader = LinearGradient(
        colors: [light, main, dark],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ).createShader(jacket),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(jacket.deflate(1), Radius.circular(radius * .34)),
      Paint()..color = Colors.white.withValues(alpha: .44)
        ..style = PaintingStyle.stroke..strokeWidth = 1.1,
    );

    // A soft belly patch is distinctive for the creature characters.
    if (index == 2 || index == 4 || index == 5 || index == 6) {
      final belly = Rect.fromCenter(
        center: Offset(0, radius * .55), width: radius * .77, height: radius * .89,
      );
      canvas.drawOval(belly, Paint()..shader = const LinearGradient(
        colors: [Color(0xFFFFF5DD), Color(0xFFE6D7BD), Color(0xFFB9A58C)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ).createShader(belly));
      canvas.drawOval(belly.deflate(1), Paint()..color = Colors.white.withValues(alpha: .65)
        ..style = PaintingStyle.stroke..strokeWidth = 1);
    } else {
      final belt = Rect.fromCenter(
        center: Offset(0, radius * .79), width: radius * 1.18, height: radius * .16,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(belt, Radius.circular(radius * .08)),
        Paint()..color = const Color(0xFF60402F),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: radius * .26, height: radius * .23),
          const Radius.circular(2),
        ).shift(Offset(0, radius * .79)),
        Paint()..color = const Color(0xFFFFD16B)
          ..style = PaintingStyle.stroke..strokeWidth = 1.4,
      );
    }

    // Head and ears: eight different silhouettes rather than recoloured blobs.
    final headCenter = Offset(0, -radius * .36);
    final headRadius = radius * .78;
    if (index == 0 || index == 7) {
      for (var side = -1; side <= 1; side += 2) {
        final ear = Path()
          ..moveTo(side * radius * .40, -radius * .79)
          ..quadraticBezierTo(side * radius * .90, -radius * 1.62, side * radius * .95, -radius * .63)
          ..quadraticBezierTo(side * radius * .73, -radius * .27, side * radius * .42, -radius * .20)
          ..close();
        canvas.drawPath(ear, Paint()..shader = LinearGradient(
          colors: [light, main, dark],
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
        ).createShader(Rect.fromCenter(center: Offset(side * radius * .65, -radius * .8),
          width: radius * .7, height: radius * 1.1)));
        canvas.drawPath(ear, Paint()..color = dark.withValues(alpha: .38)
          ..style = PaintingStyle.stroke..strokeWidth = 1.1);
        final inner = Path()
          ..moveTo(side * radius * .53, -radius * .75)
          ..quadraticBezierTo(side * radius * .79, -radius * 1.22, side * radius * .82, -radius * .67)
          ..close();
        canvas.drawPath(inner, Paint()..color = index == 7
          ? const Color(0xFFFFC7C2) : const Color(0xFFFFD2C3));
      }
    } else if (index == 1) {
      for (var side = -1; side <= 1; side += 2) {
        final ear = Rect.fromCenter(
          center: Offset(side * radius * .45, -radius * 1.16),
          width: radius * .38, height: radius * 1.22,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(ear, Radius.circular(radius * .2)),
          Paint()..shader = const LinearGradient(
            colors: [Color(0xFFFFFAFF), Color(0xFFFF9CCB), Color(0xFFE958A2)],
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
          ).createShader(ear),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(ear.deflate(radius * .10), Radius.circular(radius * .18)),
          Paint()..color = const Color(0xFFFFC6E2),
        );
      }
    } else if (index == 5) {
      for (var side = -1; side <= 1; side += 2) {
        final horn = Path()
          ..moveTo(side * radius * .35, -radius * .82)
          ..quadraticBezierTo(side * radius * .72, -radius * 1.55, side * radius * .83, -radius * .74)
          ..close();
        canvas.drawPath(horn, Paint()..shader = const LinearGradient(
          colors: [Color(0xFFFFE9B0), Color(0xFFD7B2FF), Color(0xFF8451C5)],
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
        ).createShader(Rect.fromCenter(center: Offset(side * radius * .62, -radius * 1.05),
          width: radius * .55, height: radius * .85)));
      }
    } else if (index == 6) {
      for (var i = -2; i <= 2; i++) {
        final x = i * radius * .27;
        final spike = Path()
          ..moveTo(x - radius * .11, -radius * .82)
          ..lineTo(x, -radius * 1.13)
          ..lineTo(x + radius * .13, -radius * .80)
          ..close();
        canvas.drawPath(spike, Paint()..color = const Color(0xFF2D9F58));
        canvas.drawPath(spike, Paint()..color = const Color(0xFFB7F18B).withValues(alpha: .7)
          ..style = PaintingStyle.stroke..strokeWidth = 1);
      }
    }

    final head = Rect.fromCircle(center: headCenter, radius: headRadius);
    final headGradient = switch (index) {
      0 || 7 => const LinearGradient(colors: [Color(0xFFFFD28A), Color(0xFFE87A38), Color(0xFF9A3C29)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      1 => const LinearGradient(colors: [Color(0xFFFFF9FF), Color(0xFFFFB8D9), Color(0xFFDF5C9A)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      2 || 6 => const LinearGradient(colors: [Color(0xFFE1FF9C), Color(0xFF70D45E), Color(0xFF268A53)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      3 => const LinearGradient(colors: [Color(0xFFFFE56C), Color(0xFFFFB52B), Color(0xFFC96820)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      4 => const LinearGradient(colors: [Color(0xFFF9FCFF), Color(0xFFBDD9F8), Color(0xFF577EBD)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      _ => const LinearGradient(colors: [Color(0xFFE5C4FF), Color(0xFFAA73E8), Color(0xFF613BAF)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
    };
    canvas.drawOval(head.shift(Offset(0, radius * .04)),
      Paint()..color = Colors.black.withValues(alpha: .20)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawOval(head, Paint()..shader = headGradient.createShader(head));
    canvas.drawOval(head.deflate(1), Paint()..color = Colors.white.withValues(alpha: .45)
      ..style = PaintingStyle.stroke..strokeWidth = 1);

    // Robot face is a rounded dark glass visor; everyone else has a soft muzzle.
    if (index == 3) {
      final visor = Rect.fromCenter(center: headCenter + Offset(0, radius * .05),
        width: radius * 1.14, height: radius * .69);
      canvas.drawRRect(
        RRect.fromRectAndRadius(visor, Radius.circular(radius * .24)),
        Paint()..shader = const LinearGradient(
          colors: [Color(0xFF18253B), Color(0xFF080F20)],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ).createShader(visor),
      );
      final eye = Paint()..color = const Color(0xFF48F0FF)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
      canvas.drawOval(Rect.fromCenter(center: headCenter + Offset(-radius * .25, radius * .04),
        width: radius * .20, height: radius * .12), eye);
      canvas.drawOval(Rect.fromCenter(center: headCenter + Offset(radius * .25, radius * .04),
        width: radius * .20, height: radius * .12), eye);
      canvas.drawLine(headCenter + Offset(-radius * .32, radius * .24),
        headCenter + Offset(radius * .32, radius * .24),
        Paint()..color = const Color(0xFF64E8FF)..strokeWidth = 1.2);
    } else {
      final eyeY = headCenter.dy + radius * .02;
      for (var side = -1; side <= 1; side += 2) {
        final eyeCenter = Offset(side * radius * .29, eyeY);
        final eyeRect = Rect.fromCircle(center: eyeCenter, radius: radius * .19);
        canvas.drawOval(eyeRect, Paint()..color = Colors.white);
        canvas.drawCircle(eyeCenter + Offset(side * radius * .025, radius * .015),
          radius * .105, Paint()..color = const Color(0xFF26334A));
        canvas.drawCircle(eyeCenter + Offset(side * radius * .035, -radius * .025),
          radius * .045, Paint()..color = const Color(0xFF101B2A));
        canvas.drawCircle(eyeCenter + Offset(-radius * .035, -radius * .055),
          radius * .035, Paint()..color = Colors.white);
        canvas.drawCircle(Offset(side * radius * .49, eyeY + radius * .28), radius * .10,
          Paint()..color = const Color(0xFFFF7892).withValues(alpha: .55));
      }
      final smile = Path()
        ..moveTo(-radius * .19, headCenter.dy + radius * .30)
        ..quadraticBezierTo(0, headCenter.dy + radius * .49, radius * .19, headCenter.dy + radius * .30);
      canvas.drawPath(smile, Paint()..color = const Color(0xFF633D48)
        ..style = PaintingStyle.stroke..strokeWidth = 1.8..strokeCap = StrokeCap.round);
    }

    // Signature props identify each class instantly.
    if (index == 0 || index == 7) {
      final gogglesY = headCenter.dy - radius * .30;
      for (var side = -1; side <= 1; side += 2) {
        final goggle = Rect.fromCenter(
          center: Offset(side * radius * .28, gogglesY), width: radius * .38, height: radius * .31,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(goggle, Radius.circular(radius * .12)),
          Paint()..shader = const LinearGradient(
            colors: [Color(0xFFFFE7A1), Color(0xFF8D5735)],
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
          ).createShader(goggle),
        );
        canvas.drawCircle(goggle.center, radius * .105,
          Paint()..shader = const RadialGradient(
            colors: [Color(0xFFB8F6FF), Color(0xFF3283BD), Color(0xFF173E68)],
          ).createShader(goggle));
        canvas.drawCircle(goggle.center - Offset(radius * .035, radius * .035),
          radius * .035, Paint()..color = Colors.white.withValues(alpha: .8));
      }
      canvas.drawLine(Offset(-radius * .10, gogglesY), Offset(radius * .10, gogglesY),
        Paint()..color = const Color(0xFF74513C)..strokeWidth = 2);
    } else if (index == 2) {
      final hat = Path()
        ..moveTo(-radius * .78, -radius * .68)
        ..quadraticBezierTo(0, -radius * 1.42, radius * .76, -radius * .70)
        ..lineTo(radius * .84, -radius * .52)
        ..quadraticBezierTo(0, -radius * .36, -radius * .84, -radius * .52)
        ..close();
      canvas.drawPath(hat, Paint()..shader = const LinearGradient(
        colors: [Color(0xFFE8C78A), Color(0xFF97623D)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(Rect.fromCenter(center: Offset(0, -radius * .9), width: radius * 1.8, height: radius * .8)));
      canvas.drawPath(hat, Paint()..color = const Color(0xFFFFE7B2).withValues(alpha: .6)
        ..style = PaintingStyle.stroke..strokeWidth = 1);
    } else if (index == 4) {
      final cap = Rect.fromCenter(center: headCenter - Offset(0, radius * .48),
        width: radius * 1.48, height: radius * .37);
      canvas.drawRRect(RRect.fromRectAndRadius(cap, Radius.circular(radius * .15)),
        Paint()..shader = const LinearGradient(colors: [Color(0xFF8DC7FF), Color(0xFF315FA5)])
          .createShader(cap));
      canvas.drawLine(cap.bottomLeft + Offset(radius * .1, 0),
        cap.bottomRight - Offset(radius * .1, 0),
        Paint()..color = const Color(0xFFFFD27C)..strokeWidth = 2);
    } else if (index == 7) {
      final hat = Path()
        ..moveTo(-radius * .69, -radius * .74)
        ..lineTo(-radius * .48, -radius * 1.25)
        ..lineTo(-radius * .12, -radius * .97)
        ..lineTo(radius * .12, -radius * 1.34)
        ..lineTo(radius * .40, -radius * .92)
        ..lineTo(radius * .67, -radius * .73)
        ..close();
      canvas.drawPath(hat, Paint()..color = const Color(0xFF33233D));
      canvas.drawPath(hat, Paint()..color = const Color(0xFFFFD16B)
        ..style = PaintingStyle.stroke..strokeWidth = 1.6);
      canvas.drawCircle(Offset(0, -radius * 1.02), radius * .12,
        Paint()..color = const Color(0xFFFFD16B));
    } else if (index == 3) {
      canvas.drawLine(Offset(0, -radius * 1.13), Offset(0, -radius * 1.42),
        Paint()..color = const Color(0xFF697B9B)..strokeWidth = 3);
      canvas.drawCircle(Offset(0, -radius * 1.46), radius * .11,
        Paint()..shader = const RadialGradient(colors: [Color(0xFFFFFFA8), Color(0xFFFFB52C)])
          .createShader(Rect.fromCircle(center: Offset(0, -radius * 1.46), radius: radius * .12)));
    } else if (index == 5) {
      canvas.drawCircle(Offset(-radius * .49, -radius * .63), radius * .12,
        Paint()..color = const Color(0xFFFFE7B4));
      canvas.drawCircle(Offset(radius * .49, -radius * .63), radius * .12,
        Paint()..color = const Color(0xFFFFE7B4));
    }

    // Strong glossy streaks and contact highlights finish the toy-like 3D volume.
    final gloss = Paint()..shader = RadialGradient(
      colors: [Colors.white.withValues(alpha: .5), Colors.white.withValues(alpha: 0)],
      stops: const [0, 1],
    ).createShader(Rect.fromCircle(center: headCenter - Offset(radius * .27, radius * .36),
      radius: radius * .49));
    canvas.drawOval(
      Rect.fromCenter(center: headCenter - Offset(radius * .25, radius * .42),
        width: radius * .72, height: radius * .36),
      gloss,
    );
    canvas.drawLine(
      Offset(-radius * .47, radius * .96), Offset(radius * .47, radius * .96),
      Paint()..color = Colors.white.withValues(alpha: .28)..strokeWidth = 1.4..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  void _drawNameTag(Canvas canvas, String value, Offset center, Color color) {
    final painter = TextPainter(
      text: TextSpan(text: value.length > 12 ? '${value.substring(0, 11)}…' : value,
        style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900)),
      textDirection: TextDirection.ltr, maxLines: 1,
    )..layout(maxWidth: 82);
    final pill = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center + const Offset(0, 1), width: painter.width + 13, height: 15),
      const Radius.circular(7),
    );
    canvas.drawRRect(pill, Paint()..color = const Color(0xCC101D31));
    canvas.drawRRect(pill, Paint()..color = color.withValues(alpha: .38)
      ..style = PaintingStyle.stroke..strokeWidth = .8);
    painter.paint(canvas, center - Offset(painter.width / 2, painter.height / 2));
  }

  void _drawLifePips(Canvas canvas, Offset center, int lives) {
    for (var i = 0; i < 3; i++) {
      final active = i < lives;
      final point = center + Offset((i - 1) * 7.2, 0);
      canvas.drawCircle(point, 2.7,
        Paint()..color = active ? const Color(0xFFFF7188) : const Color(0xFF657085));
      canvas.drawCircle(point, 1.0,
        Paint()..color = active ? const Color(0xFFFFD0D8) : Colors.white24);
    }
  }

  void _drawRotatingHazard(Canvas canvas, Rect arena, double t) {
    final center = Offset(arena.left + arena.width * .51,
        arena.top + arena.height * .34);
    final scale = math.min(arena.width, arena.height);
    final length = scale * .24;
    final thickness = math.max(7.0, scale * .018);

    canvas.drawCircle(center, length * .55,
      Paint()..color = const Color(0xFFFF8D42).withValues(alpha: .13 + math.sin(t * 3).abs() * .08)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
    canvas.drawCircle(center + const Offset(0, 7), length * .28,
      Paint()..color = const Color(0xFF071323).withValues(alpha: .55));
    canvas.drawCircle(center, length * .32,
      Paint()..shader = const RadialGradient(
        colors: [Color(0xFF697B9E), Color(0xFF273650), Color(0xFF111D34)],
        stops: [0, .58, 1],
      ).createShader(Rect.fromCircle(center: center, radius: length * .32)));
    canvas.drawCircle(center, length * .32,
      Paint()..color = const Color(0xFFB6CBE7).withValues(alpha: .7)
        ..style = PaintingStyle.stroke..strokeWidth = 2);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(t * 1.12);
    final beam = Rect.fromCenter(center: Offset.zero, width: length * 2.0, height: thickness);
    canvas.drawRRect(
      RRect.fromRectAndRadius(beam.inflate(3), Radius.circular(thickness)),
      Paint()..color = const Color(0xFFFF9F42).withValues(alpha: .25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(beam, Radius.circular(thickness * .48)),
      Paint()..shader = const LinearGradient(
        colors: [Color(0xFFFFE3A0), Color(0xFFFF9D3F), Color(0xFFB94F29)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(beam),
    );
    canvas.drawLine(
      Offset(-length * .82, -thickness * .25),
      Offset(length * .82, -thickness * .25),
      Paint()..color = Colors.white.withValues(alpha: .75)
        ..strokeWidth = math.max(1.1, thickness * .12)..strokeCap = StrokeCap.round,
    );
    for (var side = -1; side <= 1; side += 2) {
      final end = Offset(side * length * .88, 0);
      canvas.drawCircle(end, thickness * .66,
        Paint()..shader = const RadialGradient(
          colors: [Color(0xFFFFF1C6), Color(0xFFFFB84C), Color(0xFF91512C)],
        ).createShader(Rect.fromCircle(center: end, radius: thickness * .7)));
      canvas.drawCircle(end, thickness * .66,
        Paint()..color = const Color(0xFFFFE9B2).withValues(alpha: .85)
          ..style = PaintingStyle.stroke..strokeWidth = 1);
    }
    canvas.restore();

    canvas.drawCircle(center, length * .19,
      Paint()..shader = const RadialGradient(
        colors: [Color(0xFFE7F5FF), Color(0xFF6B7FA5), Color(0xFF202E49)],
      ).createShader(Rect.fromCircle(center: center, radius: length * .20)));
    canvas.drawCircle(center, length * .095,
      Paint()..color = const Color(0xFFFFD66B));
    canvas.drawCircle(center, length * .04,
      Paint()..color = const Color(0xFFFFF7D2));
  }

  void _drawIslandDepth(Canvas canvas, Rect arena, double t) {
    final depth = math.min(20.0, arena.height * .045).toDouble();
    final topLeft = arena.bottomLeft + const Offset(5, -3);
    final topRight = arena.bottomRight + const Offset(-5, -3);
    final face = Path()
      ..moveTo(topLeft.dx, topLeft.dy)
      ..lineTo(topRight.dx, topRight.dy)
      ..lineTo(topRight.dx - 6, topRight.dy + depth)
      ..lineTo(topLeft.dx + 6, topLeft.dy + depth)
      ..close();
    canvas.drawPath(face.shift(const Offset(0, 4)),
      Paint()..color = const Color(0xAA030B1C)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    canvas.drawPath(face, Paint()..shader = const LinearGradient(
      colors: [Color(0xFF60718C), Color(0xFF35445F), Color(0xFF17263E)],
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
    ).createShader(Rect.fromLTRB(topLeft.dx, topLeft.dy, topRight.dx, topRight.dy + depth)));
    canvas.drawPath(face, Paint()..color = const Color(0xFFB9D6C9).withValues(alpha: .45)
      ..style = PaintingStyle.stroke..strokeWidth = 1.4);

    const blocks = 12;
    final blockWidth = (topRight.dx - topLeft.dx) / blocks;
    for (var i = 0; i < blocks; i++) {
      final left = topLeft.dx + i * blockWidth;
      final right = left + blockWidth - 2;
      final block = Rect.fromLTRB(left + 1, topLeft.dy + 3, right, topLeft.dy + depth - 1);
      final tone = i.isEven ? const Color(0xFF53637C) : const Color(0xFF40516D);
      canvas.drawRRect(
        RRect.fromRectAndRadius(block, const Radius.circular(3)),
        Paint()..shader = LinearGradient(
          colors: [Color.lerp(tone, Colors.white, .15)!, tone, const Color(0xFF1D2B43)],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ).createShader(block),
      );
      canvas.drawLine(block.topLeft + const Offset(3, 1), block.topRight - const Offset(3, 0),
        Paint()..color = Colors.white.withValues(alpha: .14)..strokeWidth = 1);
    }

    for (final fraction in [.22, .76]) {
      final x = arena.left + arena.width * fraction;
      final baseY = arena.bottom + depth * .72;
      final stream = Path()
        ..moveTo(x - 5, arena.bottom - 1)
        ..cubicTo(x - 10 + math.sin(t * 2) * 2, baseY - 2,
          x + 7 + math.sin(t * 2.4) * 3, baseY + 2,
          x + 3, arena.bottom + depth + 7);
      canvas.drawPath(stream, Paint()
        ..color = const Color(0xFF40C8F8).withValues(alpha: .55)
        ..strokeWidth = 8..style = PaintingStyle.stroke..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
      canvas.drawPath(stream, Paint()
        ..color = const Color(0xFFB8F4FF).withValues(alpha: .82)
        ..strokeWidth = 2..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);
      canvas.drawLine(Offset(x - 9, arena.bottom + 4), Offset(x + 8, arena.bottom + 4),
        Paint()..color = const Color(0xFF88E8FF).withValues(alpha: .25)..strokeWidth = 2);
    }

    final lavaX = arena.left + arena.width * .48;
    final lava = Path()
      ..moveTo(lavaX - 4, arena.bottom + 1)
      ..lineTo(lavaX + 2, arena.bottom + depth * .48)
      ..lineTo(lavaX - 3, arena.bottom + depth * .80);
    canvas.drawPath(lava, Paint()..color = const Color(0xFFFF9B40).withValues(alpha: .9)
      ..strokeWidth = 2.1..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);
  }

  void _drawCornerDecor(Canvas canvas, Rect arena, double t) {
    final points = [
      arena.topLeft + const Offset(24, 18),
      arena.topRight + const Offset(-24, 18),
      arena.bottomLeft + const Offset(24, -17),
      arena.bottomRight + const Offset(-24, -17),
    ];
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final base = Rect.fromCenter(center: point + const Offset(0, 5), width: 23, height: 16);
      canvas.drawRRect(
        RRect.fromRectAndRadius(base, const Radius.circular(4)),
        Paint()..shader = const LinearGradient(
          colors: [Color(0xFFB5C4D3), Color(0xFF5E728A), Color(0xFF344761)],
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
        ).createShader(base),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(base.deflate(2), const Radius.circular(3)),
        Paint()..color = const Color(0xFFD8E4E9).withValues(alpha: .45)
          ..style = PaintingStyle.stroke..strokeWidth = 1,
      );
      canvas.drawOval(
        Rect.fromCenter(center: point - const Offset(0, 5), width: 22, height: 9),
        Paint()..color = const Color(0xFF25364D),
      );
      final pulse = .72 + math.sin(t * 8 + i) * .15;
      final flame = Path()
        ..moveTo(point.dx - 5, point.dy - 8)
        ..quadraticBezierTo(point.dx - 11, point.dy - 21 - pulse * 5,
          point.dx, point.dy - 30 - pulse * 5)
        ..quadraticBezierTo(point.dx + 10, point.dy - 20 - pulse * 4,
          point.dx + 5, point.dy - 8)
        ..close();
      canvas.drawPath(flame, Paint()
        ..color = const Color(0xFFFF8D36).withValues(alpha: .30)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
      canvas.drawPath(flame, Paint()..shader = const LinearGradient(
        colors: [Color(0xFFFFF4A7), Color(0xFFFFB339), Color(0xFFFF5D26)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(Rect.fromCenter(center: point - const Offset(0, 19),
        width: 14, height: 25)));
      final core = Path()
        ..moveTo(point.dx - 2.5, point.dy - 9)
        ..quadraticBezierTo(point.dx - 4.5, point.dy - 20, point.dx, point.dy - 24 - pulse * 2)
        ..quadraticBezierTo(point.dx + 4.5, point.dy - 18, point.dx + 2.5, point.dy - 9)
        ..close();
      canvas.drawPath(core, Paint()..color = const Color(0xFFFFF7D0));
      canvas.drawCircle(point, 17 + pulse * 2,
        Paint()..color = const Color(0xFFFFB84D).withValues(alpha: .08)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    }
  }

  @override
  bool shouldRepaint(covariant _ArenaPainter old) =>
    old.players != players || old.startedAt != startedAt ||
    old.seed != seed;
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({
    required this.winner,
    required this.survivors,
    required this.onExit,
    this.title,
    this.subtitle,
    this.onRetry,
  });

  final String? winner;
  final List<String> survivors;
  final VoidCallback onExit;
  final String? title;
  final String? subtitle;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final tied = winner == null && survivors.isNotEmpty;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(18, 8, 18, 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF3F3474), Color(0xFF25213E)]),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFFFD166).withValues(alpha: .4)),
      ),
      child: Column(children: [
        const Text('🏆', style: TextStyle(fontSize: 42)),
        Text(
          title ?? (winner != null ? '$winner KAZANDI!' : tied ? 'BERABERE!' : 'OYUN BİTTİ'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 7),
          Text(subtitle!, textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, height: 1.35)),
        ],
        if (tied) ...[
          const SizedBox(height: 6),
          Text('Hayatta kalanlar: ${survivors.join(', ')}', textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70)),
        ],
        const SizedBox(height: 12),
        if (onRetry != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.replay_rounded),
              label: const Text('Tekrar antrenman yap'),
            ),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: onExit,
            icon: const Icon(Icons.home_rounded),
            label: const Text('Ana ekrana dön'),
          ),
        ),
      ]),
    );
  }
}
