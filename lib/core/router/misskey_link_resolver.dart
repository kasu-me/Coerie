/// Misskey Web の URL をアプリ内の遷移先に変換する。
///
/// ここで返した遷移先は、アプリに [AppLink.routeTemplate] と完全に同じ path の
/// ルートが登録されているときだけ使われる（判定は `link_navigation.dart`）。
/// そのため未実装の画面についても遷移先パスを先に予約しておき、
/// 将来その path で GoRoute を追加すればリンクが自動でアプリ内に開くようにしている。
/// 予約パスはルート追加時にそのまま使うこと（変える場合はこのファイルも直す）。
library;

/// アプリ内で開くリンクの遷移先。
class AppLink {
  /// 遷移先 GoRoute の path（親ルートからの連結後）。
  ///
  /// 単に location がどこかのルートにマッチするかではなくテンプレートの一致まで
  /// 見るのは、`/channels/new` のような予約パスが既存の `/channels/:channelId` に
  /// 吸われて「new」というIDの詳細画面を開いてしまうのを防ぐため。
  final String routeTemplate;

  /// `context.push` に渡す location。
  final String location;

  const AppLink(this.routeTemplate, this.location);

  @override
  bool operator ==(Object other) =>
      other is AppLink &&
      other.routeTemplate == routeTemplate &&
      other.location == location;

  @override
  int get hashCode => Object.hash(routeTemplate, location);

  @override
  String toString() => 'AppLink($routeTemplate -> $location)';
}

/// [uri] をアプリ内の遷移先に変換する。対応しないURLなら null。
///
/// [localHost] はアクティブアカウントのホスト。これと一致するURLだけを
/// 自サーバのリンクとして広く変換する。null なら自サーバ扱いのルールは使わない
/// （設定でアプリ内表示を無効にした場合など）。
///
/// クリップ・ギャラリー・ページは、他サーバのURLでも未認証APIで閲覧できるため
/// [localHost] に関係なく変換する。
AppLink? resolveMisskeyLink(Uri uri, {String? localHost}) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  // 末尾スラッシュ等で生じる空セグメントは無視する
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final isLocal =
      localHost != null &&
      localHost.isNotEmpty &&
      (uri.host.toLowerCase() == localHost.toLowerCase() ||
          uri.authority.toLowerCase() == localHost.toLowerCase());

  for (final rule in _anyHostRules) {
    final params = _match(rule.pattern, segments);
    if (params == null) continue;
    final link = rule.build(params, uri, isLocal);
    if (link != null) return link;
  }

  if (!isLocal) return null;

  for (final rule in _localRules) {
    final params = _match(rule.pattern, segments);
    if (params == null) continue;
    final link = rule.build(params, uri, isLocal);
    if (link != null) return link;
  }
  return null;
}

// ─── ルール定義 ────────────────────────────────────────────────────────────

typedef _Builder =
    AppLink? Function(Map<String, String> p, Uri uri, bool isLocal);

class _Rule {
  /// Misskey 側の path。`:name` はセグメント全体、`@:name` は `@` 始まりの
  /// セグメントの残りを取り出す。
  final String pattern;
  final _Builder build;
  const _Rule(this.pattern, this.build);
}

/// どのサーバのURLでも変換するルール。
///
/// 他サーバの場合、遷移先はそのホストのAPIを未認証で参照する必要があるため
/// `host` クエリを付ける。自サーバなら付けず、認証付きで開かせる
/// （非公開クリップ等も見られるようにするため）。
final _anyHostRules = <_Rule>[
  _Rule(
    'clips/:clipId',
    (p, uri, isLocal) =>
        _toQ('/clips/:clipId', p, query: _hostQuery(uri.host, isLocal)),
  ),
  _Rule('gallery/:postId', (p, uri, isLocal) {
    // 'new' は投稿画面のURL。詳細としては扱わず、自サーバなら後段のルールに任せる
    if (p['postId'] == 'new') return null;
    return _toQ('/gallery/:postId', p, query: _hostQuery(uri.host, isLocal));
  }),
  // `@user@example.com` 形式ならページの実体はそのリモート側にあるため、
  // URLのホストではなく acct 側のホストを見に行く。
  _Rule('@:acct/pages/:pageName', (p, uri, isLocal) {
    final (username, acctHost) = _splitAcct(p['acct']!);
    if (username.isEmpty) return null;
    final host = acctHost ?? uri.host;
    final query = acctHost == null
        ? _hostQuery(uri.host, isLocal)
        : <String, String>{'host': acctHost};
    if (host.isEmpty) return null;
    return _toQ('/pages/by-name/:username/:pageName', {
      'username': username,
      'pageName': p['pageName']!,
    }, query: query);
  }),
];

