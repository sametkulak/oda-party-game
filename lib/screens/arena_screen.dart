import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/oda_backend.dart';
import '../services/room_presence.dart';

const _arenaColors = <Color>[
  Color(0xFFFF6B6B), Color(0xFF50C8A8), Color(0xFFFFC857), Color(0xFF6CA6FF),
  Color(0xFFC18CFF), Color(0xFFFF8CC6), Color(0xFF8BD450), Color(0xFFFF995E),
];

class ArenaScreen extends StatefulWidget {
  const ArenaScreen({super.key, required this.roomId, required this.isHost});
  final String roomId;
  final bool isHost;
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
  ui.Image? _characterAtlas;
  late final AnimationController _ticker;
  late final RoomPresenceService _presence;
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
    _isHost = widget.isHost;
    _loadCharacterAtlas();
    _presence = RoomPresenceService(
      roomId: widget.roomId,
      initialIsHost: widget.isHost,
      onHostChanged: (v) { if (mounted) setState(() => _isHost = v); },
      onResumed: _load,
    );
    _ticker = AnimationController(vsync: this, duration: const Duration(seconds: 1))
      ..addListener(_onFrame)
      ..repeat();
    _hudTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) setState(() => _now = DateTime.now());
      _checkTimeout();
    });
    _load();
  }

  @override
  void dispose() {
    _presence.dispose();
    _hudTimer?.cancel();
    _refreshTimer?.cancel();
    _ticker.removeListener(_onFrame);
    _ticker.dispose();
    _focusNode.dispose();
    _characterAtlas?.dispose();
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

  Future<void> _loadCharacterAtlas() async {
    try {
      final data = await rootBundle.load('assets/arena/characters.webp');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _characterAtlas = frame.image);
    } catch (_) {
      // Keep the vector fallback if the sprite atlas cannot be loaded.
    }
  }

  Future<void> _load() async {
    if (_refreshBusy) return;
    _refreshBusy = true;
    try {
      final data = await OdaBackend.fetchArenaState(widget.roomId);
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
      _seed = (data['seed'] as num?)?.toInt() ?? (widget.roomId.hashCode & 0x7fffffff);
      _loading = false;
      _error = null;
      _channel ??= OdaBackend.watchArena(widget.roomId, _scheduleRefresh, _onPlayerMove);
      if (mounted) setState(() => _now = DateTime.now());
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Arena bilgileri alınamadı. Bağlantıyı yenile.'; });
    } finally {
      _refreshBusy = false;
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
    try {
      final result = await OdaBackend.eliminateArenaPlayer(
        roomId: widget.roomId, targetId: p.id, reason: reason,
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
    if (!_isHost || _phase != 'playing' || _finishing || _remaining > 0) return;
    _finishing = true;
    try {
      await OdaBackend.finishArenaGame(widget.roomId);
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
        appBar: AppBar(title: const Text('🏝️ ODA ARENA', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
          actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Yenile')]),
        body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
          final compact = constraints.maxWidth < 520;
          _arenaAspectRatio = (compact ? 1.18 : 1.42) * .87 / .89;
          return Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Row(children: [
              _HudPill(icon: Icons.timer_rounded, label: finished ? 'TAMAMLANDI' :
                '${(_remaining ~/ 60).toString().padLeft(2, '0')}:${(_remaining % 60).toString().padLeft(2, '0')}',
                color: const Color(0xFFFFC857)),
              const SizedBox(width: 8),
              _HudPill(icon: Icons.groups_rounded, label: '$_alive / ${_players.length}',
                color: const Color(0xFF68E0B2)),
              const SizedBox(width: 8),
              _LivesPill(lives: own?.lives ?? 3),
              const Spacer(),
              if (_isHost && !finished) const Text('OYUN YÖNETİCİSİ',
                style: TextStyle(fontSize: 9, letterSpacing: 1, color: Colors.white54, fontWeight: FontWeight.bold)),
            ])),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Center(
              child: AspectRatio(aspectRatio: compact ? 1.18 : 1.42,
                child: RepaintBoundary(child: CustomPaint(
                  painter: _ArenaPainter(players: _players.values.toList(), startedAt: _startedAt,
                    seed: _seed, spriteSheet: _characterAtlas, repaint: _ticker),
                  child: const SizedBox.expand(),
                )),
              ),
            ))),
            if (finished)
              _ResultPanel(winner: winner,
                survivors: _players.values.where((p) => !p.eliminated).map((p) => p.name).toList(),
                onExit: () async {
                  final navigator = Navigator.of(context);
                  await OdaBackend.leaveRoom(widget.roomId);
                  if (mounted) navigator.pop();
                })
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
  _ArenaPainter({required this.players, required this.startedAt, required this.seed,
    required this.spriteSheet, required Listenable repaint}) : super(repaint: repaint);
  final List<_ArenaPlayer> players;
  final DateTime? startedAt;
  final int seed;
  final ui.Image? spriteSheet;
  static const int columns = 8, rows = 6;

  double get elapsed => startedAt == null ? 0 :
      math.max(0, DateTime.now().difference(startedAt!).inMilliseconds / 1000).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(bounds, Paint()..shader = const LinearGradient(
      colors: [Color(0xFF162F52), Color(0xFF10213C), Color(0xFF201B3A)],
      begin: Alignment.topLeft, end: Alignment.bottomRight).createShader(bounds));
    final random = math.Random(seed);
    for (var i = 0; i < 34; i++) {
      canvas.drawCircle(Offset(random.nextDouble() * size.width, random.nextDouble() * size.height),
        1 + random.nextDouble() * 2, Paint()..color = Colors.white.withValues(alpha: .08));
    }

    final arena = Rect.fromLTWH(size.width * .065, size.height * .055, size.width * .87, size.height * .89);
    canvas.drawRRect(RRect.fromRectAndRadius(arena.shift(const Offset(0, 9)), const Radius.circular(24)),
      Paint()..color = const Color(0x99000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));
    canvas.drawRRect(RRect.fromRectAndRadius(arena, const Radius.circular(24)), Paint()..color = const Color(0xFF193F51));

    const gap = 4.0;
    final tileW = (arena.width - gap * (columns + 1)) / columns;
    final tileH = (arena.height - gap * (rows + 1)) / rows;
    final t = elapsed, cycle = t % 12, stage = (t ~/ 12).toInt();
    final danger = _dangerCells(stage);
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final index = row * columns + col;
        final rect = Rect.fromLTWH(arena.left + gap + col * (tileW + gap),
          arena.top + gap + row * (tileH + gap), tileW, tileH);
        final isDanger = danger.contains(index);
        final warning = cycle >= 7 && cycle < 9, active = cycle >= 9;
        final color = isDanger && (warning || active)
          ? (active ? const Color(0xFFB94345) : const Color(0xFF9B5B3D))
          : ((row + col).isEven ? const Color(0xFF3C9B83) : const Color(0xFF368A7A));
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(5)), Paint()..color = color);
        canvas.drawRRect(RRect.fromRectAndRadius(rect.deflate(2), const Radius.circular(4)),
          Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white.withValues(alpha: .09));
        if (isDanger && warning && (t * 5).floor().isEven) {
          canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(5)),
            Paint()..color = const Color(0xAAFFD166)..style = PaintingStyle.stroke..strokeWidth = 3);
        } else if (isDanger && active) {
          _drawCross(canvas, rect.center, math.min(tileW, tileH).toDouble() * .24);
        }
      }
    }

    final safeRadius = (.48 - .455 * (t / 112).clamp(0.0, 1.0).toDouble()) *
      math.min(arena.width, arena.height).toDouble();
    canvas.drawCircle(arena.center, safeRadius, Paint()..color = const Color(0xFF9EF3DB).withValues(alpha: .075));
    canvas.drawCircle(arena.center, safeRadius, Paint()..color = const Color(0xFFB9FFE9).withValues(alpha: .9)
      ..style = PaintingStyle.stroke..strokeWidth = 2.3);
    canvas.drawCircle(arena.center, safeRadius + 4, Paint()..color = const Color(0xFF6DE0C1).withValues(alpha: .18)
      ..style = PaintingStyle.stroke..strokeWidth = 5);

    for (final player in players) {
      _drawPlayer(canvas, arena, player, t, spriteSheet);
    }
  }

  Set<int> _dangerCells(int stage) {
    final random = math.Random(seed + stage * 7919);
    final result = <int>{};
    while (result.length < 4) { result.add(random.nextInt(columns * rows)); }
    return result;
  }

  void _drawCross(Canvas canvas, Offset center, double r) {
    final p = Paint()..color = const Color(0xFFFFD166)..strokeWidth = 2.5..strokeCap = StrokeCap.round;
    canvas.drawLine(center + Offset(-r, -r), center + Offset(r, r), p);
    canvas.drawLine(center + Offset(r, -r), center + Offset(-r, r), p);
  }

  void _drawPlayer(Canvas canvas, Rect arena, _ArenaPlayer player, double t, ui.Image? atlas) {
    final point = Offset(arena.left + player.x * arena.width, arena.top + player.y * arena.height);
    final bob = player.jumping ? -math.sin(t * 12 + player.colorIndex) * 7 - 8 :
      math.sin(t * 8 + player.colorIndex) * 2;
    final radius = math.min(arena.width / 24, arena.height / 16).toDouble();
    final color = _arenaColors[player.colorIndex % _arenaColors.length];
    canvas.drawOval(Rect.fromCenter(center: point + Offset(0, radius * .9 + (player.jumping ? 7 : 2)),
      width: radius * 2.1, height: radius * .55), Paint()..color = Colors.black.withValues(alpha: .28));
    final center = point + Offset(0, bob);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: center + Offset(0, radius * .45),
      width: radius * 1.65, height: radius * 1.45), Radius.circular(radius * .65)), Paint()..color = color);
    canvas.drawCircle(center - Offset(0, radius * .35), radius * .72,
      Paint()..color = Color.lerp(color, Colors.white, .28)!);
    final eyes = Paint()..color = const Color(0xFF20243A);
    canvas.drawCircle(center + Offset(-radius * .25, -radius * .43), radius * .085, eyes);
    canvas.drawCircle(center + Offset(radius * .25, -radius * .43), radius * .085, eyes);
    canvas.drawArc(Rect.fromCenter(center: center - Offset(0, radius * .2),
      width: radius * .36, height: radius * .24), .15, math.pi - .3, false,
      Paint()..color = const Color(0xFF20243A)..style = PaintingStyle.stroke..strokeWidth = 1.5);
    _label(canvas, player.eliminated ? '✕ ${player.name}' : player.name,
      point + Offset(0, radius * 1.6 + bob), player.eliminated ? const Color(0xFFFF9B9B) : Colors.white);
    if (player.eliminated) {
      canvas.drawCircle(point, radius * 1.5, Paint()..color = const Color(0x990E1424));
    }
  }

  void _label(Canvas canvas, String value, Offset center, Color color) {
    final painter = TextPainter(
      text: TextSpan(text: value.length > 12 ? '${value.substring(0, 11)}…' : value,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w900,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1))])),
      textDirection: TextDirection.ltr, maxLines: 1,
    )..layout(maxWidth: 78);
    painter.paint(canvas, center - Offset(painter.width / 2, 0));
  }

  @override
  bool shouldRepaint(covariant _ArenaPainter old) =>
    old.players != players || old.startedAt != startedAt || old.seed != seed || old.spriteSheet != spriteSheet;
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({required this.winner, required this.survivors, required this.onExit});
  final String? winner;
  final List<String> survivors;
  final VoidCallback onExit;
  @override
  Widget build(BuildContext context) {
    final tied = winner == null && survivors.isNotEmpty;
    return Container(width: double.infinity, margin: const EdgeInsets.fromLTRB(18, 8, 18, 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF3F3474), Color(0xFF25213E)]),
        borderRadius: BorderRadius.circular(22), border: Border.all(color: const Color(0xFFFFD166).withValues(alpha: .4))),
      child: Column(children: [
        const Text('🏆', style: TextStyle(fontSize: 42)),
        Text(winner != null ? '$winner KAZANDI!' : tied ? 'BERABERE!' : 'OYUN BİTTİ',
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        if (tied) ...[
          const SizedBox(height: 6),
          Text('Hayatta kalanlar: ${survivors.join(', ')}', textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70)),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: onExit, icon: const Icon(Icons.home_rounded), label: const Text('Ana ekrana dön')),
      ]),
    );
  }
}
