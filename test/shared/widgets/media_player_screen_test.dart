// 動画の読み込みを差し替えるためだけに使うので、依存には追加しない。
// ignore_for_file: depend_on_referenced_packages
import 'package:chewie/chewie.dart';
import 'package:coerie/shared/widgets/media_player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  _FakeVideoPlayerPlatform(this.videoSize);

  final Size videoSize;

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 41),
      size: videoSize,
    ),
  );
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}

void main() {
  const navigationBarHeight = 48.0;

  Future<void> pumpPlayer(
    WidgetTester tester, {
    required Size screen,
    required Size video,
    bool isAudio = false,
    String title = 'video.mp4',
  }) async {
    VideoPlayerPlatform.instance = _FakeVideoPlayerPlatform(video);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = screen;
    tester.view.padding = const FakeViewPadding(
      top: 38,
      bottom: navigationBarHeight,
    );
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaPlayerScreen(
          url: 'https://example.com/video.mp4',
          title: title,
          isAudio: isAudio,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  // 再生位置の監視や操作ボタンの自動非表示のタイマーを残さない。
  Future<void> disposePlayer(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('横長動画は画面全体の中央に表示される', (tester) async {
    await pumpPlayer(
      tester,
      screen: const Size(393, 895),
      video: const Size(1920, 1080),
    );
    final rect = tester.getRect(find.byType(Chewie));
    expect(rect.center.dy, moreOrLessEquals(895 / 2));
    expect(rect.width, 393);

    // AppBar やステータスバーの余白の分だけ、動画内のメニューが下にずれない。
    final menu = find.descendant(
      of: find.byType(Chewie),
      matching: find.byIcon(Icons.more_vert),
    );
    expect(tester.getRect(menu).top - rect.top, lessThan(24));
    await disposePlayer(tester);
  });

  for (final (screen, video) in const [
    (Size(393, 895), Size(1080, 2400)),
    (Size(393, 700), Size(1080, 1920)),
    (Size(895, 393), Size(1920, 1080)),
  ]) {
    testWidgets('画面に収まらない動画は AppBar やナビゲーションバーと重ならない ($screen)', (
      tester,
    ) async {
      await pumpPlayer(tester, screen: screen, video: video);
      final rect = tester.getRect(find.byType(Chewie));
      final appBar = tester.getRect(find.byType(AppBar));
      expect(rect.top, greaterThanOrEqualTo(appBar.bottom - 0.01));
      expect(
        rect.bottom,
        lessThanOrEqualTo(screen.height - navigationBarHeight + 0.01),
      );
      expect(rect.center.dx, moreOrLessEquals(screen.width / 2));
      await disposePlayer(tester);
    });
  }

  testWidgets('音声の再生画面は画面全体の中央に表示される', (tester) async {
    await pumpPlayer(
      tester,
      screen: const Size(393, 895),
      video: Size.zero,
      isAudio: true,
    );
    final rect = tester.getRect(find.byType(SingleChildScrollView));
    expect(rect.center.dy, moreOrLessEquals(895 / 2));
    expect(tester.getRect(find.byType(Chewie)).width, 393);

    final menu = find.descendant(
      of: find.byType(Chewie),
      matching: find.byIcon(Icons.more_vert),
    );
    expect(
      tester.getRect(menu).top - tester.getRect(find.byType(Chewie)).top,
      lessThan(24),
    );
    await disposePlayer(tester);
  });

  testWidgets('音声の再生画面は横向きで高さが足りなくてもバーと重ならない', (tester) async {
    await pumpPlayer(
      tester,
      screen: const Size(895, 393),
      video: Size.zero,
      isAudio: true,
      title: '長いタイトル' * 30,
    );
    final rect = tester.getRect(find.byType(SingleChildScrollView));
    final appBar = tester.getRect(find.byType(AppBar));
    expect(rect.top, greaterThanOrEqualTo(appBar.bottom - 0.01));
    expect(rect.bottom, lessThanOrEqualTo(393 - navigationBarHeight + 0.01));
    await disposePlayer(tester);
  });
}
