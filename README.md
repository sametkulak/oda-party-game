# ODA

ODA, iOS ve Android kullanıcılarının aynı internet odasında birlikte oynayabildiği mobil parti oyunu platformudur.

## Ürün hedefi
- 2–20 oyuncu
- QR kod veya oda koduyla katılım
- iOS ve Android arasında çapraz platform oyun
- İlk oyunlar: Hızlı Quiz, Gizli Kimlik, Anlat Bakalım

## Teknoloji
- Flutter / Dart
- Supabase (Auth, PostgreSQL, Realtime)
- QR katılımı
- GitHub Actions ile otomatik analiz ve test

## Durum
İlk Flutter arayüz iskeleti eklendi. Şu an oda oluşturma ve katılma ekranları yerel demo akışıdır. Gerçek oda yönetimi, QR doğrulaması, oyuncu senkronizasyonu ve oyun oturumları Supabase bağlantısı eklendiğinde çalışacaktır.

## Geliştirme
Flutter SDK kurulu bir ortamda:
```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

## Güvenlik notu
Supabase service-role anahtarı veya başka bir gizli anahtar istemci uygulamasına eklenmemelidir. İstemci tarafında yalnızca publishable/anon anahtarı kullanılmalı ve tablolar Row Level Security ile korunmalıdır.
