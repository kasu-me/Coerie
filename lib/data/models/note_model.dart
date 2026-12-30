import '../../core/constants/app_constants.dart';
import 'channel_model.dart';
import 'drive_file_model.dart';
import 'user_model.dart';
import 'poll_model.dart';

class NoteModel {
  final String id;
  final DateTime createdAt;
  final UserModel user;
  final String? text;
  final String? cw;
  final String visibility;
  final List<DriveFileModel> files;
  final int repliesCount;
  final int renoteCount;
  final Map<String, int> reactions;
  final String? myReaction;

  /// ノート本文で使われているカスタム絵文字の name→url マップ（Misskey API の emojis フィールド）
  final Map<String, String> emojis;

  /// リアクションで使われているカスタム絵文字の name→url マップ（reactionEmojis フィールド、リモート含む）
  final Map<String, String> reactionEmojis;
  final NoteModel? reply;
  final NoteModel? renote;

  /// ノートのローカル公開URL（例: https://host/notes/id）
  final String? url;

  /// リモートノートの ActivityPub URI（リモートアカウントのノートのみ）
  final String? uri;

  /// 「連合なし」で投稿されたノートか。他サーバーからは取得できない。
  final bool localOnly;

  /// 公開範囲「指定ユーザー」の宛先。API は指定ユーザー以外の公開範囲では
  /// このフィールドを返さないため、その場合は空。
  final List<String> visibleUserIds;

  /// リアクションの受け入れ設定（`likeOnly` など）。null は制限なし。
  final String? reactionAcceptance;
  final PollModel? poll;

  /// このノートが現在のユーザーにとってお気に入り登録済みかどうか
  final bool? isFavorited;

  /// チャンネルに投稿されたノートの場合、そのチャンネル。
  ///
  /// ノートに埋め込まれる channel は id / name / color 等の最小限の項目だけで、
  /// 閲覧者との関係（isFollowing 等）は含まれない。関係が必要な場合は
  /// `channels/show` で取り直すこと。
  final ChannelModel? channel;

  const NoteModel({
    required this.id,
    required this.createdAt,
    required this.user,
    this.text,
    this.cw,
    required this.visibility,
    this.files = const [],
    this.repliesCount = 0,
    this.renoteCount = 0,
    this.reactions = const {},
    this.myReaction,
    this.emojis = const {},
    this.reactionEmojis = const {},
    this.reply,
    this.renote,
    this.url,
    this.uri,
    this.localOnly = false,
    this.visibleUserIds = const [],
    this.reactionAcceptance,
    this.poll,
    this.isFavorited,
    this.channel,
  });

  /// 引用なしのリノート（中身のノートを包んでいるだけ）か。
  ///
  /// Misskey 本体の isPureRenote と同じ条件。本文が無くても CW・添付・アンケートの
  /// いずれかがあれば、それは引用として投稿されたノートなので含めない。
  bool get isPureRenote =>
      renote != null &&
      text == null &&
      cw == null &&
      files.isEmpty &&
      poll == null;

  /// [viewerUserId] のユーザーがこのノートをリノートできるか。
  ///
  /// フォロワー限定は本人のノートだけ、ダイレクトは誰もリノートできない。
  /// 同じ判定式が note_card の2箇所に書かれていたためここへ寄せた。
  bool canRenoteBy(String? viewerUserId) {
    if (visibility == AppConstants.visibilitySpecified) return false;
    if (visibility == AppConstants.visibilityFollowers) {
      return user.id == viewerUserId;
    }
    return true;
  }

  /// このノートをチャンネルの外へリノート・引用できるか。
  ///
  /// 外部へのリノートを禁止しているチャンネルのノートは、チャンネル外へ
  /// リノートしようとするとサーバーに拒否される。
  bool get canRenoteOutsideChannel => channel?.allowRenoteToExternal ?? true;

  static const _sentinel = Object();

  NoteModel copyWith({
    Map<String, int>? reactions,
    Object? myReaction = _sentinel,
    int? repliesCount,
    int? renoteCount,
    PollModel? poll,
    Object? isFavorited = _sentinel,
    NoteModel? renote,
  }) => NoteModel(
    id: id,
    createdAt: createdAt,
    user: user,
    text: text,
    cw: cw,
    visibility: visibility,
    files: files,
    repliesCount: repliesCount ?? this.repliesCount,
    renoteCount: renoteCount ?? this.renoteCount,
    reactions: reactions ?? this.reactions,
    myReaction: identical(myReaction, _sentinel)
        ? this.myReaction
        : myReaction as String?,
    emojis: emojis,
    reactionEmojis: reactionEmojis,
    reply: reply,
    renote: renote ?? this.renote,
    url: url,
    uri: uri,
    localOnly: localOnly,
    visibleUserIds: visibleUserIds,
    reactionAcceptance: reactionAcceptance,
    poll: poll ?? this.poll,
    isFavorited: identical(isFavorited, _sentinel)
        ? this.isFavorited
        : isFavorited as bool?,
    channel: channel,
  );

