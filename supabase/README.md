# Supabase kurulumu (ODA)

Bu klasördeki SQL migration dosyaları uygulamanın veritabanı şemasını, güvenlik politikalarını ve oyun kurallarını oluşturur.

## Kurulum sırası

**Yeni ve boş bir Supabase projesi** için en kolay yöntem, SQL Editor'da `setup_all.sql` dosyasının tamamını tek seferde çalıştırmaktır. Bu dosya 0001-0017 ve 0020-0028 migration içeriklerini doğru sırayla birleştirir. Nargile Atölyesi'ne ait 0018/0019 migration'ları bilerek dahil edilmemiştir; 0020 migration'ı eski kurulumlarda bu özelliği temizler.

Alternatif olarak yalnızca migration dosyalarını şu sırayla çalıştır:

`0001` → `0002` → `0003` → `0004` → `0005` → `0006` → `0007` → `0008` → `0009` → `0010` → `0011` → `0012` → `0013` → `0014` → `0015` → `0016` → `0017` → `0020` → `0021` → `0022` → `0023` → `0024` → `0025` → `0026` → `0027` → `0028`.

Bu kurulum dosyası yalnızca **boş/yeni proje** içindir. Mevcut canlı veritabanında tekrar çalıştırma; mevcut projelerde yalnızca henüz uygulanmamış migration'lar, migration geçmişi kontrol edilerek uygulanmalıdır.

## Dashboard ayarları

1. Supabase'te yeni bir proje oluştur.
2. Authentication → Sign In / Providers bölümünden **Anonymous Sign-Ins** özelliğini etkinleştir.
3. Yeni proje kurulumunda `setup_all.sql` dosyasını veya migration'ları yukarıdaki sırayla çalıştır. `0010_charades_server_timer.sql` ve `0011_quiz_server_timer.sql`, `pg_cron` uzantısını etkinleştirip zamanlanmış görevleri kaydeder. Supabase Cron/pg_cron özelliği etkin olmalıdır; 10 saniyelik alt-dakika zamanlaması için desteklenen Postgres sürümü gerekir. `0027_pictionary_game.sql` Çiz Bakalım tablolarını ve RPC fonksiyonlarını ekler; `0028_pictionary_turn_idempotency.sql` eşzamanlı tur bitirme isteklerinin sonraki turları atlamasını engeller.
4. Migration'lar Realtime yayın tablolarını kendileri ekler. Supabase Database → Publications bölümünden `rooms`, `room_players`, `game_sessions`, `quiz_scores` ve `charades_scores`, `drawing_strokes`, `drawing_scores` ve `drawing_guesses` tablolarının `supabase_realtime` içinde bulunduğunu doğrula. `0015` migrasyonu özellikle `charades_scores` değişikliklerini canlı yayına ekler; böylece doğru/yanlış cevap puanı diğer telefonlarda anında güncellenir.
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
- Gizli Kimlik oylaması sırasında bağlantısı kesilen oyuncular pasifleştirilir ve bu oyuncuların oyları hesaba katılmaz. Tüm aktif oyuncular oy verdiğinde herhangi bir oda üyesi sonucu güvenli biçimde sonuçlandırabilir; hostun çevrimiçi olması gerekmez. Anlat Bakalım'da bağlantısı kesilen oyuncuların sırası atlanır ve oyun kalan aktif oyuncu sayısına göre tamamlanır. Süresi dolan Anlat Bakalım ve Hızlı Quiz turlarını Supabase Cron, her 10 saniyede bir çalışan veritabanı göreviyle istemcilerden bağımsız ilerletir. Çiz Bakalım'da süre bitişi şu an bağlı istemcilerin güvenli tur bitirme RPC çağrısıyla ilerler; tüm istemciler koparsa otomatik ilerleme garantisi yoktur. Hızlı Quiz soruları da 15 saniyelik süre sonunda aynı şekilde otomatik ilerler; hostun manuel geçiş RPC'si erken veya çift geçişe izin vermez. Aktif istemciler için kurtarma RPC'si de bulunur; host manuel tur bitirme yetkisini korur. Veritabanı satır kilidi aynı turun birden fazla kez ilerletilmesini önler.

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

Flutter istemcisi Supabase Auth, RPC ve Realtime bağlantılarını içerir. `setup_all.sql` yeni ve boş proje için tüm kurulum SQL'ini birleştirir. SQL dosyası henüz gerçek bir Supabase projesinde çalıştırılıp uçtan uca doğrulanmadı; önce ayrı bir test projesinde denenmelidir.
