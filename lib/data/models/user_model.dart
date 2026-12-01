import 'avatar_decoration_model.dart';
import 'user_field_model.dart';
import 'user_instance_model.dart';
import 'user_role_model.dart';

class UserModel {
  final String id;
  final String name;
  final String username;
  final String host;
  final String? avatarUrl;
  final String? bannerUrl;
  final int? followingCount;
  final int? followersCount;
  final int? notesCount;
  final String? description;
  final List<String> pinnedNoteIds;
  final List<UserFieldModel> fields;
  final bool isFollowing;
  final bool isFollowed;
  final bool isBlocking;
  final bool isMuted;
  final bool isLocked;

  /// リアクション一覧（`users/reactions`）を他人に公開しているか。
  /// `users/show` などの詳細版レスポンスにしか含まれないため、
  /// ノートに埋め込まれたユーザー等では常に false になる。
  final bool publicReactions;

  /// 名前・自己紹介・フィールドに使われているカスタム絵文字の name→url マップ（Misskey API の emojis フィールド）。
  /// リモートユーザーの絵文字は接続先インスタンスの絵文字一覧で引けないため、これで解決する。
  final Map<String, String> emojis;

  final List<AvatarDecorationModel> avatarDecorations;

  /// フォロー／フォロワー一覧の公開範囲（'public' / 'followers' / 'private'）。
  /// `users/show` などの詳細版レスポンスにしか含まれないため、それ以外では null。
  ///
  /// 非公開の相手でも API は `followingCount` / `followersCount` を null ではなく
  /// 0 で返してくるため、件数だけでは「本当に0人」と「非公開」を区別できない。
  final String? followingVisibility;
  final String? followersVisibility;

  /// 公開ロール。`users/show` などの詳細版レスポンスにしか含まれないため、それ以外では空。
  final List<UserRoleModel> roles;

  /// 所属サーバー情報。リモートユーザーにのみ含まれ、ローカルユーザーでは null。
  final UserInstanceModel? instance;

  const UserModel({
    required this.id,
    required this.name,
    required this.username,
    required this.host,
    this.avatarUrl,
    this.bannerUrl,
    this.followingCount,
    this.followersCount,
    this.notesCount,
    this.description,
    this.pinnedNoteIds = const [],
    this.fields = const [],
    this.isFollowing = false,
    this.isFollowed = false,
    this.isBlocking = false,
    this.isMuted = false,
    this.isLocked = false,
    this.publicReactions = false,
    this.emojis = const {},
    this.avatarDecorations = const [],
    this.followingVisibility,
    this.followersVisibility,
    this.roles = const [],
    this.instance,
  });

  /// フォロー一覧・件数を閲覧できるか。サーバー側（UserEntityService）の判定に合わせている。
  /// モデレーターは非公開でも閲覧できるが、Coerie は自分がモデレーターかを
  /// 取得していないため考慮しない（その場合は非公開扱いで隠れるだけで実害はない）。
  bool canViewFollowing({required bool isMe}) =>
      _canViewFollowList(followingVisibility, isMe: isMe);

  /// フォロワー一覧・件数を閲覧できるか。判定方法は [canViewFollowing] と同じ。
  bool canViewFollowers({required bool isMe}) =>
      _canViewFollowList(followersVisibility, isMe: isMe);

  bool _canViewFollowList(String? visibility, {required bool isMe}) {
    if (isMe) return true;
    return switch (visibility) {
      'private' => false,
      'followers' => isFollowing,
      // 'public' のほか、公開範囲を含まない簡易版レスポンスや未知の値は従来どおり表示する
      _ => true,
    };
  }

  String get acct => host.isEmpty ? '@$username' : '@$username@$host';

  /// 表示名。未設定（空文字）の場合はユーザー名にフォールバックする
  String get displayName => name.isEmpty ? username : name;

