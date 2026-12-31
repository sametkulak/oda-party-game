import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'services/oda_backend.dart';
import 'services/room_presence.dart';
import 'services/room_session_store.dart';
import 'screens/charades_screen.dart';
import 'screens/pictionary_screen.dart';
import 'screens/arena_screen.dart';
import 'screens/tombala_screen.dart';
import 'utils/room_code.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (OdaBackend.isConfigured) {
    try {
      await OdaBackend.initialize();
    } catch (_) {
      // Keep the app usable in preview mode if backend setup is incomplete.
    }
  }
  runApp(const OdaApp());
}

class OdaApp extends StatelessWidget {
  const OdaApp({super.key});

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF171329);
    return MaterialApp(
      title: 'SAKU',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF7657E8),
          brightness: Brightness.dark,
          surface: const Color(0xFF211D38),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF292440),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

const games = <String, String>{
  'Hızlı Quiz': 'quick_quiz',
  'Gizli Kimlik': 'undercover',
  'Anlat Bakalım': 'charades',
  'Çiz Bakalım': 'pictionary',
  'SAKU Arena': 'arena',
  'Tombala': 'tombala',
};

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _nameController = TextEditingController();
  final _codeController = TextEditingController();
  String _playerName = '';
  String _selectedGame = 'Hızlı Quiz';
  int _playerLimit = 8;
  int _pictionaryRounds = 1;
  bool _busy = false;
  bool _restoringRoom = false;

  bool get _online => OdaBackend.initialized;

  @override
  void initState() {
    super.initState();
    if (_online) {
      _restoringRoom = true;
      unawaited(_restoreLastRoom());
    }
  }

  Future<void> _restoreLastRoom() async {
    try {
      final saved = await RoomSessionStore.load();
      if (saved == null) return;
      await OdaBackend.ensureSignedIn();
      final room = await OdaBackend.fetchRoom(saved.roomId);

      // A finished room is a completed session, not a room to resume after refresh.
      // Clear the saved pointer so the home screen does not reopen the result screen.
      if (room.status == 'finished') {
        await RoomSessionStore.clear();
        return;
      }

      await OdaBackend.heartbeatRoom(room.id);
      if (!mounted) return;
      _playerName = saved.playerName;
      await _openLobby(roomId: room.id);
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST116') await RoomSessionStore.clear();
    } catch (_) {
      // Keep the saved room pointer if the network is temporarily unavailable.
    } finally {
      if (mounted) setState(() => _restoringRoom = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _createRoom() async {
    _nameController.text = _playerName;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF211D38),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            24, 24, 24, MediaQuery.of(sheetContext).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Yeni oda oluştur', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('Arkadaşlarını davet et ve oyunu başlat.'),
              const SizedBox(height: 20),
              TextField(
                controller: _nameController,
                maxLength: 16,
                decoration: const InputDecoration(labelText: 'Oyuncu adın', prefixIcon: Icon(Icons.person_outline)),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _selectedGame,
                decoration: const InputDecoration(labelText: 'Oyun'),
                items: const [
                  DropdownMenuItem(value: 'Hızlı Quiz', child: Text('🧠  Hızlı Quiz')),
                  DropdownMenuItem(value: 'Gizli Kimlik', child: Text('🕵️  Gizli Kimlik')),
                  DropdownMenuItem(value: 'Anlat Bakalım', child: Text('🎭  Anlat Bakalım')),
                  DropdownMenuItem(value: 'Çiz Bakalım', child: Text('🎨  Çiz Bakalım')),
                  DropdownMenuItem(value: 'SAKU Arena', child: Text('🏝️  SAKU Arena')),
                  DropdownMenuItem(value: 'Tombala', child: Text('🎱  Tombala')),
                ],
                onChanged: (value) => setSheetState(() {
                  _selectedGame = value ?? 'Hızlı Quiz';
                  if ((_selectedGame == 'Çiz Bakalım' || _selectedGame == 'SAKU Arena') && _playerLimit > 8) _playerLimit = 8;
                  if (_selectedGame != 'Çiz Bakalım') _pictionaryRounds = 1;
                }),
              ),
              if (_selectedGame == 'Çiz Bakalım') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _pictionaryRounds,
                  decoration: const InputDecoration(
                    labelText: 'Oyuncu başına tur sayısı',
                    prefixIcon: Icon(Icons.repeat_rounded),
                  ),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('1 tur')),
                    DropdownMenuItem(value: 2, child: Text('2 tur')),
                    DropdownMenuItem(value: 3, child: Text('3 tur')),
                    DropdownMenuItem(value: 4, child: Text('4 tur')),
                    DropdownMenuItem(value: 5, child: Text('5 tur')),
                  ],
                  onChanged: (value) => setSheetState(() => _pictionaryRounds = value ?? 1),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(child: Text('Oyuncu sınırı')),
                  IconButton(onPressed: _playerLimit > 2 ? () => setSheetState(() => _playerLimit--) : null, icon: const Icon(Icons.remove_circle_outline)),
                  Text('$_playerLimit', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  IconButton(onPressed: _playerLimit < ((_selectedGame == 'Çiz Bakalım' || _selectedGame == 'SAKU Arena') ? 8 : 20) ? () => setSheetState(() => _playerLimit++) : null, icon: const Icon(Icons.add_circle_outline)),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : () async {
                    final name = _nameController.text.trim();
                    if (name.isEmpty) {
                      _message('Oyuncu adını yazmalısın.');
                      return;
                    }
                    setSheetState(() {});
                    setState(() => _busy = true);
                    try {
                      String? roomId;
                      String? demoCode;
                      if (_online) {
                        roomId = await OdaBackend.createRoom(
                          playerName: name,
                          gameKey: games[_selectedGame]!,
                          maxPlayers: _playerLimit,
                          pictionaryRounds: _pictionaryRounds,
                        );
                      } else {
                        demoCode = 'DEMO42';
                      }
                      if (!mounted || !sheetContext.mounted) return;
                      _playerName = name;
                      Navigator.pop(sheetContext);
                      await _openLobby(roomId: roomId, demoCode: demoCode);
                    } catch (error) {
                      _message(_friendlyError(error));
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(_busy ? 'Oda hazırlanıyor...' : 'Odayı oluştur'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startArenaPractice() async {
    _nameController.text = _playerName;
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Arena antrenmanı'),
        content: TextField(
          controller: _nameController,
          autofocus: true,
          maxLength: 16,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Oyuncu adın',
            prefixIcon: Icon(Icons.person_outline),
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Vazgeç'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, _nameController.text.trim()),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Antrenmana gir'),
          ),
        ],
      ),
    );
    if (!mounted || name == null) return;
    if (name.trim().isEmpty) {
      _message('Oyuncu adını yazmalısın.');
      return;
    }
    _playerName = name.trim();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ArenaScreen.practice(playerName: _playerName),
    ));
  }

  Future<void> _joinRoom() async {
    _nameController.text = _playerName;
    _codeController.clear();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF211D38),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(24, 24, 24, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Odaya katıl', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Arkadaşının paylaştığı 6 karakterli kodu gir.'),
            const SizedBox(height: 20),
            TextField(controller: _nameController, maxLength: 16, decoration: const InputDecoration(labelText: 'Oyuncu adın', prefixIcon: Icon(Icons.person_outline))),
            TextField(
              controller: _codeController,
              maxLength: 6,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Oda kodu', prefixIcon: Icon(Icons.tag)),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final scanned = await Navigator.of(sheetContext).push<String>(
                    MaterialPageRoute(builder: (_) => const QrScannerScreen()),
                  );
                  if (scanned != null && sheetContext.mounted) {
                    _codeController.text = scanned;
                  }
                },
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('QR kodunu kamerayla tara'),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () async {
                  final name = _nameController.text.trim();
                  final code = _codeController.text.trim().toUpperCase();
                  if (name.isEmpty || code.length != 6) {
                    _message('Oyuncu adını ve 6 karakterli oda kodunu kontrol et.');
                    return;
                  }
                  if (!_online) {
                    _message('Gerçek odalara katılmak için Supabase bağlantısı henüz yapılandırılmadı.');
                    return;
                  }
                  Navigator.pop(sheetContext);
                  setState(() => _busy = true);
                  try {
                    final roomId = await OdaBackend.joinRoom(playerName: name, code: code);
                    if (!mounted) return;
                    _playerName = name;
                    await _openLobby(roomId: roomId);
                  } catch (error) {
                    _message(_friendlyError(error));
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
                child: const Padding(padding: EdgeInsets.all(14), child: Text('Katıl')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _friendlyError(Object error) {
    final raw = error.toString();
    if (raw.contains('room_not_found_or_closed')) return 'Bu oda bulunamadı veya artık katılıma açık değil.';
    if (raw.contains('room_is_full')) return 'Oda dolu. Başka bir odaya katıl.';
    if (raw.contains('need_two_players')) return 'Oyunu başlatmak için en az 2 oyuncu gerekli.';
    if (raw.contains('host_only')) return 'Oyunu yalnızca oda sahibi başlatabilir.';
    if (raw.contains('invalid_game')) return 'Bu oyun henüz oda oluşturma sistemine eklenmemiş.';
    if (error is TimeoutException) return 'Sunucu yanıt vermedi. İnternet bağlantısını kontrol edip tekrar dene.';
    if (raw.contains('Anonymous sign-ins are disabled')) return 'Supabase panelinden Anonymous Sign-ins özelliğini açmalısın.';
    return 'İşlem tamamlanamadı. Bağlantıyı kontrol edip tekrar dene.';
  }

  Future<void> _openLobby({String? roomId, String? demoCode}) async {
    if (roomId != null) {
      await RoomSessionStore.save(roomId: roomId, playerName: _playerName);
    }
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => LobbyScreen(
        playerName: _playerName,
        roomId: roomId,
        demoCode: demoCode,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 32),
          children: [
            Row(
              children: [
                Container(
                  width: 86,
                  height: 86,
                  decoration: BoxDecoration(
                    color: const Color(0xFF171329),
                    borderRadius: BorderRadius.circular(21),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x668B5CF6),
                        blurRadius: 20,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.all(3),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset(
                      'assets/brand/saku_icon.webp',
                      width: 80,
                      height: 80,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                const Text('SAKU', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 2.4)),
                const Spacer(),
                Icon(_online ? Icons.wifi : Icons.wifi_off, color: _online ? const Color(0xFF67D6A3) : Colors.orangeAccent, size: 18),
                const SizedBox(width: 6),
                Text(_online ? 'Çevrimiçi' : 'Önizleme', style: TextStyle(color: _online ? const Color(0xFF67D6A3) : Colors.orangeAccent, fontSize: 12)),
              ],
            ),
            if (_restoringRoom) ...[
              const SizedBox(height: 18),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              const Text('Önceki oyun odan geri yükleniyor...', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
            ],
            const SizedBox(height: 34),
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3D2D75), Color(0xFF24203D)]),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Colors.white.withValues(alpha: .08)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Oyun başlasın! 🎉', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text('Arkadaşlarını topla. Aynı odada, farklı telefonlarda birlikte oyna.', style: TextStyle(color: Colors.white.withValues(alpha: .72), height: 1.45)),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy || _restoringRoom ? null : _createRoom,
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text('Yeni oda oluştur'),
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 17), backgroundColor: const Color(0xFF8061F0), foregroundColor: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy || _restoringRoom ? null : _joinRoom,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Oda koduyla katıl'),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16), foregroundColor: Colors.white, side: BorderSide(color: Colors.white.withValues(alpha: .22))),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 30),
            const Text('Oyun koleksiyonu', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 14),
            _GameTile(icon: '🧠', title: 'Hızlı Quiz', subtitle: 'Bilgini ve hızını göster', color: const Color(0xFF5543A5), onTap: () { setState(() => _selectedGame = 'Hızlı Quiz'); _createRoom(); }),
            _GameTile(icon: '🕵️', title: 'Gizli Kimlik', subtitle: 'Aranızdaki gizli kişiyi bul', color: const Color(0xFF315D72), onTap: () { setState(() => _selectedGame = 'Gizli Kimlik'); _createRoom(); }),
            _GameTile(icon: '🎭', title: 'Anlat Bakalım', subtitle: 'Takımın kelimeyi tahmin etsin', color: const Color(0xFF81513F), onTap: () { setState(() => _selectedGame = 'Anlat Bakalım'); _createRoom(); }),
            _GameTile(icon: '🎨', title: 'Çiz Bakalım', subtitle: 'Çiz, tahmin et ve puanları topla', color: const Color(0xFF386B8A), onTap: () { setState(() => _selectedGame = 'Çiz Bakalım'); _createRoom(); }),
            _GameTile(icon: '🏝️', title: 'SAKU Arena', subtitle: 'Herkes kaçsın, son kalan kazansın!', color: const Color(0xFF287C79), onTap: () { setState(() => _selectedGame = 'SAKU Arena'); _createRoom(); }),
            _GameTile(icon: '🎱', title: 'Tombala', subtitle: 'Birinci çinko, ikinci çinko ve tombala!', color: const Color(0xFF8B5B36), onTap: () { setState(() => _selectedGame = 'Tombala'); _createRoom(); }),
            _GameTile(icon: '🎯', title: 'Arena Antrenmanı', subtitle: 'Tek başına gir, hareketleri ve tuzakları dene', color: const Color(0xFF9B633D), onTap: _startArenaPractice),
            const SizedBox(height: 24),
            Center(child: Text('1–20 oyuncu  •  Tarayıcıda oyna', style: TextStyle(color: Colors.white.withValues(alpha: .45), fontSize: 12))),
            if (!_online) ...[
              const SizedBox(height: 12),
              const Text('Sunucu bağlantısı bekleniyor. Supabase bilgileri eklenince gerçek odalar açılacak.', textAlign: TextAlign.center, style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }
}

class _GameTile extends StatelessWidget {
  const _GameTile({required this.icon, required this.title, required this.subtitle, required this.color, required this.onTap});
  final String icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(18)),
          child: Row(
            children: [
              Container(width: 48, height: 48, alignment: Alignment.center, decoration: BoxDecoration(color: color.withValues(alpha: .25), borderRadius: BorderRadius.circular(14)), child: Text(icon, style: const TextStyle(fontSize: 25))),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)), const SizedBox(height: 3), Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 12))])),
              const Icon(Icons.chevron_right, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}

