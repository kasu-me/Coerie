import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 通信量節約モード中に「メディアを表示」を押して読み込みを許可したノート・チャットメッセージのID集合。
///
/// [sensitiveRevealProvider] と同じく、NoteCard の作り直し（新着挿入やスクロール）で
/// 状態が失われないようアプリ全体で持ち、永続化はしない。
/// こちらはボタンをノート単位で1つにしているため、ファイルIDではなくノートIDで持つ。
/// ノートとチャットメッセージのIDはどちらも Misskey の aid 系で衝突しないので同じ集合に入れている。
class DataSaverRevealNotifier extends StateNotifier<Set<String>> {
  DataSaverRevealNotifier() : super(const {});

  void reveal(String id) {
    if (state.contains(id)) return;
    state = {...state, id};
  }
}

final dataSaverRevealProvider =
    StateNotifierProvider<DataSaverRevealNotifier, Set<String>>(
      (ref) => DataSaverRevealNotifier(),
    );
