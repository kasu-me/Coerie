import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/app_settings_model.dart';
import '../../data/models/note_model.dart';
import '../../shared/mixins/infinite_scroll_mixin.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/account_tabs_provider.dart';
import '../../shared/utils/format_utils.dart';
import '../timeline/timeline_type_scope.dart';
import '../timeline/widgets/note_card.dart';
import 'time_machine_dialog.dart';
import 'time_machine_provider.dart';

/// タイムマシン画面の遷移先。
///
/// extra ではなくクエリで渡すのは、種別キー・日時とも文字列で表せるうえ、
/// ルートの再構築（アカウント切り替え等）で extra が失われても開き直せるため。
String timeMachineLocation({
  required String timelineType,
  required DateTime at,
  String? anchorNoteId,
}) => Uri(
  path: '/timemachine',
  queryParameters: {
    'type': timelineType,
    'at': '${at.millisecondsSinceEpoch}',
    'note': ?anchorNoteId,
  },
).toString();

/// 指定時刻の前後のタイムラインを表示する画面。
///
/// 起点時刻を境に、上へスクロールすると新しい投稿、下へスクロールすると
/// 古い投稿を読み進める。
class TimeMachineScreen extends ConsumerStatefulWidget {
  final String timelineType;
  final DateTime at;
  final String? anchorNoteId;

  const TimeMachineScreen({
    super.key,
    required this.timelineType,
    required this.at,
    this.anchorNoteId,
  });

  @override
  ConsumerState<TimeMachineScreen> createState() => _TimeMachineScreenState();
}