/// 自サーバのURLだけに適用するルール。
///
/// Misskey Web のルート定義（packages/frontend/src/router.definition.ts）に沿って
/// 列挙している。「予約」と書いたものはアプリ側が未実装で、その path の
/// GoRoute が追加されるまではブラウザで開く。
///
/// 次のURLは意図的に対象外（常にブラウザ）:
/// - 管理画面（/admin/...）、認証フロー（/miauth, /auth, /oauth, /authorize-follow）
///   、共有受け口（/share）: ブラウザでの操作を前提とした画面のため
/// - 開発・管理系ツール（/api-console, /scratchpad, /debug, /preview,
///   /theme-editor, /registry, /install-extensions, /custom-emojis-manager,
///   /avatar-decorations, /invite, /ads, /lookup）とミニゲーム（/clicker,
///   /drop-and-fusion, /bubble-game）: モバイルクライアントで再実装する見込みが薄い
/// - サーバのトップ（/）: 「このサーバを見て」という紹介目的のリンクが多く、
///   ホームタイムラインに飛ばすと意図とずれるため
///
/// 並び順はマッチの優先順。`new` などの固定セグメントは `:id` より前に置くこと。
final _localRules = <_Rule>[
  // ---- ノート ----
  _Rule('notes/:noteId', (p, _, _) => _to('/note/:noteId', p)),
  // /notes/:id/(replies|renotes|reactions) などのタブ指定は詳細画面にまとめる
  _Rule('notes/:noteId/:tab', (p, _, _) => _to('/note/:noteId', p)),

  // ---- ユーザー ----
  _Rule('@:acct', (p, _, _) => _to('/acct/:acct', p)),
  _Rule('@:acct/:tab', (p, _, _) {
    final tab = p['tab']!;
    // Misskey の /@user/notes・/@user/home はプロフィールの初期タブと同じ
    if (tab == 'notes' || tab == 'home') return _to('/acct/:acct', p);
    if (!_userTabs.contains(tab)) return null;
    return _to('/acct/:acct/$tab', p);
  }),

  // ---- 検索・タグ ----
  _Rule(
    'tags/:tag',
    (p, _, _) => _toQ('/search', const {}, query: {'tab': '1', 'q': p['tag']!}),
  ),
  _Rule('search', (_, uri, _) {
    final q = uri.queryParameters['q'];
    // Misskey の検索画面は type=user でユーザー検索になる
    final tab = uri.queryParameters['type'] == 'user' ? '2' : '0';
    return _toQ(
      '/search',
      const {},
      query: {'tab': tab, if (q != null && q.isNotEmpty) 'q': q},
    );
  }),
  _Rule('user-tags/:tag', (p, _, _) => _to('/user-tags/:tag', p)), // 予約
  _Rule('explore', (_, _, _) => _to('/explore')), // 予約
  // ---- お知らせ ----
  _Rule('announcements', (_, _, _) => _to('/announcements')),
  // 既存の /announcement/:id はお知らせ本体を extra で受け取る前提なので、
  // ID だけで開ける画面は別の path で予約する
  _Rule(
    'announcements/:announcementId',
    (p, _, _) => _to('/announcements/:announcementId', p),
  ), // 予約
  // ---- チャンネル ----
  _Rule('channels', (_, _, _) => _to('/channels')),
  _Rule('channels/new', (_, _, _) => _to('/channels/new')), // 予約
  _Rule('channels/:channelId', (p, _, _) => _to('/channels/:channelId', p)),
  _Rule(
    'channels/:channelId/edit',
    (p, _, _) => _to('/channels/:channelId/edit', p),
  ), // 予約
  // ---- ページ（閲覧は _anyHostRules）----
  _Rule('pages', (_, _, _) => _to('/pages')),
  _Rule('pages/new', (_, _, _) => _to('/pages/new')),
  _Rule('pages/edit/:pageId', (p, _, _) => _to('/pages/:pageId/edit', p)),

  // ---- ギャラリー（閲覧は _anyHostRules）----
  _Rule('gallery', (_, _, _) => _to('/gallery')),
  _Rule('gallery/new', (_, _, _) => _to('/gallery/new')),
  _Rule('gallery/:postId/edit', (p, _, _) => _to('/gallery/:postId/edit', p)),

  // ---- Play（予約）----
  _Rule('play', (_, _, _) => _to('/play')),
  _Rule('play/new', (_, _, _) => _to('/play/new')),
  _Rule('play/:flashId', (p, _, _) => _to('/play/:flashId', p)),
  _Rule('play/:flashId/edit', (p, _, _) => _to('/play/:flashId/edit', p)),

  // ---- 自分用の画面（/my/...）----
  _Rule('my/notifications', (_, _, _) => _to('/notifications')),
  _Rule('my/favorites', (_, _, _) => _to('/favorites')),
  _Rule('my/clips', (_, _, _) => _to('/clips')),
  _Rule('my/lists', (_, _, _) => _to('/list')),
  _Rule('my/lists/:listId', (p, _, _) => _to('/list/:listId/edit', p)), // 予約
  _Rule('my/antennas', (_, _, _) => _to('/antenna')),
  _Rule('my/antennas/create', (_, _, _) => _to('/antenna/new')), // 予約
  _Rule(
    'my/antennas/:antennaId',
    (p, _, _) => _to('/antenna/:antennaId/edit', p),
  ), // 予約
  _Rule('my/drive', (_, _, _) => _to('/drive')),
  _Rule(
    'my/drive/folder/:folderId',
    (p, _, _) => _to('/drive/folder/:folderId', p),
  ), // 予約
  _Rule(
    'my/drive/file/:fileId',
    (p, _, _) => _to('/drive/file/:fileId', p),
  ), // 予約
  _Rule('my/follow-requests', (_, _, _) => _to('/follow-requests')), // 予約
  _Rule('my/achievements', (_, _, _) => _to('/achievements')), // 予約
  // ---- タイムライン ----
  _Rule('timeline', (_, _, _) => _to('/home')),
  _Rule('timeline/list/:listId', (p, _, _) => _to('/list/:listId', p)),
  _Rule(
    'timeline/antenna/:antennaId',
    (p, _, _) => _to('/antenna/:antennaId', p),
  ),
  // Misskey の /list/:id は公開リストの紹介ページ。アプリの /list/:listId は
  // 自分のリストのタイムラインで意味が違うため、別の path で予約する
  _Rule('list/:listId', (p, _, _) => _to('/public-list/:listId', p)), // 予約
  // ---- チャット ----
  _Rule('chat', (_, _, _) => _to('/dm')),
  _Rule('chat/user/:userId', (p, _, _) => _to('/dm/user/:userId', p)),
  _Rule('chat/room/:roomId', (p, _, _) => _to('/dm/room/:roomId', p)),
  _Rule(
    'chat/messages/:messageId',
    (p, _, _) => _to('/dm/message/:messageId', p),
  ), // 予約
  // ---- ゲーム（予約）----
  _Rule('games', (_, _, _) => _to('/games')),
  _Rule('reversi', (_, _, _) => _to('/reversi')),
  _Rule('reversi/g/:gameId', (p, _, _) => _to('/reversi/game/:gameId', p)),

  // ---- サーバ情報（予約）----
  _Rule('about', (_, _, _) => _to('/about')),
  _Rule('about-misskey', (_, _, _) => _to('/about-misskey')),
  _Rule('roles/:roleId', (p, _, _) => _to('/roles/:roleId', p)),
  _Rule('instance-info/:host', (p, _, _) => _to('/instance-info/:host', p)),

  // ---- サーバ側のアカウント設定（予約）----
  // アプリの /settings はアプリ自体の設定で意味が違うため、別の path で予約する
  _Rule('settings', (_, _, _) => _to('/server-settings')),
  _Rule('settings/:page', (p, _, _) => _to('/server-settings/:page', p)),
];

