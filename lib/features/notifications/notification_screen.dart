import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coerie/core/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/achievement_types.dart';
import '../../core/streaming/streaming_service.dart';
import '../../data/models/note_model.dart';
import '../../data/models/notification_model.dart';
import '../profile/follow_requests_sheet.dart';
import '../timeline/data_saver_reveal_provider.dart';
import '../timeline/widgets/note_card.dart';
import '../../shared/providers/custom_emoji_provider.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/note_reaction_change_provider.dart';
import '../../shared/providers/notifications_badge_provider.dart';
import '../../shared/providers/notifications_tab_visibility_provider.dart';
import '../../shared/providers/misskey_api_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/utils/emoji_utils.dart';
import '../../shared/widgets/mfm_content.dart';
import '../../shared/widgets/reaction_image.dart';
import '../../shared/widgets/scroll_to_top_fab.dart';
import '../../shared/utils/format_utils.dart';
import '../../shared/widgets/user_avatar.dart';
import '../../shared/widgets/user_name_text.dart';
import '../../shared/mixins/infinite_scroll_mixin.dart';
import '../../shared/providers/paged_notifier.dart';

// ---- Provider ----

final _notificationsProvider = StateNotifierProvider.autoDispose
    .family<_NotificationsNotifier, PagedState<NotificationModel>, String>(
      (ref, accountId) => _NotificationsNotifier(ref),
    );

class _NotificationsNotifier extends PagedNotifier<NotificationModel> {
  final Ref _ref;
  StreamSubscription<NotificationModel>? _streamSub;
  StreamSubscription<void>? _reconnectSub;

  /// 把握している中で最も新しい、まとめられていない通知のID。
  ///
  /// まとめ通知の id はまとめた中で最も古い通知のものなので、先頭がまとめ通知だと
  /// 先頭の id を sinceId にした再接続時の補完で、まとめ済みの通知が
  /// 単体で重複して返ってしまう。そのため補完の起点は別に控えておく。
  String? _newestRawId;

  _NotificationsNotifier(this._ref) {
    // 引用・返信・メンションはノートカードで表示しており、カードはスクロールで
    // 作り直されるたびに一覧の通知から状態を初期化するため、操作結果を書き戻す。
    listenReactionChanges(_ref);
    fetch();
    _subscribeStream();
    _ref.listen<StreamingService?>(streamingServiceProvider, (prev, next) {
      _streamSub?.cancel();
      _streamSub = null;
      _reconnectSub?.cancel();
      _reconnectSub = null;
      _subscribeStream();
    });
    _ref.listen<bool>(
      settingsProvider.select((s) => s.groupNotifications),
      (prev, next) => refresh(),
    );
  }

  bool get _grouped => _ref.read(settingsProvider).groupNotifications;

  void _subscribeStream() {
    final streaming = _ref.read(streamingServiceProvider);
    if (streaming == null) return;
    _streamSub = streaming.notificationStream.listen(_onRealtimeNotification);
    // 再接続時は切断中に届かなかった通知をまとめて取得する
    _reconnectSub = streaming.reconnectedStream.listen((_) => _fetchMissed());
  }

  void _noteRawId(String id) {
    final current = _newestRawId;
    if (current == null || id.compareTo(current) > 0) _newestRawId = id;
  }

  // まとめ表示中でもストリーミング分はまとめずに先頭へ積む。既存のまとめ通知へ
  // 合流させると表示中の行が入れ替わって読んでいる位置がずれるため、
  // ブラウザ版と同じく次の再読み込みでサーバーにまとめ直させる。
  void _onRealtimeNotification(NotificationModel notification) {
    if (state.items.any((n) => n.id == notification.id)) return;
    _noteRawId(notification.id);
    state = state.copyWith(items: [notification, ...state.items]);
  }