class _TimeMachineScreenState extends ConsumerState<TimeMachineScreen>
    with InfiniteScrollMixin<TimeMachineScreen> {
  /// 起点の目印を置く sliver。CustomScrollView の center にすることで、
  /// それより前の sliver は上方向へ伸びる。新しい投稿を読み込んで上に足しても
  /// 表示位置がずれないのはこのため（通常のリストで先頭に挿入すると、
  /// 見ていたノートが下へ押し流される）。
  final Key _centerKey = UniqueKey();

  late String _type = widget.timelineType;
  late DateTime _at = widget.at;
  late String? _anchorNoteId = widget.anchorNoteId;

  /// 初回取得後の表示位置合わせを済ませたか。
  bool _positioned = false;

  TimeMachineQuery get _query =>
      (timelineType: _type, at: _at, anchorNoteId: _anchorNoteId);

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_handleScrollNearTop);
  }

  @override
  void dispose() {
    // コントローラーを破棄するのは mixin の dispose なので、その前に外す。
    scrollController.removeListener(_handleScrollNearTop);
    super.dispose();
  }

  @override
  void onLoadMore() {
    // 失敗中に自動で呼び直すとスクロールのたびにリクエストが飛ぶため、
    // 再試行は端に出すボタンからだけ行う。
    if (ref.read(timeMachineProvider(_query)).olderError != null) return;
    ref.read(timeMachineProvider(_query).notifier).loadOlder();
  }

  void _handleScrollNearTop() {
    // 読み方の注意は InfiniteScrollMixin と同じ。
    if (scrollController.positions.length != 1) return;
    final position = scrollController.position;
    if (!position.hasPixels || !position.hasContentDimensions) return;
    if (position.pixels > position.minScrollExtent + loadMoreExtent) return;
    if (ref.read(timeMachineProvider(_query)).newerError != null) return;
    ref.read(timeMachineProvider(_query).notifier).loadNewer();
  }

  void _changeQuery({String? timelineType, DateTime? at}) {
    setState(() {
      if (timelineType != null) _type = timelineType;
      if (at != null && at != _at) {
        _at = at;
        // 起点ノートはその投稿時刻を起点にしたときだけ意味がある。
        _anchorNoteId = null;
      }
      _positioned = false;
    });
  }

  Future<void> _openDialog() async {
    final target = await showTimeMachineDialog(
      context,
      initialTimelineType: _type,
      initialAt: _at,
    );
    if (target == null || !mounted) return;
    _changeQuery(timelineType: target.timelineType, at: target.at);
  }

  /// 起点の目印が画面上部の 1/4 ほど下に来るよう合わせ、新しい側も少し見せる。
  /// 起点ちょうどを最上部にすると、上にも投稿があることに気付きにくい。
  void _positionAtAnchor() {
    if (!mounted || !scrollController.hasClients) return;
    if (scrollController.positions.length != 1) return;
    final position = scrollController.position;
    if (!position.hasContentDimensions) return;
    scrollController.jumpTo(
      math.max(position.minScrollExtent, -position.viewportDimension * 0.25),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accountId = ref.watch(activeAccountProvider)?.id ?? '';
    final tabs = accountId.isEmpty
        ? const <TabConfigModel>[]
        : ref.watch(accountTabsProvider(accountId));
    final options = timeMachineTimelineOptions(tabs);
    if (!options.any((o) => o.type == _type)) {
      options.add((type: _type, label: timelineOptionLabel(options, _type)));
    }
    final label = timelineOptionLabel(options, _type);
    final state = ref.watch(timeMachineProvider(_query));

    if (!_positioned && !state.isLoading && state.error == null) {
      _positioned = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _positionAtAnchor());
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('タイムマシン'),
            Text(
              '$label・${formatYmdWeekdayHm(_at.toLocal())}',
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.dynamic_feed_outlined),
            tooltip: 'タイムラインを切り替え',
            initialValue: _type,
            onSelected: (type) {
              if (type != _type) _changeQuery(timelineType: type);
            },
            itemBuilder: (_) => [
              for (final o in options)
                CheckedPopupMenuItem(
                  value: o.type,
                  checked: o.type == _type,
                  child: Text(o.label, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.edit_calendar_outlined),
            tooltip: '日時を変更',
            onPressed: _openDialog,
          ),
        ],
      ),
      // ノートメニューの「前後のタイムライン」を、いま見ている TL の種別で開かせる。
      body: TimelineTypeScope(
        timelineType: _type,
        child: _buildBody(context, state),
      ),
    );
  }

  Widget _buildBody(BuildContext context, TimeMachineState state) {
    final notifier = ref.read(timeMachineProvider(_query).notifier);

    if (state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 8),
            Text(state.error!),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: notifier.retry,
              icon: const Icon(Icons.refresh),
              label: const Text('再読み込み'),
            ),
          ],
        ),
      );
    }

    final channelId = _type.startsWith('channel:') ? _type.substring(8) : null;
    final highlight = Theme.of(
      context,
    ).colorScheme.primary.withValues(alpha: 0.18);

    Widget noteItem(NoteModel note) {
      final card = NoteCard(note: note, contextChannelId: channelId);
      return KeyedSubtree(
        key: ValueKey(note.id),
        child: note.id == _anchorNoteId
            ? ColoredBox(color: highlight, child: card)
            : card,
      );
    }

    return CustomScrollView(
      controller: scrollController,
      center: _centerKey,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        // center より前の sliver は下から上へ並ぶ。最上端に来るのがこれ。
        SliverToBoxAdapter(
          child: _EdgeStatus(
            isLoading: state.isLoadingNewer,
            hasMore: state.hasMoreNewer,
            error: state.newerError,
            endMessage: '最新の投稿まで表示しました',
            loadMoreLabel: '新しい投稿を読み込む',
            loadMoreIcon: Icons.expand_less,
            onLoadMore: notifier.loadNewer,
          ),
        ),
        // index 0 が起点の真上に来る（state.newer は起点に近い順）。
        SliverList.builder(
          itemCount: state.newer.length,
          itemBuilder: (_, i) => noteItem(state.newer[i]),
        ),
        SliverToBoxAdapter(
          key: _centerKey,
          child: _AnchorMarker(at: _at),
        ),
        SliverList.builder(
          itemCount: state.older.length,
          itemBuilder: (_, i) => noteItem(state.older[i]),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: _EdgeStatus(
              isLoading: state.isLoadingOlder,
              hasMore: state.hasMoreOlder,
              error: state.olderError,
              endMessage: 'これより前の投稿はありません',
              loadMoreLabel: '古い投稿を読み込む',
              loadMoreIcon: Icons.expand_more,
              onLoadMore: notifier.loadOlder,
            ),
          ),
        ),
      ],
    );
  }
}

/// 起点時刻の目印。
class _AnchorMarker extends StatelessWidget {
  final DateTime at;

  const _AnchorMarker({required this.at});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.history,
            size: 16,
            color: colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${formatYmdWeekdayHm(at.toLocal())} 以前',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 読み込み方向の端に出す状態表示（読み込み中・失敗・終端・手動読み込み）。
class _EdgeStatus extends StatelessWidget {
  final bool isLoading;
  final bool hasMore;
  final String? error;
  final String endMessage;
  final String loadMoreLabel;
  final IconData loadMoreIcon;
  final VoidCallback onLoadMore;

  const _EdgeStatus({
    required this.isLoading,
    required this.hasMore,
    required this.error,
    required this.endMessage,
    required this.loadMoreLabel,
    required this.loadMoreIcon,
    required this.onLoadMore,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(error!, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onLoadMore,
              icon: const Icon(Icons.refresh),
              label: const Text('再試行'),
            ),
          ],
        ),
      );
    }
    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Text(
            endMessage,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
        ),
      );
    }
    // 通常はスクロールで自動的に読み込まれるが、表示件数が少なく
    // スクロールできない場合に備えて手動のボタンも置く。
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Center(
        child: TextButton.icon(
          onPressed: onLoadMore,
          icon: Icon(loadMoreIcon),
          label: Text(loadMoreLabel),
        ),
      ),
    );
  }
}
