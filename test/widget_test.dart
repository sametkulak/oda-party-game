import 'package:flutter_test/flutter_test.dart';
import 'package:oda_party_game/main.dart';

void main() {
  testWidgets('SAKU ana ekrani acilir', (tester) async {
    await tester.pumpWidget(const OdaApp());
    expect(find.text('SAKU'), findsOneWidget);
    expect(find.text('Oyun başlasın! 🎉'), findsOneWidget);
    expect(find.text('Yeni oda oluştur'), findsOneWidget);
    expect(find.text('Oda koduyla katıl'), findsOneWidget);
  });
}