  /// 再接続後、現在の先頭より新しい通知を取得して欠落分を補完する。
  /// ストリーミング分と同じ扱いにするため、まとめ表示中でもまとめない API で取る。
  Future<void> _fetchMissed() async {
    final api = _ref.read(misskeyApiProvider);
    if (api == null || state.items.isEmpty) return;
    try {
      final sinceId = _newestRawId ?? state.items.first.id;
      final items = await api.getNotifications(sinceId: sinceId);
      if (items.isEmpty) return;
      final existingIds = state.items.map((n) => n.id).toSet();
      final newItems = items.where((n) => !existingIds.contains(n.id)).toList()
        ..sort((a, b) => b.id.compareTo(a.id));
      if (newItems.isNotEmpty) {
        _noteRawId(newItems.first.id);
        state = state.copyWith(items: [...newItems, ...state.items]);
      }
    } catch (_) {
      // 取得失敗は無視（次の更新で補完される）
    }
  }

  @override
  NotificationModel? applyReactionChange(
    NotificationModel item,
    NoteReactionChange change,
  ) {
    final note = item.note;
    if (note == null) return null;
    final applied = change.applyTo(note);
    return applied == null ? null : item.copyWithNote(applied);
  }

  @override
  String cursorOf(NotificationModel item) => item.id;

  @override
  bool hasMoreAfter(List<NotificationModel> fetched) =>
      _grouped ? fetched.isNotEmpty : super.hasMoreAfter(fetched);

  @override
  Future<List<NotificationModel>> fetchPage({String? untilId}) async {
    final api = _ref.read(misskeyApiProvider);
    if (api == null) return [];
    if (!_grouped) {
      final items = await api.getNotifications(untilId: untilId);
      if (untilId == null && items.isNotEmpty) _noteRawId(items.first.id);
      return items;
    }
    if (untilId != null) {
      return api.getGroupedNotifications(limit: pageSize, untilId: untilId);
    }
    // 先頭ページでは補完の起点にする最新の通知IDを並行して取っておく（[_newestRawId] 参照）。
    final results = await Future.wait([
      api.getGroupedNotifications(limit: pageSize),
      api.getNotifications(limit: 1),
    ]);
    if (results[1].isNotEmpty) _noteRawId(results[1].first.id);
    return results[0];
  }

  @override
  Future<void> refresh() {
    _newestRawId = null;
    return super.refresh();
  }

  @override
  void dispose() {
    _streamSub?.cancel();
    _reconnectSub?.cancel();
    super.dispose();
  }
}

// ---- Screen ----

class NotificationScreen extends ConsumerStatefulWidget {
  final bool embedded;
  const NotificationScreen({super.key, this.embedded = false});

  @override
  ConsumerState<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends ConsumerState<NotificationScreen>
    with
        AutomaticKeepAliveClientMixin,
        InfiniteScrollMixin<NotificationScreen> {
  @override
  bool get wantKeepAlive => true;

  /// 未読として色付けする基準時刻。これより後の通知を未読とみなす（null なら全件）。
  ///
  /// 開いた時点の lastSeen に固定し、次に開いたときか手動更新のときだけ取り直す。
  /// 表示中は新着のたびにバッジ消去で lastSeen が進むので、都度読むと
  /// 開いた直後に色が消えてしまい、どれが新しく来た通知か分からなくなる。
  DateTime? _unreadSince;

  /// [_unreadSince] を取ったアカウント。アカウント切り替え時に取り直すために使う。
  String? _unreadSinceAccountId;

  DateTime? _currentLastSeen(String accountId) =>
      ref.read(notificationsBadgeProvider(accountId).notifier).lastSeen;

  Future<void> _refresh(String accountId) async {
    final badge = ref.read(notificationsBadgeProvider(accountId).notifier);
    await badge.clear();
    if (mounted) setState(() => _unreadSince = badge.lastSeen);
    await ref.read(_notificationsProvider(accountId).notifier).refresh();
  }

  @override
  void onLoadMore() {
    final accountId = ref.read(activeAccountProvider)?.id ?? '';
    ref.read(_notificationsProvider(accountId).notifier).fetch(loadMore: true);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final accountId = ref.watch(activeAccountProvider)?.id ?? '';
    final state = ref.watch(_notificationsProvider(accountId));

    // 色付けの基準は、下のバッジ消去で lastSeen が進む前に取っておく。
    if (_unreadSinceAccountId != accountId) {
      _unreadSinceAccountId = accountId;
      _unreadSince = _currentLastSeen(accountId);
    }
    // タブは keep-alive で作り直されないため、表示に切り替わった時点で取り直す。
    // 可視フラグの変更はビルドより先に届くので、バッジ消去前の lastSeen が読める。
    ref.listen<bool>(notificationsTabVisibilityProvider(accountId), (
      prev,
      next,
    ) {
      if (next && prev != true) {
        setState(() => _unreadSince = _currentLastSeen(accountId));
      }
    });

    // タブ可視フラグと未読数を両方 watch することで、
    // タブ切替時や新着時に確実に rebuild されてバッジ消去処理が走る。
    // 単独の画面として開いたときは常に表示中として扱う。
    final isVisible =
        !widget.embedded ||
        ref.watch(notificationsTabVisibilityProvider(accountId));
    final unreadCount = ref.watch(notificationsBadgeProvider(accountId));

    // 通知タブが表示中 かつ 一番上の通知がレンダリングされていて 未読がある場合、
    // 次フレームで既読化してバッジを消す。
    if (isVisible && unreadCount > 0 && state.items.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final api = ref.read(misskeyApiProvider);
        await api?.markNotificationsRead().catchError((_) {});
        await ref.read(notificationsBadgeProvider(accountId).notifier).clear();
      });
    }

