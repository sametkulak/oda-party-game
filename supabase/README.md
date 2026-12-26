# Supabase kurulumu (ODA)

Bu klasördeki `migrations/0001_initial_schema.sql` dosyasını Supabase projesinin SQL Editor bölümünde çalıştır.

## Dashboard ayarları
1. Supabase'de yeni bir proje oluştur.
2. Authentication > Sign In / Providers bölümünden Anonymous Sign-Ins özelliğini etkinleştir.
3. SQL Editor'de migration dosyasını çalıştır.
4. Database > Replication / Publications bölümünden `rooms`, `room_players` ve `game_sessions` tablolarını Realtime yayınına ekle.
5. Project Settings > API bölümündeki Project URL ve publishable (anon) key değerlerini uygulama yapılandırmasına aktar.

## Güvenlik
- Service role key kesinlikle mobil uygulamaya veya herkese açık GitHub deposuna konulmaz.
- İstemci yalnızca publishable/anon key kullanır.
- Oda oluşturma ve katılma işlemleri doğrulanan RPC fonksiyonları üzerinden yapılır.
- Gizli oyun rolleri/kelimeleri herkese açık oda satırına yazılmaz; oyun başına oyuncuya özel veri tasarlanmalıdır.

## Mevcut durum
SQL şeması ilk oda/oyuncu altyapısını hazırlar. Flutter uygulamasına Supabase Auth, RPC çağrıları ve Realtime abonelikleri henüz bağlanmamıştır.