class LobbyScreen extends StatefulWidget {
  const LobbyScreen({super.key, required this.playerName, this.roomId, this.demoCode});
  final String playerName;
  final String? roomId;
  final String? demoCode;

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> with WidgetsBindingObserver {
  OdaRoom? _room;
  RealtimeChannel? _channel;
  bool _loading = true;
  bool _starting = false;
  String? _error;
  Timer? _presenceTimer;
  bool _presenceBusy = false;
  final String _charadesDifficulty = 'easy';

  bool get _demo => widget.roomId == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_demo) {
      _loadRoom();
      _sendHeartbeat();
    } else {
      _loading = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_demo) _sendHeartbeat();
  }

  void _syncPresenceTimer(String status) {
    if (status == 'waiting') {
      _presenceTimer ??= Timer.periodic(
        const Duration(seconds: 15),
        (_) => _sendHeartbeat(),
      );
    } else {
      _presenceTimer?.cancel();
      _presenceTimer = null;
    }
  }

  Future<void> _sendHeartbeat() async {
    if (_demo || _presenceBusy) return;
    _presenceBusy = true;
    try {
      await OdaBackend.heartbeatRoom(widget.roomId!);
    } catch (_) {
      // A later heartbeat or app-resume event retries after temporary network loss.
    } finally {
      _presenceBusy = false;
    }
  }

  Future<void> _leaveRoom() async {
    if (!_demo) {
      try {
        await OdaBackend.leaveRoom(widget.roomId!);
      } catch (_) {
        // If offline, the server-side heartbeat timeout will mark this player disconnected.
      }
    }
    await RoomSessionStore.clear();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _loadRoom() async {
    try {
      final room = await OdaBackend.fetchRoom(widget.roomId!);
      if (!mounted) return;
      setState(() { _room = room; _loading = false; _error = null; });
      _syncPresenceTimer(room.status);
      _channel ??= OdaBackend.watchRoom(widget.roomId!, () => _refreshRoom());
    } catch (error) {
      if (!mounted) return;
      final details = error is PostgrestException
          ? 'Kod: ${error.code ?? '-'} | ${error.message}'
          : error.toString();
      setState(() {
        _loading = false;
        _error = 'Oda bilgileri alınamadı. $details';
      });
    }
  }

  Future<void> _refreshRoom() async {
    try {
      final room = await OdaBackend.fetchRoom(widget.roomId!);
      if (mounted) {
        setState(() => _room = room);
        _syncPresenceTimer(room.status);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _presenceTimer?.cancel();
    final channel = _channel;
    if (channel != null) {
      OdaBackend.leaveChannel(channel);
    }
    super.dispose();
  }

  Future<void> _startGame() async {
    if (_demo || _room == null) return;
    setState(() => _starting = true);
    try {
      await OdaBackend.startRoom(widget.roomId!, gameKey: _room?.gameKey, charadesDifficulty: _charadesDifficulty);
      await _refreshRoom();
    } catch (error) {
      final message = error.toString().contains('need_three_players')
          ? 'Gizli Kimlik için en az 3 oyuncu gerekli.'
          : error.toString().contains('need_two_players')
              ? 'Oyunu başlatmak için en az 2 oyuncu gerekli.'
              : 'Oyun başlatılamadı. Yalnızca oda sahibi başlatabilir.';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _room?.code ?? widget.demoCode ?? '------';
    final matchingGames = games.entries
        .where((entry) => entry.value == _room?.gameKey)
        .toList();
    final gameLabel = matchingGames.isEmpty ? 'Hızlı Quiz' : matchingGames.first.key;
    final players = _room?.players ?? const <Map<String, dynamic>>[];
    final isHost = _room?.isHost ?? true;
    final isPlaying = _room?.status == 'playing';

    if (!_demo &&
        (isPlaying || _room?.status == 'finished') &&
        _room?.gameKey == 'quick_quiz') {
      return QuickQuizScreen(roomId: widget.roomId!, isHost: isHost);
    }
    if (!_demo &&
        (isPlaying || _room?.status == 'finished') &&
        _room?.gameKey == 'undercover') {
      return UndercoverScreen(roomId: widget.roomId!, isHost: isHost);
    }
    if (!_demo &&
        (isPlaying || _room?.status == 'finished') &&
        _room?.gameKey == 'charades') {
      return CharadesScreen(roomId: widget.roomId!, isHost: isHost);
    }
    if (!_demo &&
        (isPlaying || _room?.status == 'finished') &&
        _room?.gameKey == 'pictionary') {
      return PictionaryScreen(roomId: widget.roomId!, isHost: isHost);
    }
    if (!_demo &&
        (isPlaying || _room?.status == 'finished') &&
        _room?.gameKey == 'arena') {
      return ArenaScreen(roomId: widget.roomId!, isHost: isHost);
    }
    if (!_demo &&
        (isPlaying || _room?.status == 'finished') &&
        _room?.gameKey == 'tombala') {
      return TombalaScreen(roomId: widget.roomId!, isHost: isHost);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Oyun odası'),
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: _leaveRoom),
        actions: [
          if (!_demo) IconButton(onPressed: _loadRoom, icon: const Icon(Icons.refresh), tooltip: 'Yenile'),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: TextButton(onPressed: _loadRoom, child: Text(_error!)))
              : Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      const Icon(Icons.meeting_room_rounded, size: 48, color: Color(0xFF9B7BFF)),
                      const SizedBox(height: 10),
                      Center(child: Text(isPlaying ? 'Oyun başladı!' : 'Arkadaşlarını bekliyoruz', style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold))),
                      const SizedBox(height: 5),
                      Center(child: Text('Oda kodu', style: TextStyle(color: Colors.white.withValues(alpha: .6)))),
                      const SizedBox(height: 6),
                      Center(child: SelectableText(code, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 7, color: Color(0xFFB7A5FF)))),
                      if (!_demo) ...[
                        const SizedBox(height: 12),
                        Center(
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                            child: QrImageView(data: 'saku://join?code=$code', size: 116, backgroundColor: Colors.white),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(18)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Seçilen oyun', style: TextStyle(color: Colors.white60, fontSize: 12)),
                            const SizedBox(height: 5),
                            Text(gameLabel, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                            const Divider(height: 24),
                            Text('Oyuncular (${_demo ? 1 : players.length}/${_room?.maxPlayers ?? 8})', style: const TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 10),
                            if (_demo)
                              _PlayerRow(name: widget.playerName, host: true)
                            else
                              ...players.map((player) => _PlayerRow(
                                name: player['display_name'] as String? ?? 'Oyuncu',
                                host: player['is_host'] as bool? ?? false,
                                connected: player['is_connected'] as bool? ?? true,
                              )),
                            if (_demo) ...[
                              const SizedBox(height: 10),
                              const Text('Bu bir arayüz önizlemesidir; gerçek oda için sunucu bağlantısı gerekir.', style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                            ],
                          ],
                        ),
                      ),
                      const Spacer(),
                      if (!_demo && !isPlaying && isHost && _room?.gameKey == 'charades') ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: const Color(0xFF174B3A).withValues(alpha: .42),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF67D6A3).withValues(alpha: .45)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.lightbulb_rounded, color: Color(0xFF67D6A3)),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Çok kolay kelimeler • Tek kelime • Günlük hayattan',
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (!_demo && !isPlaying && isHost)
                        FilledButton(
                          onPressed: _starting ? null : _startGame,
                          child: Padding(
                            padding: const EdgeInsets.all(15),
                            child: Text(_starting ? 'Başlatılıyor...' : 'Oyunu başlat'),
                          ),
                        ),
                      if (!_demo && !isHost && !isPlaying)
                        const Text('Oda sahibi oyunu başlattığında burada otomatik güncellenecek.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60, fontSize: 12)),
                      if (isPlaying)
                        const Text('Oda durumu sunucuda oyun başladı olarak güncellendi. Oyun ekranları sonraki geliştirme adımında eklenecek.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF67D6A3), fontSize: 12)),
                    ],
                  ),
                ),
    );
  }
}