/// プロフィールのタブとして扱う `/@user/<tab>`。
///
/// clips / pages / gallery は実装済み。それ以外は `/acct/:acct/<tab>` を予約。
const _userTabs = {
  'clips',
  'pages',
  'gallery',
  'following',
  'followers',
  'activity',
  'achievements',
  'reactions',
  'lists',
  'flashs',
  'files',
};

// ─── ヘルパー ───────────────────────────────────────────────────────────────

Map<String, String>? _match(String pattern, List<String> segments) {
  final parts = pattern.split('/');
  if (parts.length != segments.length) return null;
  final params = <String, String>{};
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    final seg = segments[i];
    final colon = part.indexOf(':');
    if (colon < 0) {
      if (part != seg) return null;
      continue;
    }
    final prefix = part.substring(0, colon);
    if (!seg.startsWith(prefix)) return null;
    final value = seg.substring(prefix.length);
    if (value.isEmpty) return null;
    params[part.substring(colon + 1)] = value;
  }
  return params;
}

/// [template] の `:name` を [params] の値で埋めて [AppLink] を作る。
AppLink _to(String template, [Map<String, String> params = const {}]) =>
    _toQ(template, params);

/// [_to] にクエリ文字列を付ける版。
AppLink _toQ(
  String template,
  Map<String, String> params, {
  Map<String, String>? query,
}) {
  final path = template
      .split('/')
      .map(
        (s) => s.startsWith(':')
            ? Uri.encodeComponent(params[s.substring(1)]!)
            : s,
      )
      .join('/');
  final location = (query == null || query.isEmpty)
      ? path
      : '$path?${Uri(queryParameters: query).query}';
  return AppLink(template, location);
}

Map<String, String>? _hostQuery(String host, bool isLocal) =>
    (isLocal || host.isEmpty) ? null : {'host': host};

/// `alice` / `alice@example.com` をユーザー名とホストに分ける。
(String, String?) _splitAcct(String acct) {
  final at = acct.indexOf('@');
  if (at < 0) return (acct, null);
  final host = acct.substring(at + 1);
  return (acct.substring(0, at), host.isEmpty ? null : host);
}