  factory UserModel.fromJson(Map<String, dynamic> json, {String host = ''}) {
    return UserModel(
      id: json['id'] as String,
      name: json['name'] as String? ?? json['username'] as String,
      username: json['username'] as String,
      host: json['host'] as String? ?? host,
      avatarUrl: json['avatarUrl'] as String?,
      bannerUrl: json['bannerUrl'] as String?,
      followingCount: json['followingCount'] as int?,
      followersCount: json['followersCount'] as int?,
      notesCount: json['notesCount'] as int?,
      description: json['description'] as String?,
      pinnedNoteIds:
          (json['pinnedNoteIds'] as List<dynamic>?)?.cast<String>() ?? const [],
      fields:
          (json['fields'] as List<dynamic>?)
              ?.map((e) => UserFieldModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      isFollowing: json['isFollowing'] as bool? ?? false,
      isFollowed: json['isFollowed'] as bool? ?? false,
      isBlocking: json['isBlocking'] as bool? ?? false,
      isMuted: json['isMuted'] as bool? ?? false,
      isLocked: json['isLocked'] as bool? ?? false,
      publicReactions: json['publicReactions'] as bool? ?? false,
      emojis: parseEmojiMap(json['emojis']),
      avatarDecorations: parseAvatarDecorations(json['avatarDecorations']),
      // 2023.12 より前の Misskey はフォロー／フォロワーを分けず ffVisibility の1項目だった。
      // 接続先サーバーが古い場合に備えてフォールバックする。
      followingVisibility:
          json['followingVisibility'] as String? ??
          json['ffVisibility'] as String?,
      followersVisibility:
          json['followersVisibility'] as String? ??
          json['ffVisibility'] as String?,
      roles:
          (json['roles'] as List<dynamic>?)
              ?.map((e) => UserRoleModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      instance: json['instance'] is Map<String, dynamic>
          ? UserInstanceModel.fromJson(json['instance'] as Map<String, dynamic>)
          : null,
    );
  }

  UserModel copyWith({
    String? id,
    String? name,
    String? username,
    String? host,
    String? avatarUrl,
    String? bannerUrl,
    int? followingCount,
    int? followersCount,
    int? notesCount,
    String? description,
    List<String>? pinnedNoteIds,
    List<UserFieldModel>? fields,
    bool? isFollowing,
    bool? isFollowed,
    bool? isBlocking,
    bool? isMuted,
    bool? isLocked,
    bool? publicReactions,
    Map<String, String>? emojis,
    List<AvatarDecorationModel>? avatarDecorations,
    String? followingVisibility,
    String? followersVisibility,
    List<UserRoleModel>? roles,
    UserInstanceModel? instance,
  }) {
    return UserModel(
      id: id ?? this.id,
      name: name ?? this.name,
      username: username ?? this.username,
      host: host ?? this.host,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      followingCount: followingCount ?? this.followingCount,
      followersCount: followersCount ?? this.followersCount,
      notesCount: notesCount ?? this.notesCount,
      description: description ?? this.description,
      pinnedNoteIds: pinnedNoteIds ?? this.pinnedNoteIds,
      fields: fields ?? this.fields,
      isFollowing: isFollowing ?? this.isFollowing,
      isFollowed: isFollowed ?? this.isFollowed,
      isBlocking: isBlocking ?? this.isBlocking,
      isMuted: isMuted ?? this.isMuted,
      isLocked: isLocked ?? this.isLocked,
      publicReactions: publicReactions ?? this.publicReactions,
      emojis: emojis ?? this.emojis,
      avatarDecorations: avatarDecorations ?? this.avatarDecorations,
      followingVisibility: followingVisibility ?? this.followingVisibility,
      followersVisibility: followersVisibility ?? this.followersVisibility,
      roles: roles ?? this.roles,
      instance: instance ?? this.instance,
    );
  }
}

/// Misskey API の emojis 系フィールドを name→url マップに変換する。
/// Misskey 13 以降は Map 形式だが、古いサーバーはリスト形式で返すため両方受け付ける。
Map<String, String> parseEmojiMap(dynamic raw) {
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k as String, v as String));
  }
  if (raw is List) {
    return {
      for (final e in raw)
        if (e is Map && e['name'] != null && e['url'] != null)
          e['name'] as String: e['url'] as String,
    };
  }
  return {};
}

/// `users/following` / `users/followers` の戻り値のラッパー
/// （`{ id, createdAt, followee }` または `{ id, createdAt, follower }`）。
///
/// [user] はエンドポイントに応じてフォローされている側／している側になる。
///
/// **ページングのカーソルには [UserModel.id] ではなく、フォロー関係レコードの
/// [id] を使うこと。** `user.id` を使うとページングが壊れる。
///
/// フォロー関係レコードの ID は「フォローした時刻」から、ユーザーの ID は
/// 「アカウントを作成した時刻」から採番される。どちらも同じ aid 形式なので
/// サーバーはエラーを返さず、アカウント作成日時を基準に切った別の窓が
/// 返ってくるため、2ページ目以降で重複・欠落が静かに起きる。
class FollowingModel {
  final String id;
  final UserModel user;

  const FollowingModel({required this.id, required this.user});

  /// [userKey] は `users/following` なら `'followee'`、
  /// `users/followers` なら `'follower'`。
  factory FollowingModel.fromJson(
    Map<String, dynamic> json, {
    required String userKey,
    String host = '',
  }) {
    return FollowingModel(
      id: json['id'] as String,
      user: UserModel.fromJson(
        json[userKey] as Map<String, dynamic>,
        host: host,
      ),
    );
  }

  FollowingModel copyWith({UserModel? user}) =>
      FollowingModel(id: id, user: user ?? this.user);
}
