import 'package:flutter_test/flutter_test.dart';
import 'package:komik_reader/main.dart';

void main() {
  testWidgets('KomikReaderApp renders navigation bar', (WidgetTester tester) async {
    await tester.pumpWidget(const KomikReaderApp());
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Sources'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });
}