class UndercoverScreen extends StatefulWidget {
  const UndercoverScreen({super.key, required this.roomId, required this.isHost});
  final String roomId;
  final bool isHost;
  @override
  State<UndercoverScreen> createState() => _UndercoverScreenState();
}

class _UndercoverScreenState extends State<UndercoverScreen> {
  Map<String, dynamic>? _card;
  RealtimeChannel? _channel;
  bool _loading = true;
  bool _busy = false;
  bool _autoResolving = false;
  bool _isHost = false;
  late final RoomPresenceService _presence;
  String? _error;

  @override
  void initState() {
    super.initState();
    _isHost = widget.isHost;
    _presence = RoomPresenceService(
      roomId: widget.roomId,
      initialIsHost: widget.isHost,
      onHostChanged: (isHost) {
        if (mounted && _isHost != isHost) {
          setState(() => _isHost = isHost);
        }
      },
      onResumed: _load,
    );
    _load();
    _channel = OdaBackend.watchUndercover(widget.roomId, _load);
  }

  @override
  void dispose() {
    _presence.dispose();
    if (_channel != null) OdaBackend.leaveChannel(_channel!);
    super.dispose();
  }

  Future<void> _load({bool checkAutoResolve = true}) async {
    try {
      final value = await OdaBackend.fetchUndercoverCard(widget.roomId);
      if (!mounted) return;
      setState(() { _card = value; _loading = false; _error = null; });
      if (checkAutoResolve) unawaited(_autoResolveIfReady(value));
    } catch (_) {
      if (!mounted) return;
      setState(() { _loading = false; _error = 'Oyun bilgileri alınamadı.'; });
    }
  }