    if (widget.embedded) {
      return Stack(
        children: [
          _buildBody(context, state, accountId),
          Positioned(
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('通知'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _refresh(accountId),
          ),
        ],
      ),
      body: Stack(
        children: [
          _buildBody(context, state, accountId),
          Positioned(
            bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
            left: 0,
            right: 0,
            child: Center(
              child: ScrollToTopFab(scrollController: scrollController),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    PagedState<NotificationModel> state,
    String accountId,
  ) {
    if (state.isLoading && state.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null && state.items.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('読み込みに失敗しました', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () => ref
                  .read(_notificationsProvider(accountId).notifier)
                  .refresh(),
              child: const Text('再読み込み'),
            ),
          ],
        ),
      );
    }
    if (state.items.isEmpty) {
      return const Center(child: Text('通知はありません'));
    }
    // 接続先インスタンスのカスタム絵文字（マップは共有インスタンスをそのまま参照する）
    final instanceEmojis = ref.watch(customEmojiUrlMapProvider);

    return RefreshIndicator(
      onRefresh: () => _refresh(accountId),
      child: ListView.separated(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: state.items.length + (state.hasMore ? 1 : 0),
        separatorBuilder: (context, i) => const Divider(height: 1),
        itemBuilder: (context, index) {
          if (index == state.items.length) {
            return state.isLoading
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : const SizedBox.shrink();
          }
          final notification = state.items[index];
          final note = notification.note;
          final unreadSince = _unreadSince;
          final isUnread =
              unreadSince == null ||
              notification.createdAt.isAfter(unreadSince);
          if (_isNoteCardItem(state.items, index)) {
            final theme = Theme.of(context);
            return ColoredBox(
              color: isUnread
                  ? theme.colorScheme.primaryContainer.withAlpha(60)
                  : Colors.transparent,
              // カードの margin だけでは通知間の区切り線にカードの縁が近接して窮屈に見えるため、
              // 区切り線との間に余白を足す。
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: NoteCard(
                  // 新着の先頭挿入で別の通知のカードの State を使い回さないよう通知IDで固定する
                  key: ValueKey(notification.id),
                  note: note!,
                  notifiedBy: notification.user == null
                      ? null
                      : (
                          user: notification.user!,
                          icon: _NotificationTile._typeIcon(notification.type),
                          suffix: _noteCardLabel(notification.type),
                        ),
                ),
              ),
            );
          }
          final emojiResolver = EmojiResolver(
            reactionEmojis: note?.reactionEmojis ?? const {},
            noteEmojis: note?.emojis ?? const {},
            instanceEmojis: instanceEmojis,
          );
          if (notification.isGrouped) {
            return _GroupedNotificationTile(
              notification: notification,
              isUnread: isUnread,
              emojiResolver: emojiResolver,
            );
          }
          final profileOwnerId = ref.read(activeAccountProvider)?.userId ?? '';
          return _NotificationTile(
            notification: notification,
            isUnread: isUnread,
            emojiResolver: emojiResolver,
            profileOwnerId: profileOwnerId,
          );
        },
      ),
    );
  }
}

/// Misskey Web 版と同じく、相手のノートそのものが通知の中身になる種類は
/// タイムラインと同じノートカードで表示し、その場でリアクションや返信をできるようにする。
const _noteCardTypes = {'quote', 'reply', 'mention'};

bool _isNoteCardItem(List<NotificationModel> items, int index) {
  if (index < 0 || index >= items.length) return false;
  final n = items[index];
  return n.note != null && _noteCardTypes.contains(n.type);
}

String _noteCardLabel(String type) => switch (type) {
  'quote' => ' が引用',
  'reply' => ' が返信',
  'mention' => ' がメンション',
  _ => '',
};

// ---- Tile ----

class _NotificationTile extends ConsumerWidget {
  final NotificationModel notification;
  final bool isUnread;
  final EmojiResolver emojiResolver;
  final String? profileOwnerId;

