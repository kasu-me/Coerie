import 'package:coerie/core/router/misskey_link_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// リンクをアプリ内画面へ振り分ける判定のテスト。
///
/// ここで見るのは URL → 遷移先の変換だけ。遷移先ルートが実装済みかどうかの
/// 判定は GoRouter 側で行う（link_navigation.dart）。
void main() {
  const local = 'misskey.example';

  AppLink? linkOf(String url, {String? localHost}) =>
      resolveMisskeyLink(Uri.parse(url), localHost: localHost);
  String? locationOf(String url, {String? localHost}) =>
      linkOf(url, localHost: localHost)?.location;

  group('どのサーバでも開くもの（他サーバ）', () {
    test('クリップURLはホスト付きでクリップ画面へ', () {
      expect(
        linkOf('https://misskey.io/clips/9abc'),
        const AppLink('/clips/:clipId', '/clips/9abc?host=misskey.io'),
      );
    });

    test('ギャラリー投稿URLはホスト付きで詳細画面へ', () {
      expect(
        locationOf('https://misskey.io/gallery/9xyz'),
        '/gallery/9xyz?host=misskey.io',
      );
    });

    test('末尾スラッシュは無視する', () {
      expect(
        locationOf('https://misskey.io/gallery/9xyz/'),
        '/gallery/9xyz?host=misskey.io',
      );
    });

    test('他サーバのギャラリー新規投稿・一覧URLは対象外', () {
      expect(locationOf('https://misskey.io/gallery/new'), isNull);
      expect(locationOf('https://misskey.io/gallery'), isNull);
    });

    test('ページURLは name + username 解決ルートへ', () {
      expect(
        linkOf('https://misskey.io/@alice/pages/my-page'),
        const AppLink(
          '/pages/by-name/:username/:pageName',
          '/pages/by-name/alice/my-page?host=misskey.io',
        ),
      );
    });

    test('acct にホストが含まれる場合はそのホストを見に行く', () {
      expect(
        locationOf('https://example.com/@alice@misskey.io/pages/my-page'),
        '/pages/by-name/alice/my-page?host=misskey.io',
      );
    });

    test('ページ名にURLで使えない文字があればエスケープする', () {
      expect(
        locationOf('https://misskey.io/@alice/pages/日記 1'),
        '/pages/by-name/alice/%E6%97%A5%E8%A8%98%201?host=misskey.io',
      );
    });

    test('他サーバのノート・プロフィールは対象外', () {
      expect(
        locationOf('https://misskey.io/notes/9abc', localHost: local),
        isNull,
      );
      expect(locationOf('https://misskey.io/@alice', localHost: local), isNull);
    });
  });

  group('自サーバ', () {
    String? localOf(String path) =>
        locationOf('https://$local$path', localHost: local);

    test('クリップ・ギャラリー・ページは host クエリを付けない（認証付きで開く）', () {
      expect(localOf('/clips/9abc'), '/clips/9abc');
      expect(localOf('/gallery/9xyz'), '/gallery/9xyz');
      expect(localOf('/@alice/pages/my-page'), '/pages/by-name/alice/my-page');
    });

    test('ホストの大文字小文字は区別しない', () {
      expect(
        locationOf('https://Misskey.Example/notes/9abc', localHost: local),
        '/note/9abc',
      );
    });

    test('ノートURLは詳細画面へ（タブ指定も詳細画面）', () {
      expect(
        linkOf('https://$local/notes/9abc', localHost: local),
        const AppLink('/note/:noteId', '/note/9abc'),
      );
      expect(localOf('/notes/9abc/reactions'), '/note/9abc');
    });

    test('プロフィールURLは acct ルートへ', () {
      expect(
        linkOf('https://$local/@alice', localHost: local),
        const AppLink('/acct/:acct', '/acct/alice'),
      );
      expect(localOf('/@alice@remote.example'), '/acct/alice%40remote.example');
      expect(localOf('/@alice/notes'), '/acct/alice');
    });

    test('プロフィールのタブ', () {
      expect(
        linkOf('https://$local/@alice/clips', localHost: local),
        const AppLink('/acct/:acct/clips', '/acct/alice/clips'),
      );
      expect(
        linkOf('https://$local/@alice/followers', localHost: local),
        const AppLink('/acct/:acct/followers', '/acct/alice/followers'),
      );
      expect(localOf('/@alice/unknown-tab'), isNull);
    });

    test('ハッシュタグ・検索は検索画面へ', () {
      expect(localOf('/tags/misskey'), '/search?tab=1&q=misskey');
      expect(localOf('/search?q=hello'), '/search?tab=0&q=hello');
      expect(localOf('/search?q=bob&type=user'), '/search?tab=2&q=bob');
    });

    test('/my/... は既存の画面へ', () {
      expect(localOf('/my/notifications'), '/notifications');
      expect(localOf('/my/favorites'), '/favorites');
      expect(localOf('/my/clips'), '/clips');
      expect(localOf('/my/lists'), '/list');
      expect(localOf('/my/antennas'), '/antenna');
      expect(localOf('/my/drive'), '/drive');
    });

    test('タイムラインURLはリスト・アンテナ画面へ', () {
      expect(localOf('/timeline/list/l1'), '/list/l1');
      expect(localOf('/timeline/antenna/a1'), '/antenna/a1');
    });

    test('チャットは DM 画面へ', () {
      expect(localOf('/chat'), '/dm');
      expect(localOf('/chat/user/u1'), '/dm/user/u1');
      expect(localOf('/chat/room/r1'), '/dm/room/r1');
    });

    test('ページ・ギャラリーの作成・編集', () {
      expect(localOf('/pages/new'), '/pages/new');
      expect(localOf('/pages/edit/p1'), '/pages/p1/edit');
      expect(localOf('/gallery/new'), '/gallery/new');
      expect(localOf('/gallery/g1/edit'), '/gallery/g1/edit');
    });

    test('固定セグメントは :id より優先される（予約パスが詳細画面に吸われない）', () {
      expect(
        linkOf('https://$local/channels/new', localHost: local),
        const AppLink('/channels/new', '/channels/new'),
      );
      expect(
        linkOf('https://$local/channels/c1', localHost: local),
        const AppLink('/channels/:channelId', '/channels/c1'),
      );
    });

    test('未実装の画面も予約パスへ変換する', () {
      expect(
        linkOf('https://$local/play/f1', localHost: local),
        const AppLink('/play/:flashId', '/play/f1'),
      );
      expect(localOf('/list/l1'), '/public-list/l1');
      expect(localOf('/settings/profile'), '/server-settings/profile');
    });

    test('対象外のURL', () {
      expect(localOf('/'), isNull);
      expect(localOf('/admin/users'), isNull);
      expect(localOf('/miauth/abc'), isNull);
    });

    test('localHost が null（設定で無効）なら自サーバ向けルールは使わない', () {
      expect(locationOf('https://$local/notes/9abc'), isNull);
      // どのサーバでも開くルールは localHost に関係なく適用される
      expect(
        locationOf('https://$local/clips/9abc'),
        '/clips/9abc?host=$local',
      );
    });
  });

  group('対象外', () {
    test('無関係なURLは null', () {
      expect(locationOf('https://example.com/foo/bar'), isNull);
    });

    test('http/https 以外のスキームは null', () {
      expect(locationOf('coerie://auth/clips/9abc'), isNull);
    });
  });
}
