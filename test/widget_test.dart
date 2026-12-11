import 'package:flutter_test/flutter_test.dart';

import 'package:medialog_photo/main.dart';

void main() {
  testWidgets('application displays the photo workspace', (tester) async {
    await tester.pumpWidget(const MedialogPhotoApp());
    await tester.pump();

    expect(find.text('Медиалог Фото'), findsOneWidget);
    expect(find.text('Сделать фото'), findsOneWidget);
    expect(find.text('КОРРЕКЦИЯ'), findsOneWidget);
  });
}
