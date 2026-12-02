import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/api_error_message.dart';
import '../../core/streaming/streaming_service.dart';
import '../../data/models/app_settings_model.dart';
import '../../data/models/note_model.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/account_tabs_provider.dart';
import '../../shared/providers/misskey_api_provider.dart';
import '../../shared/providers/word_mute_provider.dart';
import '../timeline/timeline_provider.dart';
import '../timeline/timeline_source.dart';

/// タイムマシンで表示する TL と起点時刻。
///
/// [anchorNoteId] はノートメニューから開いた場合の起点ノート。表示中の TL に
/// 含まれていれば強調表示する（含まれない TL もあるため、無理に差し込まない）。
typedef TimeMachineQuery = ({
  String timelineType,
  DateTime at,
  String? anchorNoteId,
});

class TimeMachineState {
  /// 起点より新しいノート。起点に近い順（＝古い順）。
  final List<NoteModel> newer;

  /// 起点以前のノート。起点に近い順（＝新しい順）。
  final List<NoteModel> older;

  final bool isLoading;
  final bool isLoadingNewer;
  final bool isLoadingOlder;
  final bool hasMoreNewer;
  final bool hasMoreOlder;

  /// 初回取得の失敗。
  final String? error;

  /// 追加読み込みの失敗。失敗した方向の端に再試行ボタンを出す。
  /// 初回取得の失敗と分けるのは、読み込み済みのノートを消さないため。
  final String? newerError;
  final String? olderError;

  const TimeMachineState({
    this.newer = const [],
    this.older = const [],
    this.isLoading = true,
    this.isLoadingNewer = false,
    this.isLoadingOlder = false,
    this.hasMoreNewer = true,
    this.hasMoreOlder = true,
    this.error,
    this.newerError,
    this.olderError,
  });

  TimeMachineState copyWith({
    List<NoteModel>? newer,
    List<NoteModel>? older,
    bool? isLoading,
    bool? isLoadingNewer,
    bool? isLoadingOlder,
    bool? hasMoreNewer,
    bool? hasMoreOlder,
    String? Function()? error,
    String? Function()? newerError,
    String? Function()? olderError,
  }) => TimeMachineState(
    newer: newer ?? this.newer,
    older: older ?? this.older,
    isLoading: isLoading ?? this.isLoading,
    isLoadingNewer: isLoadingNewer ?? this.isLoadingNewer,
    isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
    hasMoreNewer: hasMoreNewer ?? this.hasMoreNewer,
    hasMoreOlder: hasMoreOlder ?? this.hasMoreOlder,
    error: error != null ? error() : this.error,
    newerError: newerError != null ? newerError() : this.newerError,
    olderError: olderError != null ? olderError() : this.olderError,
  );
}

const String _fetchErrorFallback = 'タイムラインを取得できませんでした';

final timeMachineProvider = StateNotifierProvider.autoDispose
    .family<TimeMachineNotifier, TimeMachineState, TimeMachineQuery>(
      (ref, query) => TimeMachineNotifier(ref, query),
    );

/// 起点時刻の前後へ両方向に読み進める TL。
///
/// ホームの [TimelineNotifier] を流用しないのは、あちらが「先頭＝最新」を前提に
/// ストリーミング受信・新着バッジ・件数上限の切り捨てを組み込んでおり、
/// 新しい方向へのページングを足すとそれらの前提が崩れるため。
/// 過去を見る画面なのでストリーミングの新着は受けない。
class TimeMachineNotifier extends StateNotifier<TimeMachineState> {
  final Ref _ref;
  final TimeMachineQuery query;
  StreamSubscription<NoteUpdateEvent>? _noteUpdateSub;

  static const int _pageSize = 20;

  /// 取得済みで最も古い／新しいノートのID（ワードミュートで除外したぶんも含む）。
  /// 1ページ丸ごとミュートされてもカーソルが進むよう、除外前の結果から控える。
  String? _oldestFetchedId;
  String? _newestFetchedId;

