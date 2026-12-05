import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/api_error_message.dart';
import 'note_reaction_change_provider.dart';

/// untilId でページングする一覧の共通状態。
class PagedState<T> {
  final List<T> items;
  final bool isLoading;

  /// 続きがある可能性。最後の取得件数がページサイズ未満なら false になる。
  final bool hasMore;
  final String? error;

  const PagedState({
    this.items = const [],
    this.isLoading = false,
    this.hasMore = true,
    this.error,
  });

  /// [error] は省略時に null へ戻る（前回のエラーを持ち越さない）。
  PagedState<T> copyWith({
    List<T>? items,
    bool? isLoading,
    bool? hasMore,
    String? error,
  }) => PagedState<T>(
    items: items ?? this.items,
    isLoading: isLoading ?? this.isLoading,
    hasMore: hasMore ?? this.hasMore,
    error: error,
  );
}

/// untilId ページングの取得・追加読み込み・再読み込みを共通化した StateNotifier。
///
/// 派生クラスは [fetchPage] で1ページぶんの取得だけを実装する。
/// 取得結果に手を加えたい場合（既読フラグの引き継ぎなど）は [mergeItems] を上書きする。
abstract class PagedNotifier<T> extends StateNotifier<PagedState<T>> {
  PagedNotifier() : super(PagedState<T>());

  /// 1ページの件数。取得件数がこれ未満なら [PagedState.hasMore] を false にする。
  int get pageSize => 20;

  /// 取得に失敗したときに [PagedState.error] へ入れる既定メッセージ。
  /// 通信断など原因を特定できた場合はそちらが優先される。
  String get errorFallback => defaultApiErrorMessage;

  /// [untilId] より古い1ページを取得する。null なら先頭から。
  Future<List<T>> fetchPage({String? untilId});

  /// ページングのカーソルに使う ID を返す。
  String cursorOf(T item);

  /// 取得した [fetched] を state に載せる前に加工する。既定では素通し。
  List<T> mergeItems(List<T> fetched) => fetched;

  /// [fetched]（[mergeItems] で加工する前の取得結果）の後に続きがありそうか。
  ///
  /// サーバーが件数で切った後に要素を間引くエンドポイントでは、続きがあっても
  /// ページサイズ未満で返るため、0件になるまで続きありとみなすよう上書きする。
  bool hasMoreAfter(List<T> fetched) => fetched.length >= pageSize;

  /// [item] に自分のリアクション操作の結果 [change] を反映したものを返す。
  /// 関係しなければ null。ノートを含む一覧だけが上書きする。
  @protected
  T? applyReactionChange(T item, NoteReactionChange change) => null;

  /// リアクション操作の書き戻しを購読する。ノートを含む一覧のコンストラクタで呼ぶ。
  ///
  /// NoteCard はスクロールで作り直されるたびに一覧の要素から状態を初期化するため、
  /// 書き戻さないと付けたリアクションが表示から消える。
  @protected
  void listenReactionChanges(Ref ref) {
    ref.listen<NoteReactionChange?>(noteReactionChangeProvider, (prev, next) {
      if (next == null || !mounted) return;
      final updated = NoteReactionChange.applyToItems(
        state.items,
        (item) => applyReactionChange(item, next),
      );
      if (updated == null) return;
      // copyWith は error を省略すると消すため、エラー表示中でも維持されるよう渡す。
      state = state.copyWith(items: updated, error: state.error);
    });
  }

  /// リクエスト世代。[refresh] のたびに増分する。
  ///
  /// [refresh] は state を作り直して `isLoading` を false に戻すため、
  /// [fetch] 冒頭の多重実行ガードだけでは飛行中の取得を止められない。
  /// 世代を控えておき、await 明けに変わっていれば「別の取得へ切り替わった
  /// 後に遅れて返ってきた古い結果」として捨てる。これがないと古い
  /// loadMore の結果が新しい一覧の末尾に継ぎ足され、[PagedState.hasMore]
  /// も古い値で上書きされる。
  int _requestId = 0;

  /// 直近に取得した「除外前の」末尾カーソル。
  ///
  /// [mergeItems] で要素を落とす一覧（ワードミュートなど）では、1ページが丸ごと
  /// 落ちると items の末尾が進まず、同じページを取り続けて追加読み込みが空回りする。
  /// 取得結果そのものからカーソルを控えることで必ず次ページへ進める。
  String? _lastCursor;

  /// 追加読み込みが実際に次ページへ進んだかの判定に使う（値が変わらなければ未進行）。
  @protected
  String? get lastCursor => _lastCursor;

  /// await 明けに state を触ってよいか。
  /// 破棄済み（`state` への代入が例外になる）か、世代が進んでいれば false。
  bool _isCurrent(int requestId) => mounted && requestId == _requestId;

  Future<void> fetch({bool loadMore = false}) async {
    if (state.isLoading) return;
    if (loadMore && !state.hasMore) return;

    final requestId = _requestId;
    state = state.copyWith(isLoading: true, error: null);
    try {
      final untilId = loadMore
          ? (_lastCursor ??
                (state.items.isNotEmpty ? cursorOf(state.items.last) : null))
          : null;
      final fetched = await fetchPage(untilId: untilId);
      if (!_isCurrent(requestId)) return;
      if (fetched.isNotEmpty) _lastCursor = cursorOf(fetched.last);
      final merged = mergeItems(fetched);
      state = state.copyWith(
        isLoading: false,
        items: loadMore ? [...state.items, ...merged] : merged,
        hasMore: hasMoreAfter(fetched),
      );
    } catch (e) {
      if (!_isCurrent(requestId)) return;
      state = state.copyWith(
        isLoading: false,
        error: apiErrorMessage(e, fallback: errorFallback),
      );
    }
  }

  /// 先頭から取り直す。飛行中の取得があればその結果は破棄される。
  Future<void> refresh() async {
    _requestId++;
    _lastCursor = null;
    state = PagedState<T>();
    await fetch();
  }
}
