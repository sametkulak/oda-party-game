# SAKU

SAKU, masaüstü ve telefon tarayıcılarından aynı internet odasında birlikte oynanabilen web tabanlı parti oyunu platformudur.

## Ürün hedefi
- 1–20 oyuncu (Arena Antrenmanı tek kişilik)
- Oda kodu ve QR ile katılım
- Masaüstü ve mobil tarayıcılarda ortak web oyun deneyimi
- Oyunlar: Hızlı Quiz, Gizli Kimlik, Anlat Bakalım, Çiz Bakalım, SAKU Arena
- SAKU Arena: 2–8 oyunculu, gerçek zamanlı 2D hayatta kalma arenası

## Teknoloji
- Flutter / Dart
- Supabase Auth (anonim oturum), PostgreSQL ve Realtime
- QR kodu
- GitHub Actions ile otomatik Flutter analizleri ve testleri\n- GitHub Actions ile otomatik Flutter Web derlemesi ve GitHub Pages yayını

## Tarayıcı sürümü

SAKU yalnızca Flutter Web olarak yayınlanır. Masaüstü tarayıcılarında ve telefonların Safari/Chrome tarayıcılarında çalışır; Android APK veya iOS uygulaması üretilmez. `main` dalındaki web değişiklikleri GitHub Actions tarafından derlenip GitHub Pages'e yayınlanır.

Yayın adresi: https://sametkulak.github.io/oda-party-game/

Gerçek odalar ve çok oyunculu oyun için Supabase migration'ları uygulanmış olmalı; `SUPABASE_URL` ve `SUPABASE_ANON_KEY` GitHub Actions secrets olarak tanımlanmalıdır. QR tarama için tarayıcıya kamera izni verilmelidir.

## Mevcut geliştirme durumu
- [x] Flutter ana ekranı ve oda oluşturma/katılma arayüzü
- [x] Supabase anonim oturum açma istemcisi
- [x] Gerçek oda oluşturma ve oda koduyla katılma RPC çağrıları
- [x] Oyuncu listesini canlı güncelleyen Realtime lobi bağlantısı
- [x] 15 saniyelik oyuncu heartbeat'i ve 60 saniye sonra çevrimdışı durumunu algılama
- [x] Oda sahibinin bağlantısı kesilirse aktif oyuncular arasından otomatik host devri
- [x] Odadan çıkışta üyelik/bağlantı durumunu güvenli güncelleme
- [x] Oyun sırasında host değişimini tüm oyun ekranlarında takip etme
- [x] Uygulama arka plandan döndüğünde heartbeat gönderip oyun durumunu sunucudan yenileme
- [x] Aynı anonim oturumla aktif/bitmiş odaya yeniden katılıp kaldığı oyunu geri yükleme
- [x] Gizli Kimlik'te bağlantısı kesilen oyuncuyu oylama öncesi pasifleştirme ve eksik oy kilidini kaldırma
- [x] Anlat Bakalım'da bağlantısı kesilen oyuncunun turunu otomatik atlama ve aktif oyunculara göre oyunu bitirme
- [x] Süresi dolan Anlat Bakalım turlarını Supabase Cron ile sunucu tarafında ilerletme
- [x] Oda sahibine özel oyunu başlatma işlemi
- [x] Oda daveti için QR kod gösterimi
- [x] Kamerayla QR tarayıp oda kodunu otomatik doldurma
- [x] Hızlı Quiz için 10 soruluk çevrimiçi oyun akışı, süreli cevaplama ve sunucu tarafında otomatik soru geçişi
- [x] Sunucu tarafında cevap doğrulama ve hız bonuslu puanlama
- [x] Hızlı Quiz sorularını Supabase Cron ile otomatik ilerletme ve çift ilerlemeyi engelleme
- [x] Gizli Kimlik için özel rol/kelime kartları ve gizli oylama
- [x] Oylama sonucu, eleme ve kazananın sunucu tarafında belirlenmesi
- [x] Tüm aktif oyuncular oy verdiğinde Gizli Kimlik oylamasını otomatik sonuçlandırma; host bağlantısına bağımlı olmama
- [x] Anlat Bakalım için iki takımlı, 60 saniyelik turlar, iki tur sonunda bitiş ve sunucu tarafında puanlama
- [x] Anlat Bakalım kelime havuzunu 1.000 karta genişletme ve kolay/orta/zor seçimi
- [x] Çiz Bakalım: 2–8 oyunculu gerçek zamanlı çizim/tahmin oyunu ve 200 kelimelik havuz
- [x] SAKU Arena: 2–8 oyunculu, sekiz farklı parlak 3D-stil karakter, hacimli platform çizimleri, animasyonlu dönen engel, meşaleler ve şelaleler; joystick/WASD kontrolü, zıplama, daralan güvenli alan ve çöken zeminler
- [x] Oyuncu başına 3 can, hasar sonrası 2,5 saniye koruma ve son can bittiğinde eleme
- [x] Arena hareketlerini Supabase Realtime Broadcast ile senkronize etme; eleme ve kazanan kararını sunucu RPC'lerinde tutma
- [x] Web sürümünün GitHub Pages üzerinde yayını
- [x] SAKU Arena için tek kişilik, üç canlı yerel antrenman modu\n- [ ] Anlat Bakalım için gerçek cihazlarda oyun testi
- [ ] Gerçek cihazlarda uçtan uca test

