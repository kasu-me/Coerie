import 'note_model.dart';
import 'user_model.dart';

/// `reaction:grouped` 通知に含まれる、1人ぶんのリアクション。
class GroupedReaction {
  final UserModel user;
  final String reaction;

  const GroupedReaction({required this.user, required this.reaction});
}

class NotificationModel {
  /// まとめ通知では、まとめた中で最も古い通知のID。
  /// サーバーがそうしているのは untilId でのページングが重複なく続くようにするため。
  final String id;
  final String
  type; // follow, mention, reply, renote, reaction, reaction:grouped, renote:grouped, etc.
  final DateTime createdAt;
  final bool isRead;
  final UserModel? user;

  /// renote / renote:grouped ではリノートそのもの（元ノートは `note.renote`）。
  final NoteModel? note;
  final String? reaction; // type == 'reaction' のとき
  final String? achievement; // type == 'achievementEarned' のとき（実績ID）
  final List<GroupedReaction>
  groupedReactions; // type == 'reaction:grouped' のとき
  final List<UserModel> groupedUsers; // type == 'renote:grouped' のとき

  const NotificationModel({
    required this.id,
    required this.type,
    required this.createdAt,
    required this.isRead,
    this.user,
    this.note,
    this.reaction,
    this.achievement,
    this.groupedReactions = const [],
    this.groupedUsers = const [],
  });

  bool get isGrouped => type == 'reaction:grouped' || type == 'renote:grouped';

  NotificationModel copyWithNote(NoteModel note) => NotificationModel(
    id: id,
    type: type,
    createdAt: createdAt,
    isRead: isRead,
    user: user,
    note: note,
    reaction: reaction,
    achievement: achievement,
    groupedReactions: groupedReactions,
    groupedUsers: groupedUsers,
  );

  factory NotificationModel.fromJson(
    Map<String, dynamic> json, {
    String host = '',
  }) {
    return NotificationModel(
      id: json['id'] as String,
      type: json['type'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      isRead: json['isRead'] as bool? ?? false,
      user: json['user'] != null
          ? UserModel.fromJson(json['user'] as Map<String, dynamic>, host: host)
          : null,
      note: json['note'] != null
          ? NoteModel.fromJson(json['note'] as Map<String, dynamic>, host: host)
          : null,
      reaction: json['reaction'] as String?,
      achievement: json['achievement'] as String?,
      groupedReactions: (json['reactions'] as List<dynamic>? ?? [])
          .map((e) => e as Map<String, dynamic>)
          .map(
            (r) => GroupedReaction(
              user: UserModel.fromJson(
                r['user'] as Map<String, dynamic>,
                host: host,
              ),
              reaction: r['reaction'] as String,
            ),
          )
          .toList(),
      groupedUsers: (json['users'] as List<dynamic>? ?? [])
          .map((u) => UserModel.fromJson(u as Map<String, dynamic>, host: host))
          .toList(),
    );
  }
}