  TimeMachineNotifier(this._ref, this.query) : super(const TimeMachineState()) {
    _fetchInitial();
    // ワードミュート設定は非同期で届くため、初回取得に間に合わなかったぶんを後から適用する。
    _ref.listen(wordMuteFilterProvider, (prev, next) {
      if (next.isEmpty) return;
      final newer = next.apply(state.newer);
      final older = next.apply(state.older);
      if (newer.length != state.newer.length ||
          older.length != state.older.length) {
        state = state.copyWith(newer: newer, older: older);
      }
    });
    // NoteCard は再構築のたびに保持中のノートから状態を初期化するため、
    // 書き戻さないと付けたリアクションがスクロールで表示から消える。
    _ref.listen<NoteReactionChange?>(noteReactionChangeProvider, (prev, next) {
      if (next != null) _applyReactionChange(next);
    });
    _subscribeNoteUpdates(_ref.read(streamingServiceProvider));
    _ref.listen<StreamingService?>(streamingServiceProvider, (prev, next) {
      _noteUpdateSub?.cancel();
      _subscribeNoteUpdates(next);
    });
  }

  @override
  void dispose() {
    _noteUpdateSub?.cancel();
    super.dispose();
  }

  void _subscribeNoteUpdates(StreamingService? streaming) {
    if (streaming == null) return;
    _noteUpdateSub = streaming.noteUpdateStream.listen((event) {
      if (event.type == 'deleted') _removeNote(event.noteId);
    });
  }

  String get _endpoint => timelineEndpoint(query.timelineType);

  Map<String, dynamic> get _extraParams {
    final accountId = _ref.read(activeAccountProvider)?.id ?? '';
    final tabs = accountId.isEmpty
        ? const <TabConfigModel>[]
        : _ref.read(accountTabsProvider(accountId));
    return timelineExtraParams(
      query.timelineType,
      findTabConfig(tabs, query.timelineType),
    );
  }

  List<NoteModel> _filterMuted(List<NoteModel> notes) =>
      _ref.read(wordMuteFilterProvider).apply(notes);

  static List<NoteModel> _sortedDesc(List<NoteModel> notes) =>
      [...notes]..sort((a, b) => b.id.compareTo(a.id));

  static List<NoteModel> _sortedAsc(List<NoteModel> notes) =>
      [...notes]..sort((a, b) => a.id.compareTo(b.id));

  Future<void> _fetchInitial() async {
    final api = _ref.read(misskeyApiProvider);
    if (api == null) {
      state = state.copyWith(isLoading: false, error: () => 'ログインが必要です');
      return;
    }
    state = const TimeMachineState();
    _oldestFetchedId = null;
    _newestFetchedId = null;

    final atMs = query.at.millisecondsSinceEpoch;
    try {
      final results = await Future.wait([
        // +1ms するのは、起点ノート自身（createdAt == at）を古い側に含めるため。
        // untilDate は排他的な境界で、そのままだと起点ノートが TL から抜け落ちる。
        api.getTimeline(
          endpoint: _endpoint,
          limit: _pageSize,
          untilDate: atMs + 1,
          extraParams: _extraParams,
        ),
        api.getTimeline(
          endpoint: _endpoint,
          limit: _pageSize,
          sinceDate: atMs,
          extraParams: _extraParams,
        ),
      ]);
      if (!mounted) return;
      final olderFetched = _sortedDesc(results[0]);
      // サーバーは日時を「その時刻＋乱数部」の ID に変換して比較するため、
      // 起点と同じミリ秒のノートは両方向で重複して返り得る。古い側を優先する。
      final olderIds = olderFetched.map((n) => n.id).toSet();
      final newerFetched = _sortedAsc(
        results[1].where((n) => !olderIds.contains(n.id)).toList(),
      );
      if (olderFetched.isNotEmpty) _oldestFetchedId = olderFetched.last.id;
      if (newerFetched.isNotEmpty) _newestFetchedId = newerFetched.last.id;

      state = TimeMachineState(
        isLoading: false,
        older: _filterMuted(olderFetched),
        newer: _filterMuted(newerFetched),
        // 返却件数が limit 未満でも続きが無いとは限らない（サーバー側のミュート等で
        // 間引かれる）ため、空が返るまでは続きがある扱いにする。
        hasMoreOlder: olderFetched.isNotEmpty,
        hasMoreNewer: newerFetched.isNotEmpty,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        error: () => apiErrorMessage(e, fallback: _fetchErrorFallback),
      );
    }
  }