Supabase bilgileri henüz eklenmediyse uygulama önizleme modunda açılır. Gerçek odalar için aşağıdaki sunucu kurulumu tamamlanmalıdır.

## Supabase kurulumu

1. Supabase'te yeni bir proje oluştur.
2. **Authentication → Providers → Anonymous Sign-Ins** özelliğini etkinleştir.
3. Supabase SQL Editor içinde sırasıyla şu dosyaları çalıştır:
   - `supabase/migrations/0001_initial_schema.sql`
   - `supabase/migrations/0002_room_security_and_start.sql`
   - `supabase/migrations/0003_quick_quiz.sql`
   - `supabase/migrations/0004_undercover_game.sql`
   - `supabase/migrations/0005_charades_game.sql`
   - `supabase/migrations/0006_room_presence_and_host_handoff.sql`
   - `supabase/migrations/0007_undercover_disconnect_handling.sql`
   - `supabase/migrations/0008_charades_disconnect_handling.sql`
   - `supabase/migrations/0009_charades_client_recovery.sql`
   - `supabase/migrations/0010_charades_server_timer.sql`
   - `supabase/migrations/0011_quiz_server_timer.sql`
   - `supabase/migrations/0012_undercover_host_independent_resolution.sql`
   - `supabase/migrations/0013_rejoin_existing_room.sql`
   - `supabase/migrations/0014_charades_wrong_answer_penalty.sql`
   - `supabase/migrations/0015_charades_score_realtime.sql`
   - `supabase/migrations/0016_charades_1000_cards_difficulty.sql`
   - `supabase/migrations/0017_charades_no_repeat_turn_advance.sql`
   - `supabase/migrations/0020_remove_nargile_game.sql`
   - `supabase/migrations/0021_quick_quiz_100_general_knowledge.sql`
   - `supabase/migrations/0022_quick_quiz_more_general_knowledge.sql`
   - `supabase/migrations/0023_quick_quiz_more_general_knowledge.sql`
   - `supabase/migrations/0024_quick_quiz_complete_250_questions.sql`
   - `supabase/migrations/0025_quick_quiz_40_unique_questions.sql`
   - `supabase/migrations/0026_quick_quiz_250_questions_check.sql`
   - `supabase/migrations/0027_pictionary_game.sql` (Çiz Bakalım)
   - `supabase/migrations/0028_pictionary_turn_idempotency.sql` (tur geçişinde çift isteği engelleme)
   - `supabase/migrations/0029_quick_quiz_expand_to_350.sql`
   - `supabase/migrations/0030_quick_quiz_expand_to_500.sql`
   - `supabase/migrations/0031_quick_quiz_complete_500_questions.sql`
   - `supabase/migrations/0032_pictionary_expand_to_200_words.sql`
   - `supabase/migrations/0033_arena_survival_game.sql`
   - `supabase/migrations/0034_arena_shared_hazard_seed.sql`
   - `supabase/migrations/0035_arena_disconnect_handling.sql`
   - `supabase/migrations/0036_arena_three_lives.sql`
