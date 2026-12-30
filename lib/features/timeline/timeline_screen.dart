import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/mixins/infinite_scroll_mixin.dart';
import 'timeline_provider.dart';
import 'timeline_type_scope.dart';
import 'widgets/note_card.dart';
import '../../core/errors/api_error_message.dart';
import '../../core/streaming/streaming_service.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/scroll_to_top_fab.dart';
import '../../core/constants/app_constants.dart';
import '../../data/models/app_settings_model.dart';
import '../../shared/providers/account_tabs_provider.dart';
import '../../shared/providers/misskey_api_provider.dart';
import '../../shared/providers/word_mute_provider.dart';

class TimelineScreen extends ConsumerStatefulWidget {
  final String timelineType;

  const TimelineScreen({super.key, required this.timelineType});

  @override
  ConsumerState<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends ConsumerState<TimelineScreen>
    with AutomaticKeepAliveClientMixin, InfiniteScrollMixin<TimelineScreen> {
  StreamSubscription? _streamSub;

  /// 購読時の StreamingService と購読中のタイムライン種別。
  /// dispose 内では ref を使えないため、解除に必要な参照をここに控える。
  StreamingService? _streaming;
  String? _subscribedType;

  int _newNotesCount = 0;
  bool _wasReconnecting = false;
  bool _sourceMissing = false;
  bool _checkedSourceExists = false;

  /// 通信エラー等でソースの有無を確認できなかったか。
  /// true の間は、次にタイムラインの取得が終わった時点で確認し直す。
  bool _sourceCheckInconclusive = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    // mixin が追加読み込み用のリスナーを登録する。
    super.initState();
    // 新着バッジの解消は追加読み込みとは別条件のため、独立して購読する。
    scrollController.addListener(_consumeNewNotesAtTop);
    WidgetsBinding.instance.addPostFrameCallback((_) => _subscribeStream());
  }

