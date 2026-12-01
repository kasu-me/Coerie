import 'dart:io';

import 'package:coerie/core/router/app_router.dart';
import 'package:coerie/core/router/misskey_link_resolver.dart';
import 'package:coerie/data/local/hive_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// misskey_link_resolver.dart の遷移先テンプレートが、実際のルート定義と
/// 噛み合っているかのテスト。
///
/// テンプレートの書き損じがあると、実装済みの画面なのにリンクがブラウザに
/// 落ちる（逆に予約パスが既存ルートに吸われると誤った画面が開く）ため、
/// 実際の GoRouter で突き合わせる。
void main() {
  const local = 'misskey.example';
  late Directory dir;
  late ProviderContainer container;
  late GoRouter router;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('coerie_link_route_test');
    await HiveService.debugInitAt(dir.path);
    container = ProviderContainer();
    router = container.read(routerProvider);
  });

  tearDownAll(() async {
    container.dispose();
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // Windows ではファイルハンドルが残り削除できないことがある。一時ディレクトリなので放置。
    }
  });

  /// link_navigation.dart の判定と同じ条件。
  bool opensInApp(String path) {
    final link = resolveMisskeyLink(
      Uri.parse('https://$local$path'),
      localHost: local,
    );
    if (link == null) return false;
    final match = router.configuration.findMatch(Uri.parse(link.location));
    return !match.isError && match.fullPath == link.routeTemplate;
  }

  test('実装済みの画面へのリンクはアプリ内で開く', () {
    const paths = [
      '/notes/9abc',
      '/notes/9abc/reactions',
      '/@alice',
      '/@alice@remote.example',
      '/@alice/notes',
      '/@alice/clips',
      '/@alice/pages',
      '/@alice/gallery',
      '/@alice/pages/my-page',
      '/clips/c1',
      '/gallery',
      '/gallery/g1',
      '/gallery/new',
      '/gallery/g1/edit',
      '/pages',
      '/pages/new',
      '/pages/edit/p1',
      '/tags/misskey',
      '/search?q=hello',
      '/announcements',
      '/channels',
      '/channels/c1',
      '/my/notifications',
      '/my/favorites',
      '/my/clips',
      '/my/lists',
      '/my/antennas',
      '/my/drive',
      '/timeline',
      '/timeline/list/l1',
      '/timeline/antenna/a1',
      '/chat',
      '/chat/user/u1',
      '/chat/room/r1',
    ];
    for (final path in paths) {
      expect(opensInApp(path), isTrue, reason: path);
    }
  });

  test('未実装の画面へのリンクはブラウザで開く（既存ルートに吸われない）', () {
    const paths = [
      '/channels/new',
      '/channels/c1/edit',
      '/announcements/an1',
      '/@alice/followers',
      '/my/antennas/create',
      '/my/antennas/a1',
      '/my/lists/l1',
      '/list/l1',
      '/play/f1',
      '/settings',
      '/settings/profile',
      '/reversi',
    ];
    for (final path in paths) {
      expect(opensInApp(path), isFalse, reason: path);
    }
  });
}
