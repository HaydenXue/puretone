import 'package:flutter_test/flutter_test.dart';
import 'package:melune_prism_lab/main.dart';

void main() {
  testWidgets('MELUNE Prism Lab boots 3-screen prototype and switches tracks/styles cleanly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MelunePrismLabApp());
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('现在就听'), findsOneWidget);
    expect(find.text('Star Stealer (Acoustic)'), findsWidgets);
    expect(find.text('浸润'), findsOneWidget);
    expect(find.text('鲜明'), findsOneWidget);
    expect(find.text('柔雾'), findsOneWidget);
    expect(find.text('极简'), findsOneWidget);

    // Switch ColorStyle to vivid
    await tester.tap(find.text('鲜明'));
    await tester.pump(const Duration(milliseconds: 250));

    // Switch to NowPlaying tab
    await tester.tap(find.text('正在播放'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('音质音效抽屉'), findsOneWidget);

    // Open iOS 27 SnapSheet audio drawer
    await tester.tap(find.text('音质音效抽屉'));
    await tester.pumpAndSettle();
    expect(find.text('音质音效 & Prism 抽屉（iOS 27 SnapSheet）'), findsOneWidget);
  });
}
