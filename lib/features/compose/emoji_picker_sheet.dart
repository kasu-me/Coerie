import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coerie/core/services/cache_service.dart';
import '../../core/constants/unicode_emoji_data.dart';
import '../../core/errors/api_error_message.dart';
import '../../data/models/custom_emoji_model.dart';
import '../../shared/providers/custom_emoji_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/utils/emoji_utils.dart';
import '../../shared/widgets/custom_emoji_detail_sheet.dart';
import 'emoji_continuous_input_provider.dart';

/// サーバーのカスタム絵文字と通常の Unicode 絵文字をまとめて選択できるピッカー。
/// カスタム絵文字は :name: 形式（例: :party_popper:）、
/// 通常の Unicode 絵文字はそのまま（例: 👍）で結果を返す。
///
/// [isRemoteNote] が true の場合、localOnly 属性の絵文字はリアクション候補から除外される。
///
/// [onContinuousInsert] を渡すと連続入力モードのトグルが表示される。
/// モードがオンの間は選んだ絵文字を pop で返さず、シートを開いたまま
/// [onContinuousInsert] で呼び出し側へ渡す。リアクションは1回に1つしか
/// 付けられず連続入力の意味がないため、投稿画面の本文からだけ渡している。
class EmojiPickerSheet extends ConsumerStatefulWidget {
  const EmojiPickerSheet({
    super.key,
    this.isRemoteNote = false,
    this.onContinuousInsert,
    this.onContinuousUndo,
  });

  final bool isRemoteNote;

  final ValueChanged<String>? onContinuousInsert;

  /// 連続入力中に「取り消し」を押したとき、直前に [onContinuousInsert] で
  /// 渡した絵文字を引数にして呼ぶ。本文からの削除は呼び出し側が行う。
  final ValueChanged<String>? onContinuousUndo;

  @override
  ConsumerState<EmojiPickerSheet> createState() => _EmojiPickerSheetState();
}