4. Project Settings → API bölümünden Project URL ve publishable/anon anahtarını al.
5. Uygulamayı şu parametrelerle çalıştır:

```bash
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_PUBLISHABLE_OR_ANON_KEY
```

Web istemcisi yalnızca publishable/anon anahtarı kullanmalıdır. **service_role anahtarı hiçbir koşulda tarayıcıya veya GitHub deposuna eklenmemelidir.**

## Yerel geliştirme

```bash
flutter pub get
flutter analyze
flutter test
```

## Güvenlik

Tablolarda RLS açıktır. Oda yazma işlemleri doğrulanan RPC fonksiyonları üzerinden yürütülür. Oda üyeleri yalnızca üyesi oldukları odanın ve oyuncu listesinin kayıtlarını okuyabilir. `start_room` ve sonraki soru geçişi yalnızca oda sahibi tarafından çağrılabilir. Oyuncu varlığı 15 saniyede bir heartbeat ile güncellenir; 60 saniyeden uzun süre heartbeat göndermeyen oyuncu çevrimdışı işaretlenir. Oda sahibi çevrimdışı kalırsa ilk katılan aktif oyuncuya host yetkisi devredilir. Oyun ekranları heartbeat sonucuna göre host kontrollerini anlık günceller. Uygulama arka plandan döndüğünde önce heartbeat gönderir, ardından oyun durumunu sunucudan yeniler. Aynı anonim oturum korunuyorsa oyuncu oda kodunu yeniden girerek oyun devam ederken veya sonuç ekranındayken kendi üyeliğine tekrar bağlanabilir; yeni oyuncular devam eden oyunlara katılamaz. Gizli Kimlik'te bağlantısı 60 saniyeden uzun kesilen oyuncular oylama çözümlemesinde pasifleştirilir; bu oyuncuların oyları sayılmaz. Anlat Bakalım'da sırası gelen oyuncu çevrimdışıysa veya 60 saniyelik süresi dolduysa, Supabase Cron veritabanı fonksiyonu turu istemcilerden bağımsız ilerletir. Aktif istemciler de güvenli kurtarma RPC'sini kullanabilir; host ayrıca turu manuel bitirebilir. Veritabanı satır kilidi eşzamanlı cron/istemci çağrılarının aynı turu iki kez ilerletmesini önler. Sıra geçişi çevrimdışı oyuncuları atlayıp aktif oyuncu sayısına göre tur sayısını yeniden hesaplar. Oyun ekranında ayrılan oyuncunun üyelik kaydı korunur, böylece mevcut oyun oturumu ve geçmiş veriler bozulmaz. Quiz cevap anahtarı ve Gizli Kimlik rol/kelime kartları istemciye açık tablolarda tutulmaz. Cevap doğrulama, puanlama, rol dağıtımı, oy kaydı ve eleme işlemleri veritabanı RPC fonksiyonlarında yapılır. Gizli Kimlik oyları oyun sonuçlanana kadar diğer oyunculara gösterilmez. Tüm aktif oyuncular oy kullandığında herhangi bir oda üyesi güvenli RPC üzerinden oylamayı sonuçlandırabilir; böylece oda sahibinin bağlantısı kesilse bile oylama kilitlenmez. Anlat Bakalım kartları yalnızca sırası gelen oyuncuya RPC üzerinden verilir; takım puanları sunucuda tutulur ve her oyuncu iki kez anlattığında oyun sunucu tarafında bitirilir. Yanlış kelime için takım puanından 1 puan düşülür (puan sıfırın altına inmez); doğru cevap 1 puan kazandırır, pas puanı değiştirmez. Cron zamanlayıcısı 10 saniyede bir çalışır; bu nedenle Hızlı Quiz soru geçişi ve Anlat Bakalım tur geçişi zaman aşımından sonra en fazla yaklaşık 10 saniye gecikebilir. Üretim öncesinde oda kodu deneme sınırları, kötüye kullanım koruması ve anonim kullanıcı yaşam döngüsü ayrıca sertleştirilmelidir.