  @override
  void didUpdateWidget(TimelineScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.timelineType != widget.timelineType) {
      _unsubscribeStream();
      setState(() {
        _newNotesCount = 0;
        _checkedSourceExists = false;
        _sourceMissing = false;
        _sourceCheckInconclusive = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _subscribeStream();
      });
    }
  }

  Future<void> _checkSourceExists() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;
    final t = widget.timelineType;
    _sourceCheckInconclusive = false;

    bool? exists;
    try {
      if (t.startsWith('list:')) {
        final id = t.substring(5);
        exists = (await api.getLists()).any((l) => l.id == id);
      } else if (t.startsWith('antenna:')) {
        final id = t.substring(8);
        exists = (await api.getAntennas()).any((a) => a.id == id);
      } else if (t.startsWith('channel:')) {
        await api.getChannel(t.substring(8));
        exists = true;
      }
    } catch (e) {
      // 通信エラーまで削除扱いにすると、回線が悪いだけで正常なタブの削除を
      // 促してしまう。サーバーが存在しないと明言した場合に限る。
      if (apiErrorCode(e) == 'NO_SUCH_CHANNEL') exists = false;
    }

    // 待っている間に別のソースへ切り替わっていたら、この結果は当てはまらない。
    if (!mounted || widget.timelineType != t) return;
    if (exists == null) {
      _sourceCheckInconclusive = true;
      return;
    }
    final missing = !exists;
    if (missing != _sourceMissing) setState(() => _sourceMissing = missing);
  }

  Future<void> _removeTabFromHome() async {
    final accountId = ref.read(activeAccountProvider)?.id ?? '';
    if (accountId.isEmpty) return;
    final tabs = List<TabConfigModel>.from(
      ref.read(accountTabsProvider(accountId)),
    );
    final t = widget.timelineType;
    final isList = t.startsWith('list:');
    final isAntenna = t.startsWith('antenna:');
    final isChannel = t.startsWith('channel:');
    final idToMatch = isList
        ? t.substring(5)
        : isAntenna
        ? t.substring(8)
        : isChannel
        ? t.substring(8)
        : null;
    if (idToMatch == null) return;
    final tabType = isList
        ? AppConstants.tabTypeList
        : isAntenna
        ? AppConstants.tabTypeAntenna
        : AppConstants.tabTypeChannel;
    final idx = tabs.indexWhere(
      (tab) => tab.type == tabType && tab.sourceId == idToMatch,
    );
    if (idx < 0) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('タブが見つかりませんでした')));
      }
      return;
    }
    tabs.removeAt(idx);
    await ref.read(accountTabsProvider(accountId).notifier).setTabs(tabs);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('ホームタブから削除しました')));
  }

  /// 購読を解除する。[_subscribeStream] と必ず対で呼ぶこと。
  /// 解除しないとサーバー側のチャンネルが残り、同じノートが重複配信される。
  void _unsubscribeStream() {
    _streamSub?.cancel();
    _streamSub = null;
    final type = _subscribedType;
    if (type != null) _streaming?.unsubscribeTimeline(type);
    _subscribedType = null;
    _streaming = null;
  }

  void _subscribeStream() {
    final streaming = ref.read(streamingServiceProvider);
    if (streaming == null) return;

    // 二重購読を避けるため、先に現在の購読を解除する。
    _unsubscribeStream();

    final stream = streaming.subscribeTimeline(widget.timelineType);
    if (stream == null) return;
    _streaming = streaming;
    _subscribedType = widget.timelineType;

    _streamSub = stream.listen((note) {
      if (!mounted) return;
      // ミュートユーザーの投稿はリアルタイムでも表示しない
      if (note.user.isMuted) return;
      // リノートの場合、リノート元の投稿者もミュートチェック
      if (note.renote != null && note.renote!.user.isMuted) return;
      // ワードミュートはサーバー側で除外されないため、受信時に判定する
      if (ref.read(wordMuteFilterProvider).isMuted(note)) return;
      // スクロールが先頭付近なら即追加、それ以外はバッジで通知
      if (scrollController.hasClients &&
          scrollController.position.pixels < 100) {
        ref
            .read(timelineProvider(widget.timelineType).notifier)
            .prependNote(note);
      } else {
        setState(() => _newNotesCount++);
      }
    });
  }

  void _scrollToTopAndRefresh() {
    scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
    setState(() => _newNotesCount = 0);
    ref.read(timelineProvider(widget.timelineType).notifier).refresh();
  }

  @override
  void onLoadMore() => ref
      .read(timelineProvider(widget.timelineType).notifier)
      .fetchNotes(loadMore: true);

  /// 新着バッジがある状態でユーザーが先頭まで戻ったら、新着を取得してバッジを消す。
  void _consumeNewNotesAtTop() {
    if (!scrollController.hasClients) return;
    if (scrollController.position.pixels >= 100 || _newNotesCount == 0) return;
    ref.read(timelineProvider(widget.timelineType).notifier).fetchNew();
    setState(() => _newNotesCount = 0);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final channelId = widget.timelineType.startsWith('channel:')
        ? widget.timelineType.substring(8)
        : null;

    // アカウント切り替え時にUIをリセットする
    ref.listen(activeAccountProvider, (prev, next) {
      if (prev?.id != next?.id) {
        if (scrollController.hasClients) {
          scrollController.jumpTo(0);
        }
        setState(() => _newNotesCount = 0);
      }
    });

    // アカウント切り替え時にストリーミングサービスが変わるため再購読する
    ref.listen<StreamingService?>(streamingServiceProvider, (prev, next) {
      _unsubscribeStream();
      if (next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _subscribeStream();
        });
      }
    });

    // 再接続後にギャップ期間の投稿を補填する
    ref.listen<AsyncValue<StreamingStatus>>(streamingStatusProvider, (
      prev,
      next,
    ) {
      next.whenData((status) {
        if (status == StreamingStatus.reconnecting) {
          _wasReconnecting = true;
        } else if (status == StreamingStatus.connected && _wasReconnecting) {
          _wasReconnecting = false;
          ref.read(timelineProvider(widget.timelineType).notifier).fetchNew();
        }
      });
    });

    // 再構築のたびに確認し直すと、失敗が続く間ノートの受信ごとにリクエストが
    // 飛んでしまうため、タイムラインの取得が終わった時点に限る。
    ref.listen<TimelineState>(timelineProvider(widget.timelineType), (
      prev,
      next,
    ) {
      final wasFetching =
          prev != null && (prev.isLoading || prev.isLoadingMore);
      final isFetching = next.isLoading || next.isLoadingMore;
      if (_sourceCheckInconclusive && wasFetching && !isFetching) {
        _checkSourceExists();
      }
    });

    final state = ref.watch(timelineProvider(widget.timelineType));

    // list/antenna/channel タブについて、該当ソースが存在するかを一度だけ確認する
    if (!_checkedSourceExists &&
        (widget.timelineType.startsWith('list:') ||
            widget.timelineType.startsWith('antenna:') ||
            widget.timelineType.startsWith('channel:')) &&
        !state.isLoading) {
      _checkedSourceExists = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkSourceExists();
      });
    }

    if (state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.error != null) {
      // ソース削除判定が真なら専用の削除UIを優先表示
      if (_sourceMissing) {
        final isList = widget.timelineType.startsWith('list:');
        final isChannel = widget.timelineType.startsWith('channel:');
        final label = isList
            ? 'リスト'
            : isChannel
            ? 'チャンネル'
            : 'アンテナ';
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.delete_outline, size: 64),
              const SizedBox(height: 12),
              Text(
                '$label は削除されました',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _removeTabFromHome,
                child: const Text('ホームから削除'),
              ),
            ],
          ),
        );
      }
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 8),
            Text(state.error!),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => ref
                  .read(timelineProvider(widget.timelineType).notifier)
                  .fetchNotes(),
              child: const Text('再読み込み'),
            ),
          ],
        ),
      );
    }

    Widget list;
    if (state.notes.isEmpty) {
      list = RefreshIndicator(
        onRefresh: () => ref
            .read(timelineProvider(widget.timelineType).notifier)
            .fetchNotes(),
        child: CustomScrollView(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverFillRemaining(
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.article_outlined,
                      size: 64,
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    const SizedBox(height: 16),
                    const Text('投稿がありません'),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      list = RefreshIndicator(
        onRefresh: () {
          setState(() => _newNotesCount = 0);
          return ref
              .read(timelineProvider(widget.timelineType).notifier)
              .refresh();
        },
        child: ListView.builder(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: state.notes.length + (state.isLoadingMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == state.notes.length) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return NoteCard(
              key: ValueKey(state.notes[index].id),
              note: state.notes[index],
              contextChannelId: channelId,
            );
          },
        ),
      );
    }

    // ソースが削除されている場合は専用のメッセージと削除ボタンを表示
    if (_sourceMissing) {
      final isList = widget.timelineType.startsWith('list:');
      final isChannel = widget.timelineType.startsWith('channel:');
      final label = isList
          ? 'リスト'
          : isChannel
          ? 'チャンネル'
          : 'アンテナ';
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.delete_outline, size: 64),
            const SizedBox(height: 12),
            Text(
              '$label は削除されました',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _removeTabFromHome,
              child: const Text('ホームから削除'),
            ),
          ],
        ),
      );
    }

    return Stack(
      alignment: Alignment.topCenter,
      children: [
        // ノートメニューの「前後のタイムライン」を、このタブの種別で開かせる。
        TimelineTypeScope(timelineType: widget.timelineType, child: list),
        if (_newNotesCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton.tonal(
              onPressed: _scrollToTopAndRefresh,
              child: Text('$_newNotesCount件の新しい投稿'),
            ),
          ),
        Positioned(
          key: const ValueKey('timelineScrollToTopFab'),
          bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
          left: 0,
          right: 0,
          child: Center(
            child: ScrollToTopFab(scrollController: scrollController),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _unsubscribeStream();
    // コントローラーを破棄するのは mixin の dispose なので、その前に外す。
    scrollController.removeListener(_consumeNewNotesAtTop);
    super.dispose();
  }
}
