import 'package:coerie/data/models/drive_file_model.dart';
import 'package:coerie/shared/widgets/image_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DriveFileModel file(int i) => DriveFileModel(
    id: '$i',
    name: '$i.png',
    type: 'image/png',
    url: 'https://example.com/$i.png',
    size: 1,
  );

  Future<void> pumpViewer(WidgetTester tester, int count) => tester.pumpWidget(
    MaterialApp(home: ImageViewerScreen(files: List.generate(count, file))),
  );

  // 読み込み中のインジケーターが回り続けるため pumpAndSettle は使えない。
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Matrix4 transform(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
      .transformationController!
      .value;

  Future<void> swipe(WidgetTester tester, Offset step, int steps) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PageView)),
    );
    for (var i = 0; i < steps; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(step);
    }
    await gesture.up();
    await settle(tester);
  }

  Future<void> pinchOut(WidgetTester tester) async {
    final center = tester.getCenter(find.byType(PageView));
    final a = await tester.startGesture(center - const Offset(0, 40));
    final b = await tester.startGesture(center + const Offset(0, 40));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await a.moveBy(const Offset(0, -10));
      await b.moveBy(const Offset(0, 10));
    }
    await a.up();
    await b.up();
    await settle(tester);
  }

  testWidgets('等倍では画像をスワイプしても動かない', (tester) async {
    await pumpViewer(tester, 1);
    await swipe(tester, const Offset(0, 20), 10);
    expect(transform(tester), Matrix4.identity());
    await swipe(tester, const Offset(-20, 0), 10);
    expect(transform(tester), Matrix4.identity());
  });

  testWidgets('ゆっくりしたスワイプでページが切り替わる', (tester) async {
    await pumpViewer(tester, 3);
    await swipe(tester, const Offset(-10, 0), 50);
    expect(find.text('2 / 3'), findsOneWidget);
  });

  testWidgets('最初の移動量が大きい素早いスワイプでもページが切り替わる', (tester) async {
    await pumpViewer(tester, 3);
    await swipe(tester, const Offset(-60, 0), 10);
    expect(find.text('2 / 3'), findsOneWidget);
  });

  testWidgets('ピンチで拡大でき、拡大中のスワイプは画像の移動になる', (tester) async {
    await pumpViewer(tester, 3);
    await pinchOut(tester);
    final zoomed = transform(tester).clone();
    expect(zoomed.getMaxScaleOnAxis(), greaterThan(1.5));

    await swipe(tester, const Offset(-10, 0), 10);
    expect(
      transform(tester).getTranslation().x,
      lessThan(zoomed.getTranslation().x),
    );
    expect(find.text('1 / 3'), findsOneWidget);
  });
}
