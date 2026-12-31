import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/oda_backend.dart';
import '../services/room_presence.dart';
import '../services/room_session_store.dart';

class PictionaryScreen extends StatefulWidget {
  const PictionaryScreen({super.key, required this.roomId, required this.isHost});
  final String roomId;
  final bool isHost;

  @override
  State<PictionaryScreen> createState() => _PictionaryScreenState();
}

class _PictionaryScreenState extends State<PictionaryScreen> {
  Map<String, dynamic>? _state;
  RealtimeChannel? _channel;
  Timer? _ticker;
  Timer? _syncTimer;
  late final RoomPresenceService _presence;
  final _guessController = TextEditingController();
  bool _loading = true;
  bool _fetching = false;
  bool _busy = false;
  bool _isHost = false;
  int _remaining = 60;
  String _selectedColor = '#171329';
  double _strokeWidth = 5;
  bool _eraser = false;
  bool _autoFinishTriggered = false;
  bool _isDrawing = false;
  int? _activePointer;
  int? _lastTurnNumber;
  List<Offset> _draft = const [];
  int _draftStrokeId = 0;
  Map<String, dynamic>? _remoteDraft;
  final List<Map<String, dynamic>> _completedRemoteDrafts = [];
  DateTime _lastPreviewAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _error;

  static const _palette = <String>[
    '#171329', '#E53935', '#1E88E5', '#43A047',
    '#FDD835', '#FB8C00', '#8E24AA', '#FFFFFF',
  ];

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
    _channel = OdaBackend.watchPictionary(
      widget.roomId,
      _load,
      onStrokePreview: _onStrokePreview,
      onStrokeEnd: _onStrokeEnd,
    );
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
    _guessController.dispose();
    if (_channel != null) OdaBackend.leaveChannel(_channel!);
    super.dispose();
  }

  Future<void> _load({int? clearDraftStrokeId}) async {
    if (_fetching) return;
    _fetching = true;
    try {
      final value = await OdaBackend.fetchPictionaryState(widget.roomId);
      if (!mounted) return;
      if (value['phase'] == 'finished') await RoomSessionStore.clear();
      final turnNumber = value['turn_number'] as int?;
      if (turnNumber != _lastTurnNumber) {
        _lastTurnNumber = turnNumber;
        _autoFinishTriggered = false;
        _activePointer = null;
        _isDrawing = false;
        _draft = const [];
        _draftStrokeId++;
        _remoteDraft = null;
        _completedRemoteDrafts.clear();
        _remaining = 60;
      }
      setState(() {
        _state = value;
        _loading = false;
        _error = null;
        if (clearDraftStrokeId != null && _draftStrokeId == clearDraftStrokeId) {
          _draft = const [];
        }
      });
      _tick();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Oyun bilgileri alınamadı. Bağlantıyı kontrol edip yeniden dene.';
      });
    } finally {
      _fetching = false;
    }
  }

  void _tick() {
    final raw = _state?['turn_ends_at'] as String?;
    DateTime? end = raw == null ? null : DateTime.tryParse(raw);
    if (end == null) {
      final startedRaw = _state?['turn_started_at'] as String?;
      final started = startedRaw == null ? null : DateTime.tryParse(startedRaw);
      if (started != null) end = started.add(const Duration(seconds: 60));
    }
    if (end == null) return;
    final left = end.difference(DateTime.now().toUtc()).inSeconds.ceil().clamp(0, 60).toInt();
    if (mounted && left != _remaining) setState(() => _remaining = left);
    if (left == 0 && _state?['phase'] == 'playing' && !_busy && !_autoFinishTriggered) {
      _autoFinishTriggered = true;
      unawaited(_finishTurn());
    }
  }

  Future<void> _finishTurn() async {
    if (_busy || _state?['phase'] != 'playing') return;
    setState(() => _busy = true);
    try {
      final expectedTurn = _state?['turn_number'] as int?;
      if (expectedTurn == null) return;
      await OdaBackend.finishPictionaryTurn(
        widget.roomId,
        expectedTurnNumber: expectedTurn,
      );
      await _load();
    } catch (error) {
      final message = error.toString();
      if (message.contains('game_not_playing')) {
        await _load();
      } else if (message.contains('turn_not_finished')) {
        // Client and database clocks can differ by a fraction of a second.
        // Refresh the authoritative deadline, then allow one clean retry.
        await Future<void>.delayed(const Duration(milliseconds: 900));
        await _load();
        _autoFinishTriggered = false;
      } else {
        _autoFinishTriggered = false;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Tur geçişi tekrar denenecek.')),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onStrokePreview(Map<String, dynamic> payload) {
    if (!mounted || payload['user_id'] == _state?['my_user_id']) return;
    if (payload['turn_number'] != _state?['turn_number']) return;
    final points = payload['points'];
    if (points is! List || points.isEmpty) return;
    setState(() => _remoteDraft = payload);
  }

  void _onStrokeEnd(Map<String, dynamic> payload) {
    if (!mounted || payload['user_id'] == _state?['my_user_id']) return;
    if (payload['turn_number'] != _state?['turn_number']) return;
    final completed = _remoteDraft;
    if (completed == null || completed['user_id'] != payload['user_id']) return;
    setState(() {
      _completedRemoteDrafts.add(completed);
      _remoteDraft = null;
    });
    unawaited(_refreshAfterRemoteStroke(completed));
  }

  Future<void> _refreshAfterRemoteStroke(Map<String, dynamic> completed) async {
    while (mounted && _fetching) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    setState(() => _completedRemoteDrafts.remove(completed));
  }

  void _broadcastDraftPreview() {
    final channel = _channel;
    final size = _canvasSize;
    final state = _state;
    if (channel == null || size == null || state == null ||
        size.width <= 0 || size.height <= 0 || _draft.isEmpty) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastPreviewAt).inMilliseconds < 45) return;
    _lastPreviewAt = now;
    final points = _draft.map((point) => <String, double>{
      'x': (point.dx / size.width).clamp(0.0, 1.0).toDouble(),
      'y': (point.dy / size.height).clamp(0.0, 1.0).toDouble(),
    }).toList();
    unawaited(OdaBackend.broadcastPictionaryPreview(
      channel: channel,
      turnNumber: state['turn_number'] as int,
      userId: state['my_user_id'] as String,
      points: points,
      color: _eraser ? '#FFFFFF' : _selectedColor,
      width: _strokeWidth,
    ));
  }

  Future<void> _saveDraft() async {
    if (_draft.isEmpty) return;
    final size = _canvasSize;
    if (size == null || size.width <= 0 || size.height <= 0) return;
    final points = _draft.map((point) => <String, double>{
      'x': (point.dx / size.width).clamp(0.0, 1.0).toDouble(),
      'y': (point.dy / size.height).clamp(0.0, 1.0).toDouble(),
    }).toList();
    final color = _eraser ? '#FFFFFF' : _selectedColor;
    final eraser = _eraser;
    final strokeId = _draftStrokeId;
    final turnNumber = _state?['turn_number'] as int?;
    final userId = _state?['my_user_id'] as String?;
    // Keep the local preview visible while the stroke is being persisted.
    // Clear it in the same state update that installs the saved strokes.
    try {
      await OdaBackend.savePictionaryStroke(
        roomId: widget.roomId,
        points: points,
        color: color,
        width: _strokeWidth,
        isEraser: eraser,
      );
      if (_channel != null && turnNumber != null && userId != null) {
        await OdaBackend.broadcastPictionaryStrokeEnd(_channel!, userId, turnNumber);
      }
      await _load(clearDraftStrokeId: strokeId);
    } catch (error) {
      if (_channel != null && turnNumber != null && userId != null) {
        await OdaBackend.broadcastPictionaryStrokeEnd(_channel!, userId, turnNumber);
      }
      if (!mounted) return;
      // The draft was never removed, so it remains visible for a retry.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Çizgi kaydedilemedi. Tekrar dene.')),
      );
    }
  }

  Size? _canvasSize;

  Future<void> _sendGuess() async {
    final guess = _guessController.text.trim();
    if (guess.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await OdaBackend.submitPictionaryGuess(
        roomId: widget.roomId,
        guess: guess,
      );
      _guessController.clear();
      if (!mounted) return;
      if (result['correct'] == true) {
        final points = result['points'] ?? 0;
        final everyoneGuessed = result['all_guessed'] == true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              everyoneGuessed
                  ? 'Herkes doğru bildi! Sıra değişti 🎉'
                  : 'Doğru bildin! +$points puan 🎉',
            ),
          ),
        );
        // The server advances the shared turn in the same transaction as
        // the final correct guess. No second client-side RPC is needed.
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Henüz değil, tekrar dene!')),
        );
      }
      await _load();
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().contains('already_guessed')
          ? 'Bu turda zaten doğru bildin.'
          : error.toString().contains('drawer_cannot_guess')
              ? 'Çizen oyuncu tahmin gönderemez.'
              : error.toString().contains('guess_rate_limited')
                  ? 'Biraz yavaş, tahminler arasında kısa bir bekleme var.'
                  : 'Tahmin gönderilemedi.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _canvasAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Çizim işlemi yapılamadı.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Color _color(String value) {
    final hex = value.replaceFirst('#', '');
    return Color(int.parse('FF$hex', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_state == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('🎨 Çiz Bakalım')),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error ?? 'Oyun yüklenemedi.'),
          FilledButton(onPressed: _load, child: const Text('Yeniden dene')),
        ])),
      );
    }

    final data = _state!;
    final me = data['my_user_id'] as String? ?? '';
    final drawerId = data['current_drawer_id'] as String? ?? '';
    final isDrawer = me == drawerId;
    final finished = data['phase'] == 'finished';
    final players = List<Map<String, dynamic>>.from(data['players'] as List? ?? const []);
    final scores = List<Map<String, dynamic>>.from(data['scores'] as List? ?? const []);
    final strokes = List<Map<String, dynamic>>.from(data['strokes'] as List? ?? const []);
    final guesses = List<Map<String, dynamic>>.from(data['guesses'] as List? ?? const []);
    final drawerMatches = players.where((p) => p['user_id'] == drawerId);
    final drawerName = drawerMatches.isEmpty ? 'Oyuncu' : drawerMatches.first['display_name'] as String? ?? 'Oyuncu';
    final word = data['my_word'] as String?;
    final guessedIds = List<String>.from(data['guessed_user_ids'] as List? ?? const []);
    final winner = scores.isEmpty ? null : scores.first;

    return Scaffold(
      appBar: AppBar(
        title: const Text('🎨 Çiz Bakalım'),
        actions: [
          if (_isHost) const Padding(padding: EdgeInsets.only(top: 17), child: Text('HOST', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFB7A5FF)))),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Text('$_remaining sn', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          physics: _isDrawing ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.all(14),
          children: [
            Row(
              children: [
                Expanded(child: Text('Tur ${data['turn_number']} / ${data['max_turns']}',
                  style: const TextStyle(fontWeight: FontWeight.bold))),
                Text(isDrawer ? 'SEN ÇİZİYORSUN' : '$drawerName çiziyor',
                  style: const TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 8),
            if (isDrawer && word != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFF352A58), borderRadius: BorderRadius.circular(14)),
                child: Text('Kelimen: $word', textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
              )
            else if (!finished)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFF292440), borderRadius: BorderRadius.circular(14)),
                child: Text('Çizimi tahmin et!  •  Doğru bilen: ${guessedIds.length}/${math.max(0, players.length - 1)}',
                  textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio: 1.15,
              child: LayoutBuilder(builder: (context, constraints) {
                _canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
                return ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: Colors.white,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: isDrawer && !finished ? (event) {
                        if (_activePointer != null) return;
                        _activePointer = event.pointer;
                        setState(() {
                          _isDrawing = true;
                          _draftStrokeId++;
                          _draft = [event.localPosition];
                        });
                        _broadcastDraftPreview();
                      } : null,
                      onPointerMove: isDrawer && !finished ? (event) {
                        if (_activePointer != event.pointer) return;
                        setState(() => _draft = [..._draft, event.localPosition]);
                        _broadcastDraftPreview();
                      } : null,
                      onPointerUp: isDrawer && !finished ? (event) {
                        if (_activePointer != event.pointer) return;
                        _activePointer = null;
                        setState(() => _isDrawing = false);
                        unawaited(_saveDraft());
                      } : null,
                      onPointerCancel: isDrawer && !finished ? (event) {
                        if (_activePointer != event.pointer) return;
                        _activePointer = null;
                        setState(() {
                          _isDrawing = false;
                          _draft = const [];
                        });
                      } : null,
                      child: CustomPaint(
                        painter: _PictionaryPainter(
                          strokes: strokes,
                          remoteDraft: _remoteDraft,
                          completedRemoteDrafts: _completedRemoteDrafts,
                          draft: _draft,
                          draftColor: _eraser ? Colors.white : _color(_selectedColor),
                          draftWidth: _strokeWidth,
                          colorParser: _color,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                );
              }),
            ),
            if (isDrawer && !finished) ...[
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: _palette.map((value) => InkWell(
                  onTap: () => setState(() { _selectedColor = value; _eraser = false; }),
                  child: Container(
                    width: 30, height: 30,
                    decoration: BoxDecoration(
                      color: _color(value),
                      shape: BoxShape.circle,
                      border: Border.all(color: _selectedColor == value && !_eraser ? Colors.deepPurpleAccent : Colors.grey, width: 2),
                    ),
                  ),
                )).toList(),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(onPressed: () => setState(() => _eraser = !_eraser),
                    icon: Icon(Icons.auto_fix_high, color: _eraser ? Colors.amber : null), tooltip: 'Silgi'),
                  Expanded(child: Slider(
                    value: _strokeWidth, min: 2, max: 16,
                    onChanged: (value) => setState(() => _strokeWidth = value),
                  )),
                  IconButton(onPressed: () => _canvasAction(() => OdaBackend.undoPictionaryStroke(widget.roomId)),
                    icon: const Icon(Icons.undo), tooltip: 'Geri al'),
                  IconButton(onPressed: () => _canvasAction(() => OdaBackend.clearPictionaryCanvas(widget.roomId)),
                    icon: const Icon(Icons.delete_outline), tooltip: 'Temizle'),
                ],
              ),
            ] else if (!finished) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _guessController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendGuess(),
                      decoration: const InputDecoration(
                        hintText: 'Tahminini yaz...',
                        isDense: true,
                        prefixIcon: Icon(Icons.lightbulb_outline),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _busy ? null : _sendGuess, child: const Icon(Icons.send)),
                ],
              ),
            ],
            const SizedBox(height: 14),
            const Text('PUAN DURUMU', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 6),
            ...scores.map((item) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(item['display_name'] as String? ?? 'Oyuncu'),
              trailing: Text('${item['score'] ?? 0} puan', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFB7A5FF))),
            )),
            if (guesses.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('TAHMİNLER', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
              ...guesses.map((item) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text(item['display_name'] as String? ?? 'Oyuncu')),
                  Text(item['is_correct'] == true ? 'Doğru' : 'Tahmin gönderdi',
                    style: TextStyle(color: item['is_correct'] == true ? Colors.greenAccent : Colors.white54)),
                ]),
              )),
            ],
            if (finished) ...[
              const SizedBox(height: 20),
              const Icon(Icons.emoji_events, size: 54, color: Color(0xFFFFD166)),
              const Text('OYUN TAMAMLANDI', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              if (winner != null) Text('Kazanan: ${winner['display_name']}',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () async {
                  final navigator = Navigator.of(context);
                  await RoomSessionStore.clear();
                  if (!mounted) return;
                  navigator.popUntil((route) => route.isFirst);
                },
                icon: const Icon(Icons.home),
                label: const Text('Ana sayfaya dön'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PictionaryPainter extends CustomPainter {
  _PictionaryPainter({
    required this.strokes,
    required this.remoteDraft,
    required this.completedRemoteDrafts,
    required this.draft,
    required this.draftColor,
    required this.draftWidth,
    required this.colorParser,
  });

  final List<Map<String, dynamic>> strokes;
  final Map<String, dynamic>? remoteDraft;
  final List<Map<String, dynamic>> completedRemoteDrafts;
  final List<Offset> draft;
  final Color draftColor;
  final double draftWidth;
  final Color Function(String) colorParser;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      final raw = List<Map<String, dynamic>>.from(stroke['points'] as List? ?? const []);
      final points = raw.map((point) => Offset(
        (point['x'] as num).toDouble() * size.width,
        (point['y'] as num).toDouble() * size.height,
      )).toList();
      _draw(canvas, points,
        colorParser(stroke['color'] as String? ?? '#171329'),
        (stroke['stroke_width'] as num? ?? 5).toDouble());
    }
    for (final remote in completedRemoteDrafts) {
      _drawRemote(canvas, size, remote);
    }
    final remote = remoteDraft;
    if (remote != null) _drawRemote(canvas, size, remote);
    _draw(canvas, draft, draftColor, draftWidth);
  }

  void _drawRemote(Canvas canvas, Size size, Map<String, dynamic> remote) {
    final raw = List<Map<String, dynamic>>.from(remote['points'] as List);
    final remotePoints = raw.map((point) => Offset(
      (point['x'] as num).toDouble() * size.width,
      (point['y'] as num).toDouble() * size.height,
    )).toList();
    _draw(
      canvas,
      remotePoints,
      colorParser(remote['color'] as String? ?? '#171329'),
      (remote['width'] as num? ?? 5).toDouble(),
    );
  }

  void _draw(Canvas canvas, List<Offset> points, Color color, double width) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (points.length == 1) {
      canvas.drawCircle(points.first, width / 2, Paint()..color = color);
      return;
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _PictionaryPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.remoteDraft != remoteDraft ||
      oldDelegate.completedRemoteDrafts != completedRemoteDrafts ||
      oldDelegate.draft != draft ||
      oldDelegate.draftColor != draftColor ||
      oldDelegate.draftWidth != draftWidth;
}