  const _NotificationTile({
    required this.notification,
    required this.isUnread,
    this.emojiResolver = EmojiResolver.empty,
    this.profileOwnerId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings = ref.watch(settingsProvider);
    final n = notification;
    final previewNote = _previewNoteOf(n);
    // 他人のノートの CW は、通知一覧で中身が見えてしまわないよう注釈だけにする。
    // 自分のノート（リアクション・リノートされた側）は内容を知っているので本文を出す。
    final hideByCw =
        previewNote?.cw != null && previewNote!.user.id != profileOwnerId;

    return InkWell(
      onTap: () {
        const noteTypes = {
          'mention',
          'reply',
          'renote',
          'quote',
          'reaction',
          'scheduledNotePosted',
          'pollEnded',
        };
        if (previewNote != null && noteTypes.contains(n.type)) {
          context.push('/note/${previewNote.id}', extra: previewNote);
        } else if (n.type == 'scheduledNotePostFailed') {
          // 失敗した予約はサーバーに残っており、一覧から日時を直して再予約できる。
          context.push('/scheduled-notes');
        } else if (n.type == 'receiveFollowRequest') {
          if (profileOwnerId != null && profileOwnerId!.isNotEmpty) {
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (ctx) =>
                  FollowRequestsSheet(profileOwnerId: profileOwnerId!),
            );
          } else if (n.user != null) {
            context.push('/profile/${n.user!.id}');
          }
        } else if (n.user != null) {
          context.push('/profile/${n.user!.id}');
        }
      },
      child: Container(
        color: isUnread
            ? theme.colorScheme.primaryContainer.withAlpha(60)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () {
                if (n.user != null) {
                  context.push('/profile/${n.user!.id}');
                }
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  UserAvatar(
                    avatarUrl: n.user?.avatarUrl,
                    decorations: n.user?.avatarDecorations ?? const [],
                    radius: 22,
                    iconSize: 20,
                  ),
                  Positioned(
                    bottom: -4,
                    right: -4,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: _typeColor(n.type, theme),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.surface,
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        _typeIcon(n.type),
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ユーザー名 + 種別ラベル (+ リアクション絵文字は画像で表示)
                  Builder(
                    builder: (ctx) {
                      final spans = <InlineSpan>[];
                      // ユーザー名はある場合のみ表示。
                      if (n.user != null) {
                        spans.add(const TextSpan(style: TextStyle()));
                        spans.add(
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            // WidgetSpan は周囲の TextStyle を継承しないため明示する
                            child: UserNameText(
                              n.user!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        );
                        spans.add(
                          const TextSpan(text: ' ', style: TextStyle()),
                        );
                      }
                      spans.add(TextSpan(text: _typeLabel(n.type)));

                      if (n.type == 'reaction' && n.reaction != null) {
                        spans.add(
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: _ReactionEmoji(
                                reactionKey: n.reaction!,
                                emojiResolver: emojiResolver,
                              ),
                            ),
                          ),
                        );
                      }

                      return RichText(
                        text: TextSpan(
                          style: theme.textTheme.bodyMedium,
                          children: spans,
                        ),
                      );
                    },
                  ),
                  if (n.type == 'achievementEarned' &&
                      n.achievement != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      achievementTypes[n.achievement!]?.title ?? n.achievement!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (achievementTypes[n.achievement!] case final a?)
                      Text(
                        a.description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                  ],
                  if (hideByCw) ...[
                    const SizedBox(height: 4),
                    _CwNotice(
                      cw: previewNote.cw!,
                      emojiResolver: emojiResolver,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ] else if (previewNote?.text != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      previewNote!.text!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                  if (!hideByCw &&
                      previewNote != null &&
                      previewNote.files.any((f) => f.isImage)) ...[
                    const SizedBox(height: 6),
                    _ImagePreviews(note: previewNote),
                  ],
                  const SizedBox(height: 2),
                  Text(
                    formatNoteDateTime(
                      n.createdAt,
                      relative: settings.dateTimeRelative,
                      timezoneOffsetHours: settings.timezoneOffsetHours,
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _typeLabel(String type) => switch (type) {
    'follow' => 'がフォローしました',
    'followRequestAccepted' => 'がフォローリクエストを承認しました',
    'mention' => 'があなたにメンションしました',
    'reply' => 'が返信しました',
    'renote' => 'がリノートしました',
    'renote:grouped' => 'がリノートしました',
    'quote' => 'が引用しました',
    'reaction' => 'がリアクションしました',
    'reaction:grouped' => 'がリアクションしました',
    'receiveFollowRequest' => 'がフォローリクエストを送りました',
    'login' => 'ログインがありました',
    'createToken' => 'アクセストークンが作成されました',
    'exportCompleted' => 'ノートのエクスポートが完了しました',
    'chatRoomInvitationReceived' => 'ダイレクトメッセージのグループへ招待されました',
    'achievementEarned' => '実績を獲得しました',
    'scheduledNotePosted' => '予約投稿が投稿されました',
    'scheduledNotePostFailed' => '予約投稿の投稿に失敗しました',
    'pollEnded' => 'アンケートの結果が出ました',
    _ => type,
  };

  static IconData _typeIcon(String type) => switch (type) {
    'follow' ||
    'followRequestAccepted' ||
    'receiveFollowRequest' => Icons.person_add,
    'mention' || 'reply' => Icons.reply,
    'renote' || 'renote:grouped' => Icons.repeat,
    'quote' => Icons.format_quote,
    'reaction' || 'reaction:grouped' => Icons.add_reaction_outlined,
    'login' => Icons.login,
    'createToken' => Icons.vpn_key,
    'exportCompleted' => Icons.file_download_done,
    'scheduledNotePosted' => Icons.schedule_send,
    'scheduledNotePostFailed' => Icons.error_outline,
    _ => Icons.notifications_outlined,
  };

  static Color _typeColor(String type, ThemeData theme) => switch (type) {
    'follow' || 'followRequestAccepted' => Colors.green,
    'reaction' || 'reaction:grouped' => Colors.orange,
    'renote' || 'renote:grouped' || 'quote' => theme.colorScheme.tertiary,
    'scheduledNotePostFailed' => theme.colorScheme.error,
    _ => theme.colorScheme.primary,
  };
}

/// 通知に添えて表示・遷移する対象ノート。
///
/// renote 通知の `note` はリノートそのもの（本文・添付なし）で、
/// 自分の元ノートは `note.renote` に入っているため、そちらを使う。
/// renote:grouped の `note` も、まとめた中で最新のリノートそのものになっている。
NoteModel? _previewNoteOf(NotificationModel notification) {
  final note = notification.note;
  if (notification.type == 'renote' || notification.type == 'renote:grouped') {
    return note?.renote ?? note;
  }
  return note;
}

/// リアクション1つぶんの絵文字画像。
class _ReactionEmoji extends ConsumerWidget {
  final String reactionKey;
  final EmojiResolver emojiResolver;

  /// 画像を出せないカスタム絵文字を、名前ではなく汎用アイコンで表す。
  ///
  /// 幅の限られた場所では名前が何行にも折り返して周囲に重なり、省略しても
  /// 読み取れるほど残らないため。Unicode 絵文字は1文字で収まるので対象にしない。
  final bool iconFallback;

  const _ReactionEmoji({
    required this.reactionKey,
    required this.emojiResolver,
    this.iconFallback = false,
  });

  static const double size = 16;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textFallback = Text(
      reactionKey,
      style: const TextStyle(fontSize: size - 1),
    );
    // :name: 形式のカスタム絵文字を探す
    if (reactionKey.startsWith(':') && reactionKey.endsWith(':')) {
      final fallback = iconFallback
          ? _buildIconFallback(context)
          : textFallback;
      final imageUrl = emojiResolver.resolve(
        reactionKey.substring(1, reactionKey.length - 1),
      );
      if (imageUrl == null) {
        // 自サーバーの絵文字は通知に URL が付いてこないため、絵文字一覧を取得し終えるまで
        // 解決できない。その間に絵文字名を出すと、まとめ通知ではアバターの幅で何行にも
        // 折り返して周囲に重なるので、画像の読み込み中と同じ大きさの空白にする。
        // 取得後も見つからない絵文字（削除済みなど）は、待っても画像が出ないので代替表示にする。
        final isLoading = ref.watch(
          customEmojisProvider.select((emojis) => emojis.isLoading),
        );
        return isLoading ? const SizedBox.square(dimension: size) : fallback;
      }
      return ReactionImage(imageUrl: imageUrl, size: size, fallback: fallback);
    }
    // Unicode絵文字は Twemoji CDN を使って画像化
    return ReactionImage(
      imageUrl: twemojiUrl(reactionKey),
      size: size,
      fallback: textFallback,
    );
  }

  Widget _buildIconFallback(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // アバターの上に重ねるため、画像の色に紛れないよう背景を敷く。
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.emoji_emotions,
        size: size,
        color: colorScheme.onSurfaceVariant,
        semanticLabel: reactionKey,
      ),
    );
  }
}

/// 本文の代わりに出す CW の注釈。
///
/// 通知からは展開させず、中身はタップ先のノート詳細で開いてもらう。
/// 注釈は1行の想定なので、装飾は解釈しない plain モードで省略可能にしている。
class _CwNotice extends StatelessWidget {
  final String cw;
  final EmojiResolver emojiResolver;
  final TextStyle? style;

  const _CwNotice({required this.cw, required this.emojiResolver, this.style});

  @override
  Widget build(BuildContext context) {
    final iconSize = (style?.fontSize ?? 14) + 2;
    return Row(
      children: [
        Icon(
          Icons.warning_amber_rounded,
          size: iconSize,
          color: style?.color ?? Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: MfmContent(
            text: cw,
            emojiResolver: emojiResolver,
            style: style,
            plain: true,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _ImagePreviews extends ConsumerWidget {
  final NoteModel note;

  const _ImagePreviews({required this.note});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final imageFiles = note.files.where((f) => f.isImage).toList();
    if (imageFiles.isEmpty) return const SizedBox.shrink();
    // 通知のサムネイルは小さく表示ボタンを並べる余地がないため、枠だけ出して
    // 読み込みはタップ先のノート詳細（表示ボタンあり）に委ねる。
    final deferred =
        ref.watch(dataSaverModeProvider).blocksMedia &&
        !ref.watch(dataSaverRevealProvider.select((s) => s.contains(note.id)));
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < imageFiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            GestureDetector(
              onTap: () => context.push('/note/${note.id}', extra: note),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: deferred
                      ? ColoredBox(
                          color: Colors.grey.shade800,
                          child: const Center(
                            child: Icon(
                              Icons.image_outlined,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        )
                      : imageFiles[i].isSensitive
                      ? ColoredBox(
                          color: Colors.grey.shade800,
                          child: const Center(
                            child: Icon(
                              Icons.visibility_off,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        )
                      : CachedNetworkImage(
                          cacheManager: AppCacheManager(),
                          imageUrl:
                              imageFiles[i].thumbnailUrl ?? imageFiles[i].url,
                          fit: BoxFit.cover,
                          errorWidget: (_, _, _) => ColoredBox(
                            color: Colors.grey.shade300,
                            child: const Icon(Icons.broken_image, size: 24),
                          ),
                        ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---- Grouped Tile ----

/// reaction:grouped / renote:grouped の行。
///
/// 送り主が複数いるため、左は送り主のアバターではなく種別アイコンにし、
/// 送り主はアバター（リアクションなら絵文字付き）の並びで見せる。ブラウザ版の表示に合わせている。
class _GroupedNotificationTile extends ConsumerWidget {
  final NotificationModel notification;
  final bool isUnread;
  final EmojiResolver emojiResolver;

  const _GroupedNotificationTile({
    required this.notification,
    required this.isUnread,
    this.emojiResolver = EmojiResolver.empty,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings = ref.watch(settingsProvider);
    final n = notification;
    final previewNote = _previewNoteOf(n);
    final isReaction = n.type == 'reaction:grouped';
    final count = isReaction
        ? n.groupedReactions.length
        : n.groupedUsers.length;

    return InkWell(
      onTap: previewNote == null
          ? null
          : () => context.push('/note/${previewNote.id}', extra: previewNote),
      child: Container(
        color: isUnread
            ? theme.colorScheme.primaryContainer.withAlpha(60)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: _NotificationTile._typeColor(n.type, theme),
              child: Icon(
                _NotificationTile._typeIcon(n.type),
                size: 22,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count人${_NotificationTile._typeLabel(n.type)}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: isReaction
                        ? [
                            for (final r in n.groupedReactions)
                              _buildAvatar(
                                context,
                                r.user.id,
                                r.user.avatarUrl,
                                badge: _ReactionEmoji(
                                  reactionKey: r.reaction,
                                  emojiResolver: emojiResolver,
                                  iconFallback: true,
                                ),
                              ),
                          ]
                        : [
                            for (final u in n.groupedUsers)
                              _buildAvatar(context, u.id, u.avatarUrl),
                          ],
                  ),
                  if (previewNote?.text != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      previewNote!.text!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                  if (previewNote != null &&
                      previewNote.files.any((f) => f.isImage)) ...[
                    const SizedBox(height: 6),
                    _ImagePreviews(note: previewNote),
                  ],
                  const SizedBox(height: 2),
                  Text(
                    formatNoteDateTime(
                      n.createdAt,
                      relative: settings.dateTimeRelative,
                      timezoneOffsetHours: settings.timezoneOffsetHours,
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const double _avatarRadius = 16;
  static const double _badgeBottom = -4;
  static const double _badgeRight = -6;

  // アイコンデコレーションは小さいアバターでは隣と重なるため付けない（UserAvatar の注意書き参照）。
  Widget _buildAvatar(
    BuildContext context,
    String userId,
    String? avatarUrl, {
    Widget? badge,
  }) {
    return GestureDetector(
      onTap: () => context.push('/profile/$userId'),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          UserAvatar(
            avatarUrl: avatarUrl,
            radius: _avatarRadius,
            iconSize: _avatarRadius,
          ),
          if (badge != null)
            Positioned(
              bottom: _badgeBottom,
              right: _badgeRight,
              // 横長の絵文字は通常どおり高さを揃えて横へ伸ばすと、アバターの左端を越えて
              // 左隣の人のアバターやリアクションに重なる。アバターが横に並ぶこの行に限り、
              // 左端がアバターの左端に収まる幅まで縮める（ReactionImage が比率を保って縮小する）。
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: _avatarRadius * 2 - _badgeRight,
                ),
                child: badge,
              ),
            ),
        ],
      ),
    );
  }
}
