import 'dart:math';

import 'package:flutter/material.dart';

void main() {
  runApp(const OdaApp());
}

class OdaApp extends StatelessWidget {
  const OdaApp({super.key});

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF171329);
    const violet = Color(0xFF7657E8);
    return MaterialApp(
      title: 'ODA',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: ColorScheme.fromSeed(
          seedColor: violet,
          brightness: Brightness.dark,
          surface: const Color(0xFF211D38),
        ),
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(
          backgroundColor: ink,
          foregroundColor: Colors.white,
          elevation: 0,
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

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _nameController = TextEditingController();
  final _codeController = TextEditingController();
  String _playerName = 'Oyuncu';
  String? _roomCode;
  int _playerCount = 2;
  String _selectedGame = 'Hızlı Quiz';

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _createRoom() {
    _nameController.text = _playerName == 'Oyuncu' ? '' : _playerName;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF211D38),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          24, 24, 24, MediaQuery.of(sheetContext).viewInsets.bottom + 24,
        ),
        child: StatefulBuilder(
          builder: (context, setSheetState) => Column(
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
              const Text('Oyun'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _selectedGame,
                decoration: const InputDecoration(),
                items: const [
                  DropdownMenuItem(value: 'Hızlı Quiz', child: Text('🧠  Hızlı Quiz')),
                  DropdownMenuItem(value: 'Gizli Kimlik', child: Text('🕵️  Gizli Kimlik')),
                  DropdownMenuItem(value: 'Anlat Bakalım', child: Text('🎭  Anlat Bakalım')),
                ],
                onChanged: (value) => setSheetState(() => _selectedGame = value ?? 'Hızlı Quiz'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(child: Text('Oyuncu sınırı')),
                  IconButton(onPressed: _playerCount > 2 ? () => setSheetState(() => _playerCount--) : null, icon: const Icon(Icons.remove_circle_outline)),
                  Text('$_playerCount', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  IconButton(onPressed: _playerCount < 20 ? () => setSheetState(() => _playerCount++) : null, icon: const Icon(Icons.add_circle_outline)),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    final name = _nameController.text.trim();
                    if (name.isEmpty) return;
                    setState(() {
                      _playerName = name;
                      _roomCode = _newRoomCode();
                    });
                    Navigator.pop(sheetContext);
                    _showLobby();
                  },
                  child: const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text('Odayı oluştur'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _newRoomCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    return List.generate(6, (_) => chars[random.nextInt(chars.length)]).join();
  }

  void _joinRoom() {
    _nameController.text = _playerName == 'Oyuncu' ? '' : _playerName;
    _codeController.clear();
    showModalBottomSheet<void>(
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
            const Text('Arkadaşının paylaştığı oda kodunu gir.'),
            const SizedBox(height: 20),
            TextField(controller: _nameController, maxLength: 16, decoration: const InputDecoration(labelText: 'Oyuncu adın', prefixIcon: Icon(Icons.person_outline))),
            TextField(controller: _codeController, maxLength: 6, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: '6 karakterli oda kodu', prefixIcon: Icon(Icons.tag))),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  final name = _nameController.text.trim();
                  final code = _codeController.text.trim().toUpperCase();
                  if (name.isEmpty || code.length != 6) return;
                  setState(() {
                    _playerName = name;
                    _roomCode = code;
                  });
                  Navigator.pop(sheetContext);
                  _showLobby(isJoining: true);
                },
                child: const Padding(padding: EdgeInsets.all(14), child: Text('Katıl')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showLobby({bool isJoining = false}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => LobbyScreen(
        playerName: _playerName,
        roomCode: _roomCode ?? '------',
        gameName: _selectedGame,
        isJoining: isJoining,
        playerLimit: _playerCount,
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
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF9B7BFF), Color(0xFF6241D8)]),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(Icons.groups_rounded, color: Colors.white, size: 27),
                ),
                const SizedBox(width: 12),
                const Text('ODA', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 2)),
                const Spacer(),
                const Icon(Icons.wifi, color: Color(0xFF67D6A3), size: 18),
                const SizedBox(width: 6),
                const Text('Çevrimiçi', style: TextStyle(color: Color(0xFF67D6A3), fontSize: 12)),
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
                      onPressed: _createRoom,
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text('Yeni oda oluştur'),
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 17), backgroundColor: const Color(0xFF8061F0), foregroundColor: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _joinRoom,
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
            _GameTile(icon: '🧠', title: 'Hızlı Quiz', subtitle: 'Bilgini ve hızını göster', color: const Color(0xFF5543A5)),
            _GameTile(icon: '🕵️', title: 'Gizli Kimlik', subtitle: 'Aranızdaki gizli kişiyi bul', color: const Color(0xFF315D72)),
            _GameTile(icon: '🎭', title: 'Anlat Bakalım', subtitle: 'Takımın kelimeyi tahmin etsin', color: const Color(0xFF81513F)),
            const SizedBox(height: 24),
            Center(child: Text('2–20 oyuncu  •  iOS + Android', style: TextStyle(color: Colors.white.withValues(alpha: .45), fontSize: 12))),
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

class LobbyScreen extends StatelessWidget {
  const LobbyScreen({super.key, required this.playerName, required this.roomCode, required this.gameName, required this.isJoining, required this.playerLimit});
  final String playerName;
  final String roomCode;
  final String gameName;
  final bool isJoining;
  final int playerLimit;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Oyun odası'), leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context))),
      body: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            const Icon(Icons.meeting_room_rounded, size: 54, color: Color(0xFF9B7BFF)),
            const SizedBox(height: 12),
            const Center(child: Text('Arkadaşlarını bekliyoruz', style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold))),
            const SizedBox(height: 8),
            Center(child: Text('Oda kodu', style: TextStyle(color: Colors.white.withValues(alpha: .6)))),
            const SizedBox(height: 8),
            Center(child: SelectableText(roomCode, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 7, color: Color(0xFFB7A5FF)))),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: const Color(0xFF211D38), borderRadius: BorderRadius.circular(18)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Seçilen oyun', style: TextStyle(color: Colors.white60, fontSize: 12)),
                const SizedBox(height: 5),
                Text(gameName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const Divider(height: 24),
                Text('Oyuncular (1/$playerLimit)', style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Row(children: [const CircleAvatar(backgroundColor: Color(0xFF7657E8), child: Icon(Icons.person, color: Colors.white)), const SizedBox(width: 10), Expanded(child: Text(playerName)), const Text('Oda sahibi', style: TextStyle(color: Color(0xFF9B7BFF), fontSize: 12))]),
                const SizedBox(height: 12),
                Text(isJoining ? 'Demo: Bu kod henüz sunucuya bağlanmıyor.' : 'Davet bağlantısı ve QR katılımı sonraki aşamada bağlanacak.', style: TextStyle(color: Colors.white.withValues(alpha: .55), fontSize: 12)),
              ]),
            ),
            const Spacer(),
            FilledButton(onPressed: null, child: const Padding(padding: EdgeInsets.all(15), child: Text('Oyunu başlat (sunucu bağlantısı gerekli)'))),
          ],
        ),
      ),
    );
  }
}