  Future<void> _autoResolveIfReady(Map<String, dynamic> value) async {
    if (_autoResolving || !mounted || value['phase'] != 'voting') return;
    final active = value['active_players'] as int? ?? 0;
    final votes = value['votes_received'] as int? ?? 0;
    if (active > 1 && votes < active) return;

    _autoResolving = true;
    try {
      await OdaBackend.resolveUndercoverVoting(widget.roomId);
    } catch (_) {
      // Another player may have resolved the round first, or the network may retry.
    } finally {
      _autoResolving = false;
    }
    if (mounted) await _load(checkAutoResolve: false);
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _run(Future<void> Function() action, String errorMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } catch (_) {
      _message(errorMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _vote(String targetId) => _run(
    () async { await OdaBackend.submitUndercoverVote(roomId: widget.roomId, targetId: targetId); },
    'Oy gönderilemedi. Bu tur oy kullanmış olabilirsin.',
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_card == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Gizli Kimlik')),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error ?? 'Oyun yüklenemedi.'),
          FilledButton(onPressed: _load, child: const Text('Yeniden dene')),
        ])),
      );
    }

    final data = _card!;
    final phase = data['phase'] as String? ?? 'describing';
    final finished = phase == 'results';
    final role = data['my_role'] as String? ?? 'civilian';
    final word = data['my_word'] as String? ?? '';
    final category = data['category'] as String? ?? 'Genel';
    final myId = data['my_user_id'] as String? ?? '';
    final hasVoted = data['has_voted'] as bool? ?? false;
    final votes = data['votes_received'] as int? ?? 0;
    final active = data['active_players'] as int? ?? 0;
    final round = data['round'] as int? ?? 1;
    final players = List<Map<String, dynamic>>.from(data['players'] as List? ?? const []);
    final meEliminated = players.any((player) =>
        player['user_id'] == myId && player['is_eliminated'] == true);
    final result = data['last_result'] is Map
        ? Map<String, dynamic>.from(data['last_result'] as Map)
        : null;
    final revealed = List<Map<String, dynamic>>.from(data['revealed_roles'] as List? ?? const []);

    return Scaffold(
      appBar: AppBar(title: const Text('🕵️ Gizli Kimlik')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        if (_error != null) Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF4A3425), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Expanded(child: Text('Bağlantı yenilenemedi. İnternet geldiğinde tekrar deneyebilirsin.', style: TextStyle(color: Colors.white70, fontSize: 12))),
            TextButton(onPressed: _load, child: const Text('Yenile')),
          ]),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(finished ? 'OYUN SONU' : 'TUR $round', style: const TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold)),
          Text(finished ? 'Tamamlandı' : phase == 'voting' ? 'Oylama' : 'Kelime turu', style: const TextStyle(color: Colors.white60)),
        ]),
        const SizedBox(height: 15),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF315D72), Color(0xFF24203D)]), borderRadius: BorderRadius.circular(22)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(finished ? 'ROLÜN' : 'GİZLİ KARTIN', style: const TextStyle(color: Color(0xFFC2E9FF), fontSize: 11, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Text(finished ? (role == 'undercover' ? 'Gizli Kişi' : 'Sivil') : (role == 'undercover' ? 'GİZLİ KİŞİ' : 'SİVİL'), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text('Kategori: $category', style: const TextStyle(color: Colors.white70)),
            Text(word, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFFC2E9FF))),
            const SizedBox(height: 8),
            Text(role == 'undercover' ? 'Kelimen diğer oyuncularınkinden farklı. Şüphe çekmeden tarif et!' : 'Kelimen diğer sivillerle aynı. Gizli kişiyi bulmaya çalış.', style: const TextStyle(color: Colors.white70, height: 1.35)),
          ]),
        ),
        if (result != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(color: const Color(0xFF292440), borderRadius: BorderRadius.circular(15)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(result['tied'] == true ? 'Oylama berabere kaldı.' : '${result['eliminated_name'] ?? 'Bir oyuncu'} elendi.', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...(result['vote_summary'] as List? ?? const []).map((item) {
                final row = Map<String, dynamic>.from(item as Map);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    Expanded(child: Text(row['display_name'] as String? ?? 'Oyuncu')),
                    Text('${row['votes'] ?? 0} oy', style: const TextStyle(color: Color(0xFFC2E9FF))),
                  ]),
                );
              }),
            ]),
          ),
        ],
        if (finished) ...[
          const SizedBox(height: 18),
          const Text('🏆', textAlign: TextAlign.center, style: TextStyle(fontSize: 56)),
          Text(data['winner'] == 'civilians' ? 'Siviller kazandı!' : 'Gizli kişiler kazandı!', textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 20),
          const Text('ROLLER AÇIKLANDI', style: TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          ...revealed.map((player) {
            final undercover = player['role_key'] == 'undercover';
            return ListTile(
              dense: true,
              tileColor: const Color(0xFF211D38),
              title: Text(player['display_name'] as String? ?? 'Oyuncu'),
              subtitle: Text(player['secret_word'] as String? ?? ''),
              trailing: Text(undercover ? 'Gizli Kişi' : 'Sivil', style: TextStyle(color: undercover ? Colors.orangeAccent : const Color(0xFF67D6A3))),
            );
          }),
        ] else ...[
          Text(phase == 'describing' ? 'Sırayla kelimenizi tarif edin. Kelimeyi doğrudan söylemek yok!' : 'Şüphelendiğin oyuncuyu seç. Oylar gizli tutulur.', style: const TextStyle(color: Colors.white70, height: 1.4)),
          const SizedBox(height: 14),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('OYUNCULAR', style: TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold)),
            Text('${players.where((p) => p['is_eliminated'] != true && p['is_connected'] != false).length} aktif', style: const TextStyle(color: Colors.white54)),
          ]),
          const SizedBox(height: 8),
          ...players.map((player) {
            final id = player['user_id'] as String? ?? '';
            final eliminated = player['is_eliminated'] == true;
            final mine = id == myId;
            final connected = player['is_connected'] != false;
            final canVote = phase == 'voting' && !hasVoted && !meEliminated && !eliminated && connected && !mine;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(14), border: Border.all(color: mine ? const Color(0xFF8C70F5) : Colors.white10)),
              child: ListTile(
                title: Text((player['display_name'] ?? 'Oyuncu').toString() + (mine ? ' (Sen)' : ''), style: TextStyle(color: eliminated ? Colors.white38 : Colors.white, decoration: eliminated ? TextDecoration.lineThrough : null)),
                subtitle: eliminated
                    ? const Text('Elendi', style: TextStyle(color: Colors.redAccent))
                    : player['is_connected'] == false
                        ? const Text('Bağlantısı kesildi', style: TextStyle(color: Colors.orangeAccent))
                        : null,
                trailing: canVote
                    ? FilledButton.tonal(onPressed: _busy ? null : () => _vote(id), child: const Text('Oy ver'))
                    : mine ? const Icon(Icons.person, color: Color(0xFFB7A5FF)) : null,
              ),
            );
          }),
          if (phase == 'describing' && _isHost) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : () => _run(() => OdaBackend.startUndercoverVoting(widget.roomId), 'Oylama başlatılamadı.'),
              child: Padding(padding: const EdgeInsets.all(14), child: Text(_busy ? 'Hazırlanıyor...' : 'Oylamayı başlat')),
            ),
          ],
          if (phase == 'voting') ...[
            const SizedBox(height: 8),
            Text(meEliminated ? 'Elendiğin için bu tur oy kullanamazsın.' : hasVoted ? 'Oyun kaydedildi. Diğer oyuncular bekleniyor.' : 'Oyunu kullandıktan sonra değiştiremezsin.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
            const SizedBox(height: 8),
            Text('$votes / $active oy kullanıldı', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFC2E9FF))),
            if (votes >= active) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: !_busy ? () => _run(() async { await OdaBackend.resolveUndercoverVoting(widget.roomId); }, 'Oylama sonuçlandırılamadı.') : null,
                child: Padding(padding: const EdgeInsets.all(14), child: Text(_busy ? 'Hesaplanıyor...' : 'Sonuçları göster')),
              ),
            ],
          ],
        ],
      ])),
    );
  }
}

