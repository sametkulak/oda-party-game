// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'services/oda_backend.dart';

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
      title: 'ODA',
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
  bool _busy = false;

  bool get _online => OdaBackend.initialized;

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
                ],
                onChanged: (value) => setSheetState(() => _selectedGame = value ?? 'Hızlı Quiz'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(child: Text('Oyuncu sınırı')),
                  IconButton(onPressed: _playerLimit > 2 ? () => setSheetState(() => _playerLimit--) : null, icon: const Icon(Icons.remove_circle_outline)),
                  Text('$_playerLimit', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  IconButton(onPressed: _playerLimit < 20 ? () => setSheetState(() => _playerLimit++) : null, icon: const Icon(Icons.add_circle_outline)),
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
                        );
                      } else {
                        demoCode = 'DEMO42';
                      }
                      if (!mounted || !sheetContext.mounted) return;
                      _playerName = name;
                      Navigator.pop(sheetContext);
                      _openLobby(roomId: roomId, demoCode: demoCode);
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
                    _openLobby(roomId: roomId);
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
    if (raw.contains('Anonymous sign-ins are disabled')) return 'Supabase panelinden Anonymous Sign-ins özelliğini açmalısın.';
    return 'İşlem tamamlanamadı. Bağlantıyı kontrol edip tekrar dene.';
  }

  void _openLobby({String? roomId, String? demoCode}) {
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
                  width: 46, height: 46,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF9B7BFF), Color(0xFF6241D8)]),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(Icons.groups_rounded, color: Colors.white, size: 27),
                ),
                const SizedBox(width: 12),
                const Text('ODA', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 2)),
                const Spacer(),
                Icon(_online ? Icons.wifi : Icons.wifi_off, color: _online ? const Color(0xFF67D6A3) : Colors.orangeAccent, size: 18),
                const SizedBox(width: 6),
                Text(_online ? 'Çevrimiçi' : 'Önizleme', style: TextStyle(color: _online ? const Color(0xFF67D6A3) : Colors.orangeAccent, fontSize: 12)),
              ],
            ),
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
                      onPressed: _busy ? null : _createRoom,
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text('Yeni oda oluştur'),
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 17), backgroundColor: const Color(0xFF8061F0), foregroundColor: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _joinRoom,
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
            const _GameTile(icon: '🧠', title: 'Hızlı Quiz', subtitle: 'Bilgini ve hızını göster', color: Color(0xFF5543A5)),
            const _GameTile(icon: '🕵️', title: 'Gizli Kimlik', subtitle: 'Aranızdaki gizli kişiyi bul', color: Color(0xFF315D72)),
            const _GameTile(icon: '🎭', title: 'Anlat Bakalım', subtitle: 'Takımın kelimeyi tahmin etsin', color: Color(0xFF81513F)),
            const SizedBox(height: 24),
            Center(child: Text('2–20 oyuncu  •  iOS + Android', style: TextStyle(color: Colors.white.withValues(alpha: .45), fontSize: 12))),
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
  const _GameTile({required this.icon, required this.title, required this.subtitle, required this.color});
  final String icon;
  final String title;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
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

class _LobbyScreenState extends State<LobbyScreen> {
  OdaRoom? _room;
  RealtimeChannel? _channel;
  bool _loading = true;
  bool _starting = false;
  String? _error;

  bool get _demo => widget.roomId == null;

  @override
  void initState() {
    super.initState();
    if (!_demo) {
      _loadRoom();
    } else {
      _loading = false;
    }
  }

  Future<void> _loadRoom() async {
    try {
      final room = await OdaBackend.fetchRoom(widget.roomId!);
      if (!mounted) return;
      setState(() { _room = room; _loading = false; _error = null; });
      _channel ??= OdaBackend.watchRoom(widget.roomId!, () => _refreshRoom());
    } catch (_) {
      if (!mounted) return;
      setState(() { _loading = false; _error = 'Oda bilgileri alınamadı. Yenilemek için dokun.'; });
    }
  }

  Future<void> _refreshRoom() async {
    try {
      final room = await OdaBackend.fetchRoom(widget.roomId!);
      if (mounted) setState(() => _room = room);
    } catch (_) {}
  }

  @override
  void dispose() {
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
      await OdaBackend.startRoom(widget.roomId!);
      await _refreshRoom();
    } catch (error) {
      final message = error.toString().contains('need_two_players')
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Oyun odası'),
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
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
                            child: QrImageView(data: 'oda://join?code=$code', size: 116, backgroundColor: Colors.white),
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
                              )),
                            if (_demo) ...[
                              const SizedBox(height: 10),
                              const Text('Bu bir arayüz önizlemesidir; gerçek oda için sunucu bağlantısı gerekir.', style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                            ],
                          ],
                        ),
                      ),
                      const Spacer(),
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

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  bool _handled = false;

  String? _extractRoomCode(String? rawValue) {
    if (rawValue == null || rawValue.trim().isEmpty) return null;
    final raw = rawValue.trim();
    final uri = Uri.tryParse(raw);
    final candidate = uri != null && uri.hasQuery
        ? (uri.queryParameters['code'] ?? raw)
        : raw;
    final code = candidate.trim().toUpperCase();
    if (!RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final code = _extractRoomCode(barcode.rawValue);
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
                'Arkadaşının telefonundaki ODA QR kodunu çerçevenin içine hizala.',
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
  const _PlayerRow({required this.name, required this.host});
  final String name;
  final bool host;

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
          Expanded(child: Text(name)),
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
).hasMatch(code)) {
      return null;
    }
    return code;
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final code = _extractRoomCode(barcode.rawValue);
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
                'Arkadaşının telefonundaki ODA QR kodunu çerçevenin içine hizala.',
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
  const _PlayerRow({required this.name, required this.host});
  final String name;
  final bool host;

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
          Expanded(child: Text(name)),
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