class _EmojiPickerSheetState extends ConsumerState<EmojiPickerSheet>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final _searchController = TextEditingController();
  final _sheetController = DraggableScrollableController();
  String _query = '';

  // 検索結果の絵文字をタップするとキーボード表示中のままシートが pop される。
  // build() で MediaQuery の viewInsets に依存すると、その dismissal 中の
  // キーボードアニメーションで非アクティブな要素が再ビルド対象になり
  // アサーションが失敗する（プロフィール編集シートで発生した問題と同じ）。
  // そのため didChangeMetrics でキーボード高さをローカル状態として持つ。
  double _keyboardHeight = 0;

  static const _maxChildSize = 0.9;

  // カスタム絵文字のカテゴリタブ用
  TabController? _customTabController;
  List<String> _customCategories = [];
  Map<String, List<CustomEmojiModel>> _customByCategory = {};

  // 上位タブ（カスタム / 通常）
  late final TabController _mainTabController;

  // 取り消しで本文から消す対象。カスタム絵文字は :name: の複数文字になるため、
  // 1文字消すのではなく挿入した単位で戻せるよう、挿入した文字列そのものを積む。
  final List<String> _continuousInserted = [];

  bool get _continuousAvailable => widget.onContinuousInsert != null;

  @override
  void initState() {
    super.initState();
    _mainTabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _sheetController.dispose();
    _customTabController?.dispose();
    _mainTabController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null) return;
    final newHeight = view.viewInsets.bottom / view.devicePixelRatio;
    if (newHeight != _keyboardHeight) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _keyboardHeight = newHeight);
      });
    }
  }

  // キーボード分だけシートの高さの基準が縮むため、初期サイズ(0.6)のままだと
  // 一覧が1〜2行程度しか見えない。検索を始めた時点で最大まで広げておく。
  void _expandSheet() {
    if (!_sheetController.isAttached) return;
    _sheetController.animateTo(
      _maxChildSize,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  /// シートを開いたまま連続入力した場合は true を返す。
  bool _select(String emoji) {
    final onInsert = widget.onContinuousInsert;
    if (onInsert == null || !ref.read(emojiContinuousInputProvider)) {
      Navigator.pop(context, emoji);
      return false;
    }
    onInsert(emoji);
    setState(() => _continuousInserted.add(emoji));
    return true;
  }

  void _undoContinuous() {
    if (_continuousInserted.isEmpty) return;
    final last = _continuousInserted.removeLast();
    widget.onContinuousUndo?.call(last);
    setState(() {});
  }

  void _buildCustomCategories(List<CustomEmojiModel> emojis) {
    final map = <String, List<CustomEmojiModel>>{};
    for (final e in emojis) {
      map.putIfAbsent(e.category, () => []).add(e);
    }
    final cats = map.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.compareTo(b);
      });

    if (_customCategories.length != cats.length ||
        !_customCategories.every((c) => cats.contains(c))) {
      _customTabController?.dispose();
      _customTabController = TabController(length: cats.length, vsync: this);
      _customCategories = cats;
    }
    _customByCategory = map;
  }

  Widget _customEmojiGrid(
    List<CustomEmojiModel> emojis,
    ScrollController scrollController,
  ) {
    if (emojis.isEmpty) {
      return const Center(child: Text('絵文字が見つかりません'));
    }
    final blocksIcons = ref.watch(dataSaverModeProvider).blocksIcons;
    return GridView.builder(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 6,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: emojis.length,
      itemBuilder: (_, i) {
        final emoji = emojis[i];
        final name = emoji.name;
        final url = emoji.url;
        return Tooltip(
          message: ':$name:',
          // 既定の長押し表示は詳細シートを開く長押しと競合するため無効にする
          triggerMode: TooltipTriggerMode.manual,
          child: InkWell(
            onTap: () => _select(':$name:'),
            onLongPress: url == null
                ? null
                : () =>
                      showCustomEmojiDetailSheet(context, name: name, url: url),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(4),
              // 超通信量節約モードでは画像の代わりに名前を出し、名前で選んでもらう
              child: blocksIcons
                  ? Center(
                      child: Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 10),
                      ),
                    )
                  : url != null
                  ? CachedNetworkImage(
                      cacheManager: AppCacheManager(),
                      imageUrl: url,
                      fit: BoxFit.contain,
                      errorWidget: (_, _, _) =>
                          const Icon(Icons.emoji_emotions, size: 24),
                    )
                  : const Icon(Icons.emoji_emotions, size: 24),
            ),
          ),
        );
      },
    );
  }

  Widget _unicodeEmojiGrid(
    List<String> emojis,
    ScrollController scrollController,
  ) {
    if (emojis.isEmpty) {
      return const Center(child: Text('絵文字が見つかりません'));
    }
    final blocksIcons = ref.watch(dataSaverModeProvider).blocksIcons;
    return GridView.builder(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 8,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: emojis.length,
      itemBuilder: (_, i) {
        final ch = emojis[i];
        return InkWell(
          onTap: () => _select(ch),
          borderRadius: BorderRadius.circular(8),
          child: Center(
            child: blocksIcons
                ? Text(ch, style: const TextStyle(fontSize: 24))
                : CachedNetworkImage(
                    cacheManager: AppCacheManager(),
                    imageUrl: twemojiUrl(ch),
                    width: 28,
                    height: 28,
                    fit: BoxFit.contain,
                    fadeInDuration: Duration.zero,
                    errorWidget: (_, _, _) =>
                        Text(ch, style: const TextStyle(fontSize: 24)),
                  ),
          ),
        );
      },
    );
  }

  Widget _buildCustomTab(
    List<CustomEmojiModel> emojis,
    ScrollController scrollController,
  ) {
    // リモート投稿へのリアクション時は localOnly 絵文字を除外する
    final availableEmojis = widget.isRemoteNote
        ? emojis.where((e) => !e.localOnly).toList()
        : emojis;

    _buildCustomCategories(availableEmojis);

    if (_query.isNotEmpty) {
      final filtered = searchCustomEmojis(availableEmojis, _query);
      return _customEmojiGrid(filtered, scrollController);
    }

    if (_customCategories.isEmpty) {
      return const Center(child: Text('絵文字が見つかりません'));
    }

    final tabCtrl = _customTabController!;
    return Column(
      children: [
        TabBar(
          controller: tabCtrl,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: _customCategories.map((c) {
            final label = c.isEmpty ? '未分類' : c;
            return Tab(
              child: Text(label, style: const TextStyle(fontSize: 12)),
            );
          }).toList(),
        ),
        Expanded(
          child: TabBarView(
            controller: tabCtrl,
            children: _customCategories.map((c) {
              final list = _customByCategory[c] ?? [];
              return _customEmojiGrid(list, scrollController);
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildUnicodeTab(ScrollController scrollController) {
    if (_query.isNotEmpty) {
      final all = unicodeEmojiCategories.values.expand((l) => l).toList();
      return _unicodeEmojiGrid(all, scrollController);
    }
    final cats = unicodeEmojiCategories.keys.toList();
    return DefaultTabController(
      length: cats.length,
      child: Column(
        children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: cats
                .map(
                  (c) =>
                      Tab(child: Text(c, style: const TextStyle(fontSize: 12))),
                )
                .toList(),
          ),
          Expanded(
            child: TabBarView(
              children: cats.map((c) {
                final list = unicodeEmojiCategories[c]!;
                return _unicodeEmojiGrid(list, scrollController);
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final emojisAsync = ref.watch(customEmojisProvider);
    final continuous = ref.watch(emojiContinuousInputProvider);
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: _keyboardHeight),
      child: DraggableScrollableSheet(
        controller: _sheetController,
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: _maxChildSize,
        expand: false,
        builder: (_, scrollController) => SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Text(
                      '絵文字',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    if (_continuousAvailable) ...[
                      if (continuous)
                        IconButton(
                          icon: const Icon(Icons.backspace_outlined),
                          tooltip: '直前の絵文字を取り消す',
                          onPressed: _continuousInserted.isEmpty
                              ? null
                              : _undoContinuous,
                        ),
                      FilterChip(
                        avatar: const Icon(Icons.repeat, size: 18),
                        label: const Text('連続入力'),
                        showCheckmark: false,
                        selected: continuous,
                        onSelected: (v) => ref
                            .read(emojiContinuousInputProvider.notifier)
                            .set(v),
                      ),
                    ],
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _searchController,
                  decoration: const InputDecoration(
                    hintText: '絵文字を検索...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onTap: _expandSheet,
                  onChanged: (v) => setState(() => _query = v.toLowerCase()),
                  onSubmitted: (v) {
                    // 検索欄に絵文字一文字だけが入力され確定された場合は、
                    // その絵文字をそのままリアクションとして返す
                    if (isSingleEmoji(v) && _select(v.trim())) {
                      // 連続入力でシートが残る場合、検索欄に絵文字が残ったままだと
                      // 次の絵文字を入力する前に消す手間がかかる
                      _searchController.clear();
                      setState(() => _query = '');
                    }
                  },
                ),
              ),
              TabBar(
                controller: _mainTabController,
                tabs: const [
                  Tab(text: 'カスタム'),
                  Tab(text: '通常'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _mainTabController,
                  children: [
                    emojisAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (e, _) => Center(
                        child: Text(
                          apiErrorMessage(e, fallback: '絵文字を読み込めませんでした'),
                        ),
                      ),
                      data: (emojis) =>
                          _buildCustomTab(emojis, scrollController),
                    ),
                    _buildUnicodeTab(scrollController),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
