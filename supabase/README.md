# Supabase kurulumu (ODA)

Bu klasördeki SQL migration dosyaları uygulamanın veritabanı şemasını, güvenlik politikalarını ve oyun kurallarını oluşturur.

## Kurulum sırası

Supabase projesinin SQL Editor bölümünde dosyaları sırayla çalıştır:

1. `migrations/0001_initial_schema.sql`
2. `migrations/0002_room_security_and_start.sql`
3. `migrations/0003_quick_quiz.sql`
4. `migrations/0004_undercover_game.sql`
5. `migrations/0005_charades_game.sql`
6. `migrations/0006_room_presence_and_host_handoff.sql`
7. `migrations/0007_undercover_disconnect_handling.sql`
8. `migrations/0008_charades_disconnect_handling.sql`
9. `migrations/0009_charades_client_recovery.sql`
10. `migrations/0010_charades_server_timer.sql`
11. `migrations/0011_quiz_server_timer.sql`
12. `migrations/0012_undercover_host_independent_resolution.sql`
13. `migrations/0013_rejoin_existing_room.sql`
14. `migrations/0014_charades_wrong_answer_penalty.sql`
15. `migrations/0015_charades_score_realtime.sql`
16. `migrations/0016_charades_1000_cards_difficulty.sql`
17. `migrations/0017_charades_no_repeat_turn_advance.sql`
18. `migrations/0018_nargile_race_game.sql`

## Dashboard ayarları

1. Supabase'te yeni bir proje oluştur.
2. Authentication → Sign In / Providers bölümünden **Anonymous Sign-Ins** özelliğini etkinleştir.
3. SQL migration dosyalarını yukarıdaki sırayla çalıştır. `0010_charades_server_timer.sql`, `pg_cron` uzantısını etkinleştirir ve `oda-charades-turn-advance` adlı 10 saniyelik görevi kaydeder. `0011_quiz_server_timer.sql`, aynı uzantıyı kullanarak `oda-quick-quiz-question-advance` görevini kaydeder. Supabase Cron/pg_cron özelliği etkin olmalıdır; 10 saniyelik alt-dakika zamanlaması için Supabase dokümantasyonunda belirtilen desteklenen Postgres sürümü (15.1.1.61 veya üzeri) gerekir.
4. Migration'lar Realtime yayın tablolarını kendileri ekler. Supabase Database → Publications bölümünden `rooms`, `room_players`, `game_sessions`, `quiz_scores` ve `charades_scores` tablolarının `supabase_realtime` içinde bulunduğunu doğrula. `0015` migrasyonu özellikle `charades_scores` değişikliklerini canlı yayına ekler; böylece doğru/yanlış cevap puanı diğer telefonlarda anında güncellenir.
5. Project Settings → API bölümünden Project URL ve publishable/anon key değerlerini al.
6. Bu iki değeri Flutter derlemesine `SUPABASE_URL` ve `SUPABASE_ANON_KEY` olarak aktar.

## Güvenlik ve oyun davranışı

- Service role key kesinlikle mobil uygulamaya veya herkese açık GitHub deposuna konulmaz.
- İstemci yalnızca publishable/anon key kullanır.
- Oda oluşturma, katılma, oy başlatma ve oyun puanlama işlemleri sunucu tarafı RPC fonksiyonlarıyla doğrulanır.
- Gizli Kimlik rol/kelimeleri ve Anlat Bakalım kartları doğrudan istemci tablosu sorgularına açık değildir.
- Anlat Bakalım'da 100 temel kelime × 10 niteleyici ile 1.000 benzersiz kart üretilir. Oda sahibi oyun başlamadan kolay, orta, zor veya karışık zorluk seçer. Oyun içindeki kart aksiyonları kullanılan kart kimliklerini kaydederek tekrar seçilmesini önler.
- Anlat Bakalım'da doğru cevap +1 puan, yanlış kelime -1 puandır; takım puanı sıfırın altına düşmez. Pas puanı değiştirmez. Her oyuncu iki tur tamamladığında oyun biter.
- Oyuncu istemcisi her 15 saniyede heartbeat gönderir; 60 saniyelik zaman aşımından sonra çevrimdışı sayılır.
- Uygulama arka plandan döndüğünde istemci heartbeat gönderip oyun durumunu yeniden sorgular. Aynı anonim Auth oturumu korunuyorsa `join_room` mevcut oyuncunun bağlantısını tekrar etkinleştirir ve devam eden/bitmiş oyuna geri dönmesini sağlar. Yeni oyuncular başlamış oyuna katılamaz.
- Oda sahibi çevrimdışı olursa heartbeat gönderen aktif oyunculardan en erken katılan kişiye host yetkisi aktarılır.
- Gizli Kimlik oylaması sırasında bağlantısı kesilen oyuncular pasifleştirilir ve bu oyuncuların oyları hesaba katılmaz. Tüm aktif oyuncular oy verdiğinde herhangi bir oda üyesi sonucu güvenli biçimde sonuçlandırabilir; hostun çevrimiçi olması gerekmez. Anlat Bakalım'da bağlantısı kesilen oyuncuların sırası atlanır ve oyun kalan aktif oyuncu sayısına göre tamamlanır. Süresi dolan turu Supabase Cron, her 10 saniyede bir çalışan veritabanı göreviyle istemcilerden bağımsız ilerletir. Hızlı Quiz soruları da 15 saniyelik süre sonunda aynı şekilde otomatik ilerler; hostun manuel geçiş RPC'si erken veya çift geçişe izin vermez. Aktif istemciler için kurtarma RPC'si de bulunur; host manuel tur bitirme yetkisini korur. Veritabanı satır kilidi aynı turun birden fazla kez ilerletilmesini önler.

## Zamanlayıcıyı doğrulama

Migration uygulandıktan sonra SQL Editor'da şu sorguyla görevin kaydedildiğini kontrol edebilirsin:

```sql
select jobid, jobname, schedule, active
from cron.job
where jobname in ('oda-charades-turn-advance', 'oda-quick-quiz-question-advance');
```

Son çalışmaları görmek için:

```sql
select jobid, status, start_time, end_time, return_message
from cron.job_run_details
where jobid in (
  select jobid from cron.job
  where jobname in ('oda-charades-turn-advance', 'oda-quick-quiz-question-advance')
)
order by start_time desc
limit 10;
```

## Mevcut durum

Flutter istemcisi Supabase Auth, RPC ve Realtime bağlantılarını içerir. Ancak bu migration'lar henüz gerçek bir Supabase projesinde çalıştırılıp uçtan uca doğrulanmadı. Gerçek cihaz testi için önce bu kurulumun yapılması gerekir.