  factory NoteModel.fromJson(Map<String, dynamic> json, {String host = ''}) {
    final filesJson = json['files'] as List<dynamic>? ?? [];
    final reactionsJson = json['reactions'] as Map<String, dynamic>? ?? {};

    return NoteModel(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      user: UserModel.fromJson(
        json['user'] as Map<String, dynamic>,
        host: host,
      ),
      text: json['text'] as String?,
      cw: json['cw'] as String?,
      visibility: json['visibility'] as String? ?? 'public',
      files: filesJson
          .map((f) => DriveFileModel.fromJson(f as Map<String, dynamic>))
          .toList(),
      repliesCount: json['repliesCount'] as int? ?? 0,
      renoteCount: json['renoteCount'] as int? ?? 0,
      reactions: reactionsJson.map((k, v) => MapEntry(k, v as int)),
      myReaction: json['myReaction'] as String?,
      emojis: parseEmojiMap(json['emojis']),
      reactionEmojis: parseEmojiMap(json['reactionEmojis']),
      reply: json['reply'] != null
          ? NoteModel.fromJson(
              json['reply'] as Map<String, dynamic>,
              host: host,
            )
          : null,
      renote: json['renote'] != null
          ? NoteModel.fromJson(
              json['renote'] as Map<String, dynamic>,
              host: host,
            )
          : null,
      url: json['url'] as String?,
      uri: json['uri'] as String?,
      localOnly: json['localOnly'] as bool? ?? false,
      visibleUserIds:
          (json['visibleUserIds'] as List<dynamic>?)
              ?.whereType<String>()
              .toList() ??
          const [],
      reactionAcceptance: json['reactionAcceptance'] as String?,
      poll: json['poll'] != null && json['poll'] is Map<String, dynamic>
          ? PollModel.fromJson(json['poll'] as Map<String, dynamic>)
          : null,
      isFavorited: json['isFavorited'] as bool?,
      channel: json['channel'] is Map<String, dynamic>
          ? ChannelModel.fromJson(json['channel'] as Map<String, dynamic>)
          : null,
    );
  }
}

/// `i/favorites` の戻り値のラッパー（`{ id, createdAt, note }`）。
///
/// **ページングのカーソルには [NoteModel.id] ではなく、お気に入りレコードの
/// [id] を使うこと。** `note.id` を使うとページングが壊れる。
///
/// お気に入りレコードの ID は「お気に入りに登録した時刻」から、ノートの ID は
/// 「投稿された時刻」から採番される。どちらも同じ aid 形式なのでサーバーは
/// エラーを返さず、投稿日時を基準に切った別の窓が返ってくるため、
/// 2ページ目以降で重複・欠落が静かに起きる。
class FavoriteModel {
  final String id;
  final NoteModel note;

  const FavoriteModel({required this.id, required this.note});

  factory FavoriteModel.fromJson(
    Map<String, dynamic> json, {
    String host = '',
  }) {
    return FavoriteModel(
      id: json['id'] as String,
      note: NoteModel.fromJson(
        json['note'] as Map<String, dynamic>,
        host: host,
      ),
    );
  }
}

/// `users/reactions` の戻り値のラッパー（`{ id, createdAt, user, type, note }`）。
///
/// **ページングのカーソルには [NoteModel.id] ではなく、リアクションレコードの
/// [id] を使うこと。** 理由は [FavoriteModel] と同じで、ノートの ID を渡すと
/// 投稿日時を基準に切った別の窓が返り、2ページ目以降で重複・欠落が静かに起きる。
class NoteReactionModel {
  final String id;

  /// リアクションのキー（Unicode 絵文字、または `:name@.:` / `:name@host:`）
  final String type;
  final NoteModel note;

  const NoteReactionModel({
    required this.id,
    required this.type,
    required this.note,
  });

  factory NoteReactionModel.fromJson(
    Map<String, dynamic> json, {
    String host = '',
  }) {
    return NoteReactionModel(
      id: json['id'] as String,
      type: json['type'] as String,
      note: NoteModel.fromJson(
        json['note'] as Map<String, dynamic>,
        host: host,
      ),
    );
  }
}