class QuickQuizScreen extends StatefulWidget {
  const QuickQuizScreen({super.key, required this.roomId, required this.isHost});
  final String roomId;
  final bool isHost;

  @override
  State<QuickQuizScreen> createState() => _QuickQuizScreenState();
}

class _QuickQuizScreenState extends State<QuickQuizScreen> {
  Map<String, dynamic>? _question;
  List<Map<String, dynamic>> _scores = [];
  Map<String, dynamic>? _result;
  RealtimeChannel? _channel;
  Timer? _ticker;
  String _status = 'playing';
  String? _error;
  int? _selected;
  int _remaining = 15;
  bool _loading = true;
  bool _busy = false;
  bool _refreshing = false;
  Duration _serverClockOffset = Duration.zero;
  DateTime _lastExpiryRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);
  late final RoomPresenceService _presence;

  @override
  void initState() {
    super.initState();
    _presence = RoomPresenceService(
      roomId: widget.roomId,
      initialIsHost: widget.isHost,
      onHostChanged: (_) {},
      onResumed: _load,
    );
    _load();
    _channel = OdaBackend.watchQuiz(widget.roomId, _load);
    _ticker = Timer.periodic(const Duration(milliseconds: 400), (_) => _tick());
  }

  @override
  void dispose() {
    _presence.dispose();
    _ticker?.cancel();
    if (_channel != null) OdaBackend.leaveChannel(_channel!);
    super.dispose();
  }

  void _tick() {
    final q = _question;
    if (q == null || _status != 'playing') return;
    final start = DateTime.tryParse(q['question_started_at'] as String? ?? '');
    if (start == null) return;

    // Align every device countdown to the timestamp returned by Supabase.
    final serverNow = DateTime.now().add(_serverClockOffset);
    final duration = q['duration_seconds'] as int? ?? 15;
    final left = (duration -
        serverNow.difference(start.toLocal()).inMilliseconds / 1000)
        .ceil().clamp(0, duration).toInt();

    if (left != _remaining && mounted) {
      setState(() => _remaining = left);
    }

    // Realtime is the primary transition signal. This low-frequency poll is a
    // recovery path for a client that misses a Realtime event after expiry.
    final now = DateTime.now();
    if (left == 0 &&
        !_refreshing &&
        !_busy &&
        now.difference(_lastExpiryRefreshAt) >= const Duration(seconds: 1)) {
      _lastExpiryRefreshAt = now;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final status = await OdaBackend.fetchRoomStatus(widget.roomId);
      final scores = await OdaBackend.fetchQuizScores(widget.roomId);
      Map<String, dynamic>? question;
      if (status == 'playing') {
        final requestStartedAt = DateTime.now();
        question = await OdaBackend.fetchCurrentQuizQuestion(widget.roomId);
        final responseReceivedAt = DateTime.now();
        final serverNow = DateTime.tryParse(question['server_now']?.toString() ?? '');
        if (serverNow != null) {
          final midpoint = DateTime.fromMicrosecondsSinceEpoch(
            (requestStartedAt.microsecondsSinceEpoch +
                responseReceivedAt.microsecondsSinceEpoch) ~/ 2,
          );
          _serverClockOffset = serverNow.difference(midpoint);
        }
      }

      if (!mounted) return;
      final changed = question?['question_id'] != _question?['question_id'];
      setState(() {
        _status = status;
        _scores = scores;
        if (changed) {
          _question = question;
          _selected = null;
          _result = null;
        } else if (question != null) {
          _question = question;
        }
        _loading = false;
        _error = null;
      });
      _tick();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Oyun verileri alınamadı.';
      });
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _answer(int index) async {
    if (_selected != null || _busy || _remaining <= 0) return;
    setState(() { _selected = index; _busy = true; });
    try {
      final result = await OdaBackend.submitQuizAnswer(roomId: widget.roomId, selectedIndex: index);
      if (mounted) setState(() => _result = result);
      await _load();
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().contains('already_answered')
          ? 'Bu soruyu zaten cevapladın.'
          : e.toString().contains('answer_time_expired')
              ? 'Cevap süresi doldu.'
              : 'Cevap gönderilemedi.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      if (!e.toString().contains('already_answered')) setState(() => _selected = null);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_status == 'finished') return _finished();
    final q = _question;
    if (q == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Hızlı Quiz')),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error ?? 'Soru yüklenemedi.'),
          FilledButton(onPressed: _load, child: const Text('Yeniden dene')),
        ])),
      );
    }

    final options = List<String>.from(q['options'] as List);
    final number = q['question_number'] as int? ?? 1;
    final total = q['total_questions'] as int? ?? 10;
    final correct = _result?['correct_index'] as int?;
    final feedback = _result == null
        ? ''
        : _result!['correct'] == true
            ? "Doğru cevap! +${_result!['points_awarded']} puan. ${_result!['explanation'] ?? ''}"
            : "Yanlış cevap. ${_result!['explanation'] ?? ''}";

    return Scaffold(
      appBar: AppBar(title: const Text('🧠 Hızlı Quiz')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        if (_error != null) Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF4A3425), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Expanded(child: Text('Bağlantı yenilenemedi. İnternet geldiğinde tekrar deneyebilirsin.', style: TextStyle(color: Colors.white70, fontSize: 12))),
            TextButton(onPressed: _load, child: const Text('Yenile')),
          ]),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('SORU $number / $total', style: const TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold)),
          Text('00:${_remaining.toString().padLeft(2, '0')}', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: _remaining <= 5 ? Colors.orangeAccent : Colors.white)),
        ]),
        const SizedBox(height: 10),
        ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: _remaining / (q['duration_seconds'] as int? ?? 15), minHeight: 7)),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF3D2D75), Color(0xFF24203D)]), borderRadius: BorderRadius.circular(22)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((q['category'] as String? ?? 'GENEL').toUpperCase(), style: const TextStyle(color: Color(0xFFCFBFFF), fontSize: 11, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Text(q['question'] as String? ?? '', style: const TextStyle(fontSize: 22, height: 1.3, fontWeight: FontWeight.w800)),
          ]),
        ),
        const SizedBox(height: 18),
        ...List.generate(options.length, (i) {
          final isCorrect = correct == i;
          final isWrongPick = correct != null && _selected == i && !isCorrect;
          final color = isCorrect ? const Color(0xFF174B3A) : isWrongPick ? const Color(0xFF542B3A) : const Color(0xFF211D38);
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: color,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: _selected != null || _remaining == 0 || _busy ? null : () => _answer(i),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(17),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: isCorrect ? const Color(0xFF67D6A3) : Colors.white12)),
                  child: Row(children: [
                    CircleAvatar(radius: 15, backgroundColor: Colors.white12, child: Text(String.fromCharCode(65 + i))),
                    const SizedBox(width: 12),
                    Expanded(child: Text(options[i], style: const TextStyle(fontWeight: FontWeight.w600))),
                    if (isCorrect) const Icon(Icons.check_circle, color: Color(0xFF67D6A3)),
                    if (isWrongPick) const Icon(Icons.cancel, color: Colors.redAccent),
                    if (_selected == i && _busy && correct == null) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  ]),
                ),
              ),
            ),
          );
        }),
        if (_result != null) Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(15)),
          child: Text(feedback, style: const TextStyle(height: 1.4)),
        ),
        if (_remaining == 0 && _result == null) const Text('Süre doldu. Yeni soru tüm oyunculara birlikte açılıyor...', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 24),
        const Text('PUAN DURUMU', style: TextStyle(color: Color(0xFFB7A5FF), fontWeight: FontWeight.bold, letterSpacing: 1)),
        const SizedBox(height: 10),
        ..._scores.asMap().entries.map((entry) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            SizedBox(width: 28, child: Text('${entry.key + 1}.', style: const TextStyle(color: Colors.white54))),
            Expanded(child: Text(entry.value['display_name'] as String? ?? 'Oyuncu')),
            Text('${entry.value['score'] ?? 0} puan', style: const TextStyle(color: Color(0xFFCFBFFF), fontWeight: FontWeight.bold)),
          ]),
        )),
      ])),
    );
  }

  Future<void> _returnHome() async {
    await RoomSessionStore.clear();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _finished() => Scaffold(
    appBar: AppBar(title: const Text('Quiz sonuçları')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(24), children: [
      const SizedBox(height: 20),
      const Text('🏆', textAlign: TextAlign.center, style: TextStyle(fontSize: 64)),
      const Text('Oyun tamamlandı!', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
      const SizedBox(height: 22),
      ..._scores.asMap().entries.map((entry) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: entry.key == 0 ? const Color(0xFF3D2D75) : const Color(0xFF211D38), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Text(entry.key == 0 ? '🥇' : entry.key == 1 ? '🥈' : entry.key == 2 ? '🥉' : '${entry.key + 1}.', style: const TextStyle(fontSize: 22)),
          const SizedBox(width: 12),
          Expanded(child: Text(entry.value['display_name'] as String? ?? 'Oyuncu')),
          Text('${entry.value['score'] ?? 0} puan', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFCFBFFF))),
        ]),
      )),
      OutlinedButton(
        onPressed: _returnHome,
        child: const Text('Ana sayfaya dön'),
      ),
    ])),
  );
}

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  bool _handled = false;


  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final code = extractRoomCode(barcode.rawValue);
      if (code != null) {
        _handled = true;
        Navigator.of(context).pop(code);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Oda QR kodunu tara'),
        backgroundColor: const Color(0xFF171329),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(onDetect: _onDetect),
          Center(
            child: Container(
              width: 260,
              height: 190,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFB7A5FF), width: 3),
                borderRadius: BorderRadius.circular(22),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 36,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .72),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'Arkadaşının telefonundaki SAKU QR kodunu çerçevenin içine hizala.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({required this.name, required this.host, this.connected = true});
  final String name;
  final bool host;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 17,
            backgroundColor: Color(0xFF7657E8),
            child: Icon(Icons.person, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(name, style: TextStyle(color: connected ? Colors.white : Colors.white54))),
          Icon(connected ? Icons.circle : Icons.circle_outlined, size: 9, color: connected ? const Color(0xFF67D6A3) : Colors.orangeAccent),
          const SizedBox(width: 7),
          if (host)
            const Text(
              'Oda sahibi',
              style: TextStyle(color: Color(0xFFB7A5FF), fontSize: 12),
            ),
        ],
      ),
    );
  }
}
