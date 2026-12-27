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
  _ArenaPainter({
    required this.players,
    required this.startedAt,
    required this.seed,
    required this.spriteSheet,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<_ArenaPlayer> players;
  final DateTime? startedAt;
  final int seed;
  final ui.Image? spriteSheet;

  static const int columns = 8, rows = 6;
  static const List<Color> _tileColors = [
    Color(0xFF4DBB9B), Color(0xFF3CA98E), Color(0xFF56C5A3),
    Color(0xFF379B83), Color(0xFF48B294), Color(0xFF42A78C),
  ];

  double get elapsed => startedAt == null ? 0 :
      math.max(0, DateTime.now().difference(startedAt!).inMilliseconds / 1000).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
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
    final base = _tileColors[(row * 3 + col * 2) % _tileColors.length];

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.shift(const Offset(0, 3)), const Radius.circular(8)),
      Paint()..color = const Color(0x66081924),
    );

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
    final atlas = spriteSheet;
    if (atlas != null) {
      final spriteIndex = player.colorIndex % 8;
      final source = Rect.fromLTWH(
        (spriteIndex % 4) * 64.0, (spriteIndex ~/ 4) * 64.0, 64, 64,
      );
      final destination = Rect.fromCenter(
        center: center,
        width: radius * 2.95,
        height: radius * (player.jumping ? 3.55 : 3.2),
      );
      canvas.drawImageRect(atlas, source, destination,
        Paint()..filterQuality = FilterQuality.medium);
    } else {
      _drawFallbackPlayer(canvas, center, radius, player);
    }

    if (player.damagedAt != null) {
      final flashAge = DateTime.now().difference(player.damagedAt!).inMilliseconds;
      if (flashAge >= 0 && flashAge < 520) {
        final alpha = (1 - flashAge / 520).clamp(0.0, 1.0).toDouble();
        canvas.drawCircle(point, radius * (1.5 + flashAge / 520),
          Paint()..color = const Color(0xFFFF596B).withValues(alpha: alpha * .55)
            ..style = PaintingStyle.stroke..strokeWidth = 3);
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

  void _drawFallbackPlayer(Canvas canvas, Offset center, double radius, _ArenaPlayer player) {
    final color = _arenaColors[player.colorIndex % _arenaColors.length];
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center + Offset(0, radius * .45),
          width: radius * 1.65, height: radius * 1.45),
        Radius.circular(radius * .65),
      ),
      Paint()..color = color,
    );
    canvas.drawCircle(center - Offset(0, radius * .35), radius * .72,
      Paint()..color = Color.lerp(color, Colors.white, .28)!);
    final eyes = Paint()..color = const Color(0xFF20243A);
    canvas.drawCircle(center + Offset(-radius * .25, -radius * .43), radius * .085, eyes);
    canvas.drawCircle(center + Offset(radius * .25, -radius * .43), radius * .085, eyes);
  }

  void _drawNameTag(Canvas canvas, String value, Offset center, Color color) {
    final painter = TextPainter(
      text: TextSpan(text: value.length > 12 ? '${value.substring(0, 11)}…' : value,
        style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900)),
      textDirection: TextDirection.ltr, maxLines: 1,
    )..layout(maxWidth: 82);
    final pill = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center + Offset(0, 1), width: painter.width + 13, height: 15),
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

  void _drawCornerDecor(Canvas canvas, Rect arena, double t) {
    final points = [
      arena.topLeft + const Offset(16, 14),
      arena.topRight + const Offset(-16, 14),
      arena.bottomLeft + const Offset(16, -14),
      arena.bottomRight + const Offset(-16, -14),
    ];
    for (final point in points) {
      canvas.drawCircle(point, 3.2, Paint()..color = const Color(0xFFFFD98B).withValues(alpha: .75));
      canvas.drawCircle(point, 6 + math.sin(t * 3).abs() * 1.2,
        Paint()..color = const Color(0xFFFFD98B).withValues(alpha: .13)
          ..style = PaintingStyle.stroke..strokeWidth = 1.4);
    }
  }

  @override
  bool shouldRepaint(covariant _ArenaPainter old) =>
    old.players != players || old.startedAt != startedAt ||
    old.seed != seed || old.spriteSheet != spriteSheet;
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