  Future<void> retry() => _fetchInitial();

  Future<void> loadOlder() async {
    final api = _ref.read(misskeyApiProvider);
    final untilId = _oldestFetchedId;
    if (api == null || untilId == null) return;
    if (state.isLoading || state.isLoadingOlder || !state.hasMoreOlder) return;
    state = state.copyWith(isLoadingOlder: true, olderError: () => null);
    try {
      final fetched = _sortedDesc(
        await api.getTimeline(
          endpoint: _endpoint,
          limit: _pageSize,
          untilId: untilId,
          extraParams: _extraParams,
        ),
      );
      if (!mounted) return;
      if (fetched.isNotEmpty) _oldestFetchedId = fetched.last.id;
      final known = state.older.map((n) => n.id).toSet();
      state = state.copyWith(
        isLoadingOlder: false,
        hasMoreOlder: fetched.isNotEmpty,
        older: [
          ...state.older,
          ..._filterMuted(fetched).where((n) => !known.contains(n.id)),
        ],
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isLoadingOlder: false,
        olderError: () => apiErrorMessage(e, fallback: _fetchErrorFallback),
      );
    }
  }

  Future<void> loadNewer() async {
    final api = _ref.read(misskeyApiProvider);
    final sinceId = _newestFetchedId;
    if (api == null || sinceId == null) return;
    if (state.isLoading || state.isLoadingNewer || !state.hasMoreNewer) return;
    state = state.copyWith(isLoadingNewer: true, newerError: () => null);
    try {
      // sinceId だけを指定すると、起点に近い（古い）ものから昇順で返る。
      // 並びはサーバー実装依存のため、念のため自前でも並べ直す。
      final fetched = _sortedAsc(
        await api.getTimeline(
          endpoint: _endpoint,
          limit: _pageSize,
          sinceId: sinceId,
          extraParams: _extraParams,
        ),
      );
      if (!mounted) return;
      if (fetched.isNotEmpty) _newestFetchedId = fetched.last.id;
      final known = state.newer.map((n) => n.id).toSet();
      state = state.copyWith(
        isLoadingNewer: false,
        hasMoreNewer: fetched.isNotEmpty,
        newer: [
          ...state.newer,
          ..._filterMuted(fetched).where((n) => !known.contains(n.id)),
        ],
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isLoadingNewer: false,
        newerError: () => apiErrorMessage(e, fallback: _fetchErrorFallback),
      );
    }
  }

  void _applyReactionChange(NoteReactionChange change) {
    NoteModel apply(NoteModel note) => note.copyWith(
      reactions: change.reactions,
      myReaction: change.myReaction,
    );

    var found = false;
    List<NoteModel> update(List<NoteModel> notes) => notes.map((note) {
      if (note.id == change.noteId) {
        found = true;
        return apply(note);
      }
      if (note.renote?.id == change.noteId) {
        found = true;
        return note.copyWith(renote: apply(note.renote!));
      }
      return note;
    }).toList();

    final newer = update(state.newer);
    final older = update(state.older);
    if (!found) return;
    state = state.copyWith(newer: newer, older: older);
  }

  void _removeNote(String noteId) {
    final inNewer = state.newer.any((n) => n.id == noteId);
    final inOlder = state.older.any((n) => n.id == noteId);
    if (!inNewer && !inOlder) return;
    state = state.copyWith(
      newer: inNewer
          ? state.newer.where((n) => n.id != noteId).toList()
          : null,
      older: inOlder
          ? state.older.where((n) => n.id != noteId).toList()
          : null,
    );
  }
}
