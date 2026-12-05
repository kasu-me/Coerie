import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/note_model.dart';

/// ノートに対する自分のリアクション操作の結果。
///
/// このデバイスでの操作のほか、同じアカウントで別端末から行った操作も
/// ストリーミング経由で受け取ったカードがこの形で書き戻す。
class NoteReactionChange {
  final String noteId;
  final Map<String, int> reactions;
  final String? myReaction;

  const NoteReactionChange({
    required this.noteId,
    required this.reactions,
    required this.myReaction,
  });

  /// [note] がこの操作の対象なら反映したものを、関係なければ null を返す。
  ///
  /// 引用・リノートの中身として埋め込まれている場合も対象にする。引用先を
  /// 詳細画面で開いてリアクションした後に戻ると、一覧が保持する埋め込み側の
  /// ノートから再び詳細画面が開かれるため。
  NoteModel? applyTo(NoteModel note) {
    if (note.id == noteId) {
      return note.copyWith(reactions: reactions, myReaction: myReaction);
    }
    final renote = note.renote;
    if (renote != null && renote.id == noteId) {
      return note.copyWith(
        renote: renote.copyWith(reactions: reactions, myReaction: myReaction),
      );
    }
    return null;
  }

  /// [notes] のうち対象のノートを差し替えた一覧を返す。
  /// 対象が1件も無ければ null（呼び出し側で state を差し替えずに済むように）。
  List<NoteModel>? applyToNotes(List<NoteModel> notes) =>
      applyToItems(notes, applyTo);

  /// [items] の各要素に [apply] を適用し、1件でも変わった場合だけ新しい一覧を返す。
  static List<T>? applyToItems<T>(List<T> items, T? Function(T item) apply) {
    var found = false;
    final updated = items.map((item) {
      final applied = apply(item);
      if (applied == null) return item;
      found = true;
      return applied;
    }).toList();
    return found ? updated : null;
  }
}

/// 直近のリアクション操作を、ノートを保持している一覧・画面へ知らせる。
///
/// NoteCard は新着の挿入やスクロールで作り直されるたびに、一覧が保持する
/// ノートから状態を初期化する。保持側へ書き戻さないと、付けたリアクションが
/// 表示から消えてしまう。一覧はタブ・画面ごとに動的に生成され、種別を列挙して
/// 呼ぶと未生成のものまで取得が走るため、保持側にそれぞれ購読させる。
final noteReactionChangeProvider = StateProvider<NoteReactionChange?>(
  (ref) => null,
);

/// 画面が開いている間に受け取ったリアクション操作を、取得済みのノートへ重ねる。
///
/// 書き換えられない取得結果（FutureProvider の値など）を表示している画面向け。
/// 記録は画面の寿命に限るため、後からサーバーの状態を取り直しても、その間の
/// このアカウントの操作は記録にも反映されており食い違わない。
class NoteReactionChangeLog {
  final Map<String, NoteReactionChange> _latest = {};

  void record(NoteReactionChange change) => _latest[change.noteId] = change;

  NoteModel apply(NoteModel note) {
    var result = note;
    final renoteId = result.renote?.id;
    if (renoteId != null) {
      result = _latest[renoteId]?.applyTo(result) ?? result;
    }
    return _latest[result.id]?.applyTo(result) ?? result;
  }
}
