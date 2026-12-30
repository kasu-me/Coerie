import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coerie/core/services/cache_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../data/models/account_model.dart';
import '../../../data/models/channel_model.dart';
import '../../../data/models/clip_model.dart';
import '../../../data/models/drive_file_model.dart';
import '../../../data/models/note_model.dart';
import '../../../data/models/poll_model.dart';
import '../../../data/models/user_model.dart';
import '../../../shared/widgets/image_viewer_screen.dart';
import '../../../shared/widgets/media_player_screen.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/errors/api_error_message.dart';
import '../../../shared/providers/account_provider.dart';
import '../../../shared/providers/misskey_api_provider.dart';
import '../../../shared/providers/note_reaction_change_provider.dart';
import '../../../shared/providers/settings_provider.dart';
import 'package:coerie/features/profile/pinned_notes_provider.dart';
import '../../../core/streaming/streaming_service.dart';
import '../../../shared/widgets/mfm_content.dart';
import '../../../shared/widgets/reaction_image.dart';
import '../../../shared/widgets/report_abuse_sheet.dart';
import '../../../core/router/app_router.dart';
import '../../compose/emoji_picker_sheet.dart';
import '../../../shared/providers/custom_emoji_provider.dart';
import '../../../shared/utils/emoji_utils.dart';
import '../../../shared/utils/mention_navigation.dart';
import '../ogp_provider.dart';
import '../cw_expand_provider.dart';
import '../data_saver_reveal_provider.dart';
import '../sensitive_reveal_provider.dart';
import '../timeline_provider.dart';
import '../timeline_type_scope.dart';
import '../../time_machine/time_machine_screen.dart';
import 'renote_visibility.dart';
import 'renote_with_other_account_sheet.dart';
import '../../../shared/utils/color_utils.dart';
import '../../../shared/utils/format_utils.dart';
import '../../../shared/utils/visibility_utils.dart';
import '../../../shared/widgets/user_list_sheet.dart';
import '../../../shared/widgets/api_error_snack_bar.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/custom_emoji_detail_sheet.dart';
import '../../../shared/widgets/cw_bar.dart';
import '../../../shared/widgets/data_saver_media_button.dart';
import '../../../shared/widgets/instance_ticker.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../../shared/widgets/user_name_text.dart';

// ---- NoteCard ----

/// [NoteCard.reactedBy] の型。[reaction] はリアクションのキー
/// （Unicode 絵文字、または `:name@.:` / `:name@host:`）。
typedef NoteReactedBy = ({UserModel user, String reaction});

/// [NoteCard.notifiedBy] の型。通知欄でカードの上に「[user][suffix]」を出す。
typedef NoteNotifiedBy = ({UserModel user, IconData icon, String suffix});

/// ノート1件を表示する。
///
/// 引用なしリノートはラッパーではなく中身のノートを描画するため、
/// アンラップだけを担当し、実体の描画は [_NoteCardBody] に委譲する。
/// アンラップを [_NoteCardBody] の build 内で行うと、ラッパー側の State も
/// 生成されて subNote 購読が二重になるため、ここで解決してから渡す。
class NoteCard extends ConsumerWidget {
  final NoteModel note;
  final bool navigatable;
  final UserModel? pinnedByUser;

  /// 「〇〇 がリアクション」ヘッダーに出すユーザーとリアクションのキー。
  /// プロフィールのリアクション一覧で使う。
  final NoteReactedBy? reactedBy;

  /// 「〇〇 が引用」などの通知ヘッダー。通知欄で使う。
  final NoteNotifiedBy? notifiedBy;
  final VoidCallback? onPinnedChanged;
  final VoidCallback? onUnfavorited;
  final Widget? trailing;

  /// 表示中のチャンネルタイムラインのチャンネルID。
  /// そのチャンネルのタイムラインでは全ノートが同じチャンネルなので、
  /// このチャンネルのノートにだけチャンネルラベルを出さない。
  final String? contextChannelId;
  const NoteCard({
    super.key,
    required this.note,
    this.navigatable = true,
    this.pinnedByUser,
    this.reactedBy,
    this.notifiedBy,
    this.onPinnedChanged,
    this.onUnfavorited,
    this.trailing,
    this.contextChannelId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 引用なしリノートは、中身のノートを描画してリノート情報をヘッダーとして添える。
    if (note.isPureRenote) {
      final activeAccount = ref.read(activeAccountProvider);
      return _NoteCardBody(
        note: note.renote!,
        navigatable: navigatable,
        renoteUser: note.user,
        isMyRenote: activeAccount?.userId == note.user.id,
        renoteWrapperNoteId: note.id,
        renoteVisibility: note.visibility,
        reactedBy: reactedBy,
        notifiedBy: notifiedBy,
        contextChannelId: contextChannelId,
      );
    }

    return _NoteCardBody(
      note: note,
      navigatable: navigatable,
      pinnedByUser: pinnedByUser,
      reactedBy: reactedBy,
      notifiedBy: notifiedBy,
      onPinnedChanged: onPinnedChanged,
      onUnfavorited: onUnfavorited,
      trailing: trailing,
      contextChannelId: contextChannelId,
    );
  }
}

class _NoteCardBody extends ConsumerStatefulWidget {
  final NoteModel note;
  final bool navigatable;
  final UserModel? renoteUser;
  final bool isMyRenote;
  final String? renoteWrapperNoteId;
  final String? renoteVisibility;
  final UserModel? pinnedByUser;
  final NoteReactedBy? reactedBy;
  final NoteNotifiedBy? notifiedBy;
  final VoidCallback? onPinnedChanged;
  final VoidCallback? onUnfavorited;
  final Widget? trailing;
  final String? contextChannelId;
  const _NoteCardBody({
    required this.note,
    this.navigatable = true,
    this.renoteUser,
    this.isMyRenote = false,
    this.renoteWrapperNoteId,
    this.renoteVisibility,
    this.pinnedByUser,
    this.reactedBy,
    this.notifiedBy,
    this.onPinnedChanged,
    this.onUnfavorited,
    this.trailing,
    this.contextChannelId,
  });

  @override
  ConsumerState<_NoteCardBody> createState() => _NoteCardState();
}

class _NoteCardState extends ConsumerState<_NoteCardBody> {
  late Map<String, int> _localReactions;
  String? _myReaction;
  StreamSubscription<NoteUpdateEvent>? _noteUpdateSub;
  StreamSubscription<void>? _reconnectSub;
  // 購読時に取得した StreamingService をキャッシュする。
  // dispose() 内では `ref` を使用できない（"Cannot use ref after the widget
  // was disposed" 例外になり、その例外がツリー破棄を中断して ScrollPosition
  // 漏れ等の二次障害を招く）ため、キャッシュ経由で unsubNote する。
  StreamingService? _streaming;
  PollModel? _localPoll;
  bool _isVoting = false;
  // このデバイスから送信したリアクション操作に対する WebSocket エコーの待ち数。
  // 0 のときに届いたイベントは別端末からの操作として反映する。
  int _pendingLocalEvents = 0;
  // リアクション操作は、この State が破棄された後も完了まで走ることがある
  // （_handleReaction 参照）。破棄後は ref も context も使えないため控えておく。
  late final ProviderContainer _container;
  ScaffoldMessengerState? _messenger;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    _localReactions = Map.from(widget.note.reactions);
    _myReaction = widget.note.myReaction;
    _localPoll = widget.note.poll;
    WidgetsBinding.instance.addPostFrameCallback((_) => _subscribeNote());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  void _subscribeNote() {
    final streaming = ref.read(streamingServiceProvider);
    if (streaming == null) return;
    _streaming = streaming;
    final noteId = widget.note.id;
    streaming.subNote(noteId);
    _noteUpdateSub = streaming.noteUpdateStream
        .where((e) => e.noteId == noteId)
        .listen(_onNoteUpdate);
    // 再接続時は切断中に取りこぼしたリアクション等をサーバーから再取得する
    _reconnectSub = streaming.reconnectedStream.listen((_) => _refreshState());
  }

  /// 切断中に失われたリアクション・投票状態をサーバーの最新値で再同期する。
  Future<void> _refreshState() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;
    try {
      final fresh = await api.getNote(widget.note.id);
      if (!mounted) return;
      final myReactionChanged = fresh.myReaction != _myReaction;
      setState(() {
        _localReactions = Map.from(fresh.reactions);
        _myReaction = fresh.myReaction;
        _localPoll = fresh.poll;
        // 切断中に送信したローカル操作のエコー待ちは届かないためリセットする
        _pendingLocalEvents = 0;
      });
      // 切断中に別端末で付け外しした自分のリアクションは、一覧へも書き戻さないと
      // カードが作り直されたときにハイライトが元に戻る。他人のリアクションによる
      // 件数の変化だけでは書き戻さない（再接続のたびに表示中の全カードが
      // 一覧を更新することになるため）。
      if (myReactionChanged) _publishReactionState(widget.note.id);
    } catch (_) {
      // ノートが削除されている等のケースは無視する
    }
  }

  void _onNoteUpdate(NoteUpdateEvent event) {
    if (!mounted) return;
    // 投票イベントはここでは処理しない（ローカル更新は投票操作時に行う）
    if (event.type == 'pollVoted') return;

    final activeUserId = ref.read(activeAccountProvider)?.userId;
    final isSelf = event.userId == activeUserId;

    if (isSelf) {
      // このデバイスから送信した操作のエコーバックはスキップする。
      // _pendingLocalEvents > 0 の場合はこのデバイスからの操作に対応するエコー。
      // 0 の場合は同一アカウントの別端末からの操作なので通常通り反映する。
      if (_pendingLocalEvents > 0) {
        _pendingLocalEvents--;
        return;
      }
      // 破棄済みのカードが送信した操作のエコーは、作り直された後のカードに届く。
      // その操作は書き戻しで反映済みのことがあるため、重ねて数えない。
      if (event.type == 'reacted' && event.reaction == _myReaction) return;
      if (event.type == 'unreacted' && _myReaction == null) return;
      // 同じノートを表示している別のカード（詳細画面など）がこのデバイスで
      // 行った操作のエコーで、その結果がすでに書き戻されている場合。
      // 応答がエコーより先に届くとこの順になる。ここで自前の状態に加算して
      // 書き戻すと、操作したカードの正しい件数を上書きしてしまうため、
      // 書き戻し済みの状態に揃えるだけにする。
      final latest = _container.read(noteReactionChangeProvider);
      final expected = event.type == 'reacted' ? event.reaction : null;
      if ((event.type == 'reacted' || event.type == 'unreacted') &&
          latest != null &&
          latest.noteId == widget.note.id &&
          latest.myReaction == expected) {
        setState(() {
          _localReactions = Map.of(latest.reactions);
          _myReaction = latest.myReaction;
        });
        return;
      }
    }

    setState(() {
      if (event.type == 'reacted' && event.reaction != null) {
        _incrementReaction(event.reaction!);
        // 同一アカウントが別端末でリアクションした場合は myReaction も更新
        if (isSelf) _myReaction = event.reaction;
      } else if (event.type == 'unreacted' && event.reaction != null) {
        _decrementReaction(event.reaction!);
        // 同一アカウントが別端末でリアクション解除した場合は myReaction をクリア
        if (isSelf) _myReaction = null;
      }
    });
    // 別端末での自分の操作は、一覧へも書き戻さないとカードが作り直されたときに
    // ハイライトが元に戻る。他人のリアクションは書き戻さない（表示中のノートに
    // リアクションが付くたびに全一覧が更新され、再描画が増えるため）。
    if (isSelf &&
        event.reaction != null &&
        (event.type == 'reacted' || event.type == 'unreacted')) {
      _publishReactionState(widget.note.id);
    }
  }

  /// 現在のリアクション状態を、ノートを保持している一覧・画面へ書き戻す。
  ///
  /// State の破棄後にも呼ばれるため（[_handleReaction] 参照）、ref ではなく
  /// 控えておいた [_container] を使う。
  void _publishReactionState(String noteId) {
    _container
        .read(noteReactionChangeProvider.notifier)
        .state = NoteReactionChange(
      noteId: noteId,
      reactions: Map.of(_localReactions),
      myReaction: _myReaction,
    );
  }

  void _onMentionTap(String username, String? host) =>
      openMentionedUser(context, ref, username, host);

  Future<void> _handleVote(int idx) async {
    final api = ref.read(misskeyApiProvider);
    if (api == null || _localPoll == null || _isVoting) return;
    final choice = _localPoll!.choices[idx];
    if (choice.isVoted) return;
    if (!_localPoll!.multiple && _localPoll!.choices.any((c) => c.isVoted)) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('既に投票済みです')));
      }
      return;
    }

    setState(() => _isVoting = true);
    try {
      await api.votePoll(widget.note.id, idx);
      // optimistic update
      final updated = _localPoll!.choices.toList();
      final prev = updated[idx];
      updated[idx] = PollChoiceModel(
        text: prev.text,
        votes: prev.votes + 1,
        isVoted: true,
      );
      _localPoll = PollModel(
        multiple: _localPoll!.multiple,
        expiresAt: _localPoll!.expiresAt,
        choices: updated,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(apiErrorMessage(e, fallback: '投票に失敗しました'))),
        );
      }
    } finally {
      if (mounted) setState(() => _isVoting = false);
    }
  }

  /// ピッカーが返す `:name:` を、サーバーが返すキーの形式 `:name@.:` に揃える。
  ///
  /// 表記が違うままだと、同じ絵文字のチップが2つに分かれ、自分のリアクションの
  /// エコーとの照合もできない。
  static String _toReactionKey(String reaction) =>
      reaction.length > 2 &&
          reaction.startsWith(':') &&
          reaction.endsWith(':') &&
          !reaction.contains('@')
      ? '${reaction.substring(0, reaction.length - 1)}@.:'
      : reaction;

  // リアクション Chip またはピッカーからのリアクション操作を一元処理
  //
  // ピッカーを開いている間やAPIの応答待ちの間に、新着の挿入でカードが作り直されて
  // この State が破棄されることがある。操作自体は完了させる必要があるので、
  // ここでは ref と context に頼らず、後続のカードへは書き戻し経由で結果を渡す。
  Future<void> _handleReaction(String reaction) async {
    final container = _container;
    final api = container.read(misskeyApiProvider);
    if (api == null) return;
    final accountId = container.read(activeAccountProvider)?.id;
    final noteId = widget.note.id;
    final key = _toReactionKey(reaction);

    void commit(VoidCallback change) {
      if (mounted) {
        setState(change);
      } else {
        change();
      }
      // 応答待ちの間にアカウントが切り替わった場合、同じサーバーの別アカウントの
      // タイムラインに自分のリアクションとして書き込まないようにする。
      if (container.read(activeAccountProvider)?.id != accountId) return;
      _publishReactionState(noteId);
    }

    try {
      if (_myReaction != null) {
        // すでにリアクション済み
        if (_myReaction == key) {
          // 同じリアクション → 削除
          _pendingLocalEvents++;
          try {
            await api.deleteReaction(noteId);
          } catch (e) {
            _pendingLocalEvents--;
            rethrow;
          }
          commit(() {
            _decrementReaction(_myReaction!);
            _myReaction = null;
          });
        } else {
          // 別のリアクション → 削除してから追加
          final old = _myReaction!;
          _pendingLocalEvents++;
          try {
            await api.deleteReaction(noteId);
          } catch (e) {
            _pendingLocalEvents--;
            rethrow;
          }
          commit(() {
            _decrementReaction(old);
            _myReaction = null;
          });
          _pendingLocalEvents++;
          try {
            await api.createReaction(noteId, reaction);
          } catch (e) {
            _pendingLocalEvents--;
            rethrow;
          }
          commit(() {
            _incrementReaction(key);
            _myReaction = key;
          });
        }
      } else {
        // 未リアクション → 追加
        _pendingLocalEvents++;
        try {
          await api.createReaction(noteId, reaction);
        } catch (e) {
          _pendingLocalEvents--;
          rethrow;
        }
        commit(() {
          _incrementReaction(key);
          _myReaction = key;
        });
      }
    } catch (e) {
      if (mounted) {
        showApiErrorSnackBar(context, e, fallback: 'リアクションに失敗しました');
      } else {
        _messenger?.showSnackBar(
          SnackBar(
            content: Text(apiErrorMessage(e, fallback: 'リアクションに失敗しました')),
          ),
        );
      }
    }
  }

  @override
  void didUpdateWidget(_NoteCardBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // タイムライン更新でnoteが差し替わった場合に同期
    if (oldWidget.note.id != widget.note.id) {
      _localReactions = Map.from(widget.note.reactions);
      _myReaction = widget.note.myReaction;
      _localPoll = widget.note.poll;
      // 購読し直し
      final streaming = ref.read(streamingServiceProvider);
      if (streaming != null) {
        _streaming = streaming;
        _noteUpdateSub?.cancel();
        streaming.unsubNote(oldWidget.note.id);
        streaming.subNote(widget.note.id);
        _noteUpdateSub = streaming.noteUpdateStream
            .where((e) => e.noteId == widget.note.id)
            .listen(_onNoteUpdate);
      }
    } else if (oldWidget.note.myReaction != widget.note.myReaction ||
        !mapEquals(oldWidget.note.reactions, widget.note.reactions)) {
      // 破棄済みのカードや別タブの同じノートで行った操作の結果が、書き戻しで届いた場合
      _localReactions = Map.from(widget.note.reactions);
      _myReaction = widget.note.myReaction;
    }
  }

  @override
  void dispose() {
    _noteUpdateSub?.cancel();
    _reconnectSub?.cancel();
    // 購読カウントを解放する（参照カウントが 0 になれば unsubNote が送信される）。
    // dispose 内では ref を使えないため、購読時にキャッシュした参照を使う。
    _streaming?.unsubNote(widget.note.id);
    super.dispose();
  }

  Future<void> _showReactionUsers(String reactionKey) async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;

    final emojiResolver = EmojiResolver(
      reactionEmojis: widget.note.reactionEmojis,
      noteEmojis: widget.note.emojis,
      instanceEmojis: ref.read(customEmojiUrlMapProvider),
    );
    // future をビルダー内で作るとリビルドのたびに再リクエストされるため、
    // シートを開く前に1度だけ生成しておく。
    final usersFuture = api.getNoteReactions(
      widget.note.id,
      reaction: reactionKey,
    );
    // `@.`をリモート絵文字と同じく実ホスト名に置き換える。
    // API にはローカル表記のまま渡す必要があるので、置換は表示用の文字列にだけ行う。
    final host = ref.read(activeAccountProvider)?.host;
    final displayKey = host != null && reactionKey.endsWith('@.:')
        ? '${reactionKey.substring(0, reactionKey.length - 2)}$host:'
        : reactionKey;

    // 絵文字詳細はカスタム絵文字専用のため、Unicode 絵文字や URL を解決できない
    // 絵文字では長押しを無効にする（本文の絵文字長押しと同じ扱い）。
    final inner = _ReactionChip._inner(reactionKey);
    final emojiUrl = inner != null ? emojiResolver.resolve(inner) : null;
    // 本文中の絵文字と同じくホスト部を除いた名前で開く。詳細シートは名前と
    // URL の両方が一致したときだけローカル絵文字として扱うため、同名の
    // リモート絵文字がローカル絵文字と取り違えられることはない。
    final emojiName = inner?.split('@').first;

    await showUserListSheet(
      context,
      // ホスト名を含むキーは長くなりやすく、1行に並べると閉じるボタンと衝突して
      // はみ出すため、キーは2段目に分けて折り返せるようにしている。
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                // ユーザー一覧シート上に重ねて開くため、シート内の context を使う。
                child: Builder(
                  builder: (sheetCtx) => GestureDetector(
                    onLongPress: emojiUrl != null && emojiName != null
                        ? () => showCustomEmojiDetailSheet(
                            sheetCtx,
                            name: emojiName,
                            url: emojiUrl,
                          )
                        : null,
                    child: _ReactionEmojiImage(
                      reactionKey: reactionKey,
                      emojiResolver: emojiResolver,
                      size: 64,
                      fallbackStyle: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Text(displayKey, style: Theme.of(context).textTheme.titleSmall),
        ],
      ),
      usersFuture: usersFuture,
      emptyMessage: '該当するユーザーはいません',
    );
  }

  void _incrementReaction(String key) {
    _localReactions[key] = (_localReactions[key] ?? 0) + 1;
  }

  void _decrementReaction(String key) {
    final current = _localReactions[key] ?? 0;
    if (current <= 1) {
      _localReactions.remove(key);
    } else {
      _localReactions[key] = current - 1;
    }
  }

  Widget _buildChannelLabel(BuildContext context, ChannelModel channel) {
    final theme = Theme.of(context);
    final color = colorFromHex(channel.color) ?? theme.colorScheme.secondary;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(Icons.tv, size: 14, color: color),
          const SizedBox(width: 4),
          Expanded(
            // 行の空白部分のタップはノート詳細へ通すため
            // ラベルの文字部分だけを反応させる
            child: Align(
              alignment: Alignment.centerLeft,
              child: GestureDetector(
                // ノートに埋め込まれた channel は関係フィールドを含まないが、
                // 詳細画面は表示直後に channels/show で取り直すため、
                // 名前を先に出す目的で初期データとして渡す
                onTap: () =>
                    context.push('/channels/${channel.id}', extra: channel),
                child: Text(
                  channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final theme = Theme.of(context);
    final settings = ref.watch(settingsProvider);
    final cwExpanded = ref.watch(
      cwExpandProvider.select((ids) => ids.contains(note.id)),
    );
    // インスタンスの絵文字マップとノート固有の絵文字を参照だけで束ねる。
    // マージした Map を作るとノート1枚の描画ごとに全カスタム絵文字を
    // 複製することになるため、リゾルバ経由で引く。
    final emojiResolver = EmojiResolver(
      reactionEmojis: note.reactionEmojis,
      noteEmojis: note.emojis,
      instanceEmojis: ref.watch(customEmojiUrlMapProvider),
    );
    // 絵文字詳細は、ノート詳細画面で開いているノート（遷移しないカード）の
    // 本文だけで出す仕様。引用ノート・CW・名前の絵文字は対象外。
    final void Function(String, String)? onEmojiLongPress = widget.navigatable
        ? null
        : (name, url) =>
              showCustomEmojiDetailSheet(context, name: name, url: url);

    // 投票の合計票数は選択肢ごとに変わらないため、ループの外で1度だけ求める
    final pollTotalVotes =
        _localPoll?.choices.fold<int>(0, (p, e) => p + e.votes) ?? 0;

    final showChannelLabel =
        note.channel != null && note.channel!.id != widget.contextChannelId;

    final instance = settings.showInstanceTicker ? note.user.instance : null;
    final instanceTicker = instance != null
        ? Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: InstanceTicker(instance: instance, host: note.user.host),
          )
        : null;
    // 「○○がリノート」「○○が引用」のような誰の行為かを示すヘッダーは、
    // カードの見出しとして一番上に置き、ティッカーはノート作者の所属として本文側に寄せる。
    final tickerBelowHeader =
        widget.renoteUser != null || widget.notifiedBy != null;

    final card = Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          instanceTicker != null && !tickerBelowHeader
              ? 16
              : widget.renoteUser != null ||
                    note.reply != null ||
                    widget.pinnedByUser != null ||
                    widget.reactedBy != null ||
                    widget.notifiedBy != null
              ? 4
              : 12,
          12,
          4,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (instanceTicker != null && !tickerBelowHeader)
              instanceTicker,
            // ピン留めヘッダー
            if (widget.pinnedByUser != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.push_pin_outlined,
                      size: 14,
                      color: theme.colorScheme.secondary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: UserNameText(
                        widget.pinnedByUser!,
                        suffix: ' がピン留め',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // 通知ヘッダー
            if (widget.notifiedBy case final notifiedBy?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      notifiedBy.icon,
                      size: 14,
                      color: theme.colorScheme.secondary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: UserNameText(
                        notifiedBy.user,
                        suffix: notifiedBy.suffix,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // リアクションヘッダー
            if (widget.reactedBy case final reactedBy?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.add_reaction_outlined,
                      size: 14,
                      color: theme.colorScheme.secondary,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: UserNameText(
                        reactedBy.user,
                        suffix: ' がリアクション',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    // 絵文字も Flexible にすると、絵文字が小さくても名前の幅が
                    // 行の半分までに制限されるため、固定の上限で名前の幅を確保する。
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: _ReactionEmojiImage(
                        reactionKey: reactedBy.reaction,
                        emojiResolver: emojiResolver,
                        size: 16,
                        fallbackStyle: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            // リノートヘッダー
            if (widget.renoteUser != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.repeat,
                      size: 14,
                      color: theme.colorScheme.tertiary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      // ヘッダー行の空白部分までタップ領域にすると、ノート詳細を開くつもりの
                      // タップを奪ってしまうため、ラベルの文字部分だけを反応させる
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: GestureDetector(
                          onTap: () =>
                              context.push('/profile/${widget.renoteUser!.id}'),
                          child: UserNameText(
                            widget.renoteUser!,
                            suffix: ' がリノート',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.tertiary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.renoteVisibility != null)
                      Tooltip(
                        message:
                            AppConstants.visibilityLabels[widget
                                .renoteVisibility] ??
                            widget.renoteVisibility!,
                        child: Icon(
                          visibilityIcon(widget.renoteVisibility!),
                          size: 14,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    if (widget.renoteVisibility != null && widget.isMyRenote)
                      const SizedBox(width: 4),
                    if (widget.isMyRenote)
                      _UnrenoteButton(
                        originalNoteId: note.id,
                        renoteWrapperNoteId: widget.renoteWrapperNoteId!,
                      ),
                  ],
                ),
              ),
            if (instanceTicker != null && tickerBelowHeader)
              instanceTicker,
            // 返信先ヘッダー
            if (note.reply != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.reply,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Re: ${note.reply!.user.acct}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // ユーザー情報
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: () => context.push('/profile/${note.user.id}'),
                  child: UserAvatar(
                    avatarUrl: note.user.avatarUrl,
                    decorations: note.user.avatarDecorations,
                    radius: settings.avatarRadius,
                    iconSize: settings.avatarRadius,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () => context.push('/profile/${note.user.id}'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        UserNameText(
                          note.user,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          note.user.acct,
                          style: theme.textTheme.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
                Text(
                  formatNoteDateTime(
                    note.createdAt,
                    relative: settings.dateTimeRelative,
                    timezoneOffsetHours: settings.timezoneOffsetHours,
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                if (note.visibility != AppConstants.visibilityPublic)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      visibilityIcon(note.visibility),
                      size: 14,
                      color: theme.colorScheme.outline,
                    ),
                  ),
                if (widget.trailing != null) widget.trailing!,
              ],
            ),

            // CWバー（content warningがある場合）
            if (note.cw != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: CwBar(
                  cw: note.cw!,
                  expanded: cwExpanded,
                  onTap: () =>
                      ref.read(cwExpandProvider.notifier).toggle(note.id),
                  emojiResolver: emojiResolver,
                  enableAnimations: settings.mfmAnimation,
                  onMentionTap: _onMentionTap,
                  onEmojiLongPress: onEmojiLongPress,
                ),
              ),

            // 本文（MFM レンダリング）
            if (note.text != null && (note.cw == null || cwExpanded))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: settings.collapseNote
                    ? _CollapsibleNoteContent(
                        maxHeight: 300,
                        contentId: note.text!,
                        child: MfmContent(
                          text: note.text!,
                          emojiResolver: emojiResolver,
                          style: TextStyle(fontSize: settings.fontSize),
                          enableAnimations: settings.mfmAnimation,
                          onMentionTap: _onMentionTap,
                          onEmojiLongPress: onEmojiLongPress,
                        ),
                      )
                    : MfmContent(
                        text: note.text!,
                        emojiResolver: emojiResolver,
                        style: TextStyle(fontSize: settings.fontSize),
                        enableAnimations: settings.mfmAnimation,
                        onMentionTap: _onMentionTap,
                        onEmojiLongPress: onEmojiLongPress,
                      ),
              ),

            // 引用リノート（quote）がある場合は埋め込み表示。
            // Misskey Web と同じく引用もCWの中身として扱い、折りたたみ中は隠す。
            if (note.renote != null && (note.cw == null || cwExpanded))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _QuotedNote(
                  note: note.renote!,
                  emojiResolver: emojiResolver,
                  fontSize: settings.fontSize,
                  onMentionTap: _onMentionTap,
                ),
              ),

            // OGPカード（本文にURLが含まれる場合）。
            // 通信量節約モードではOGPの取得自体が通信になるため、カードごと出さない。
            if (note.text != null &&
                (note.cw == null || cwExpanded) &&
                !ref.watch(dataSaverModeProvider).blocksMedia)
              Builder(
                builder: (_) {
                  final url = MfmContent.extractFirstUrl(note.text!);
                  if (url == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OgpCard(url: url),
                  );
                },
              ),

            // 添付メディア（CWがある場合は展開時のみ表示）
            if (note.files.isNotEmpty && (note.cw == null || cwExpanded))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _MediaGrid(files: note.files, noteId: note.id),
              ),

            // 投票（Poll）がある場合の表示
            if (_localPoll != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: List.generate(_localPoll!.choices.length, (i) {
                    final choice = _localPoll!.choices[i];
                    final pct = pollTotalVotes > 0
                        ? (choice.votes / pollTotalVotes)
                        : 0.0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        onTap: _isVoting ? null : () => _handleVote(i),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: choice.isVoted
                                ? Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest
                                : Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Theme.of(
                                context,
                              ).colorScheme.outlineVariant,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      choice.text,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodyMedium,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${choice.votes}票',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(
                                  value: pct,
                                  minHeight: 6,
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),

            // チャンネルラベル（Web版と同じく本文・添付類の下、リアクションの上）
            if (showChannelLabel) _buildChannelLabel(context, note.channel!),

            // リアクション（ローカル状態から表示）
            if (_localReactions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: _localReactions.entries.map((e) {
                    final isSelected = _myReaction == e.key;
                    final isRemote = _ReactionChip._isRemote(e.key);
                    return _ReactionChip(
                      reactionKey: e.key,
                      count: e.value,
                      isSelected: isSelected,
                      isRemote: isRemote,
                      emojiResolver: emojiResolver,
                      onTap: isRemote ? null : () => _handleReaction(e.key),
                      onLongPress: () => _showReactionUsers(e.key),
                    );
                  }).toList(),
                ),
              ),

            // アクションボタン
            _ActionBar(
              note: note,
              onReaction: _handleReaction,
              onPinnedChanged: widget.onPinnedChanged,
              onUnfavorited: widget.onUnfavorited,
            ),
          ],
        ),
      ),
    );

    if (!widget.navigatable) return card;
    return GestureDetector(
      onTap: () => context.push('/note/${note.id}', extra: note),
      child: card,
    );
  }
}

// ---- 引用ノート埋め込みウィジェット ----
class _QuotedNote extends ConsumerWidget {
  final NoteModel note;
  final EmojiResolver emojiResolver;
  final double fontSize;
  final void Function(String username, String? host)? onMentionTap;

  const _QuotedNote({
    required this.note,
    this.emojiResolver = EmojiResolver.empty,
    this.fontSize = 14.0,
    this.onMentionTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final displayNote = note.isPureRenote ? note.renote! : note;
    // 展開状態は引用元ノートIDで共有する。同じノートを TL 上で単体表示したときと
    // 開閉状態が揃うので、片方で読んだ CW をもう片方で再度開く手間がない。
    final cwExpanded = ref.watch(
      cwExpandProvider.select((ids) => ids.contains(displayNote.id)),
    );
    final showContent = displayNote.cw == null || cwExpanded;

    return InkWell(
      onTap: () => context.push('/note/${displayNote.id}', extra: displayNote),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                UserAvatar(
                  avatarUrl: displayNote.user.avatarUrl,
                  radius: 12,
                  iconSize: 12,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      UserNameText(
                        displayNote.user,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        displayNote.user.acct,
                        style: theme.textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (displayNote.cw != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: CwBar(
                  cw: displayNote.cw!,
                  expanded: cwExpanded,
                  onTap: () => ref
                      .read(cwExpandProvider.notifier)
                      .toggle(displayNote.id),
                  emojiResolver: emojiResolver,
                  onMentionTap: onMentionTap,
                ),
              ),
            if (displayNote.text != null && showContent)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: MfmContent(
                  text: displayNote.text!,
                  emojiResolver: emojiResolver,
                  style: TextStyle(fontSize: fontSize * 0.95),
                  enableAnimations: false,
                  onMentionTap: onMentionTap,
                ),
              ),
            if (displayNote.files.isNotEmpty && showContent)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _MediaGrid(
                  files: displayNote.files,
                  noteId: displayNote.id,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---- リアクション Chip（絵文字を画像表示） ----
class _ReactionChip extends ConsumerWidget {
  final String reactionKey;
  final int count;
  final bool isSelected;
  final bool isRemote;
  final EmojiResolver emojiResolver;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _ReactionChip({
    required this.reactionKey,
    required this.count,
    required this.isSelected,
    required this.emojiResolver,
    required this.onTap,
    this.onLongPress,
    this.isRemote = false,
  });

  /// `:name@.:` → `name@.`、`:name:` → `name`、それ以外は null
  static String? _inner(String key) {
    if (!key.startsWith(':') || !key.endsWith(':')) return null;
    return key.substring(1, key.length - 1);
  }

  /// `@` を含む、かつ `@.` ではない場合はリモート絵文字（リアクション不可）
  /// `:name@.:` はMisskeyがローカル絵文字を示すフォーマットなので押せる
  static bool _isRemote(String key) {
    final inner = _inner(key);
    if (inner == null) return false;
    final atIdx = inner.indexOf('@');
    if (atIdx < 0) return false;
    // `@.` はローカルサーバーを指すため、リモートとは見なさない
    final host = inner.substring(atIdx + 1);
    return host != '.';
  }

  static const double _baseEmojiSize = 18;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // 本文と違い Unicode 絵文字も同じ倍率で拡大する。チップでは絵文字が主役で、
    // カスタム絵文字と Unicode 絵文字が隣り合うため、片方だけ大きいと不揃いに見える。
    // 件数の数字は倍率に連動させない（チップの横幅が膨らみ、縮小時は読めなくなるため）。
    //
    // 設定倍率をそのまま掛けず平方根にしているのは、基準サイズが本文の文字より大きく、
    // チップには本文のような行の広がりの抑制もないため、同じ倍率では大きくなりすぎるから。
    // 縮小側も同じ式にすることで、最小設定でも絵文字を判別できる大きさが残る。
    final emojiScale = math.sqrt(
      ref.watch(settingsProvider.select((s) => s.customEmojiScale)),
    );

    final chipWidget = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isRemote
            ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5)
            : isSelected
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: isSelected && !isRemote
            ? Border.all(color: theme.colorScheme.primary, width: 1.5)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Opacity(
              opacity: isRemote ? 0.5 : 1.0,
              child: _ReactionEmojiImage(
                reactionKey: reactionKey,
                emojiResolver: emojiResolver,
                size: _baseEmojiSize * emojiScale,
                // Twemoji 未収録の新しい Unicode 絵文字は文字で表示されるため、これも揃えて拡大する
                fallbackStyle: TextStyle(fontSize: 14 * emojiScale),
              ),
            ),
          ),
          const SizedBox(width: 3),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 12,
              color: isRemote
                  ? theme.colorScheme.onSurface.withValues(alpha: 0.4)
                  : isSelected
                  ? theme.colorScheme.onPrimaryContainer
                  : theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );

    return InkWell(
      onTap: isRemote ? null : onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: chipWidget,
    );
  }
}

/// リアクションキーに対応する絵文字画像。
///
/// カスタム絵文字（`:name:` / `:name@host:`）はリゾルバで解決した URL を、
/// 解決できない場合は Unicode 絵文字として Twemoji の URL を表示する。
class _ReactionEmojiImage extends StatelessWidget {
  final String reactionKey;
  final EmojiResolver emojiResolver;
  final double size;
  final TextStyle? fallbackStyle;

  const _ReactionEmojiImage({
    required this.reactionKey,
    required this.emojiResolver,
    required this.size,
    this.fallbackStyle,
  });

  @override
  Widget build(BuildContext context) {
    final inner = _ReactionChip._inner(reactionKey);
    final imageUrl = inner != null
        ? emojiResolver.resolve(inner)
        : null; // カスタム絵文字でなければ Unicode 絵文字として扱う

    return ReactionImage(
      imageUrl: imageUrl ?? twemojiUrl(reactionKey),
      size: size,
      fallback: Text(reactionKey, style: fallbackStyle),
    );
  }
}

// ---- アクションバー ----
class _ActionBar extends ConsumerStatefulWidget {
  final NoteModel note;
  final Future<void> Function(String reaction) onReaction;
  final VoidCallback? onPinnedChanged;
  final VoidCallback? onUnfavorited;

  const _ActionBar({
    required this.note,
    required this.onReaction,
    this.onPinnedChanged,
    this.onUnfavorited,
  });

  @override
  ConsumerState<_ActionBar> createState() => _ActionBarState();
}

class _ActionBarState extends ConsumerState<_ActionBar> {
  bool _isRenoting = false;
  // お気に入り状態（nullは未知、trueは登録済み、falseは未登録）
  bool? _isFavorited;

  @override
  void initState() {
    super.initState();
    _isFavorited = widget.note.isFavorited;
  }

  @override
  void didUpdateWidget(_ActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.id != widget.note.id) {
      _isFavorited = widget.note.isFavorited;
    }
  }

  Future<void> _toggleFavorite(BuildContext context) async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;
    final current = _isFavorited ?? false;
    setState(() => _isFavorited = !current);
    try {
      if (current) {
        await api.deleteFavorite(widget.note.id);
        widget.onUnfavorited?.call();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('お気に入りから削除しました'),
              duration: Duration(seconds: 1),
            ),
          );
        }
      } else {
        await api.createFavorite(widget.note.id);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('お気に入りに追加しました'),
              duration: Duration(seconds: 1),
            ),
          );
        }
      }
    } catch (e) {
      // 失敗したら元に戻す
      if (mounted) setState(() => _isFavorited = current);
      if (context.mounted) {
        showApiErrorSnackBar(context, e, fallback: '操作に失敗しました');
      }
    }
  }

  Future<void> _showNoteMenu(BuildContext context) async {
    final activeAccount = ref.read(activeAccountProvider);
    final isOwn = activeAccount?.userId == widget.note.user.id;
    final api = ref.read(misskeyApiProvider);

    // お気に入り状態が未知の場合は notes/state で確認してからメニューを表示する
    if (_isFavorited == null && api != null) {
      try {
        final state = await api.getNoteState(widget.note.id);
        if (mounted) {
          setState(() => _isFavorited = state.isFavorited);
        }
      } catch (_) {
        if (mounted) setState(() => _isFavorited = false);
      }
      if (!mounted) return;
    }

    final isFavorited = _isFavorited ?? false;
    // ピン留め状態の判定に使う。ビルダー内で生成するとシートの再構築ごとに
    // リクエストが飛ぶため、開く前に1度だけ生成して表示と操作で共有する。
    final meFuture = isOwn ? api?.getMe() : null;

    final channel = widget.note.channel;
    final canRenote = widget.note.canRenoteBy(activeAccount?.userId);

    // ノートURLの構築
    final host = activeAccount?.host ?? '';
    final localNoteUrl = host.isNotEmpty
        ? 'https://$host/notes/${widget.note.id}'
        : null;
    // 投稿者がリモートアカウントの場合は uri がリモートURL
    final isRemoteUser = widget.note.user.host.isNotEmpty;
    final remoteNoteUrl = widget.note.uri;
    final otherAccounts = ref
        .read(accountProvider)
        .where((a) => a.id != activeAccount?.id)
        .toList();

    String buildReportComment() {
      final buf = StringBuffer();
      if (isRemoteUser && remoteNoteUrl != null) {
        buf.writeln('Note: $remoteNoteUrl');
      }
      if (localNoteUrl != null) {
        buf.writeln('Local Note: $localNoteUrl');
      }
      buf.writeln('-----');
      buf.write('');
      return buf.toString();
    }

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // テキストコピー（全員）
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('テキストをコピー'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final text = widget.note.text ?? '';
                  await Clipboard.setData(ClipboardData(text: text));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('テキストをコピーしました'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  }
                },
              ),
              // ブラウザで開く（全員）
              ListTile(
                leading: const Icon(Icons.open_in_browser),
                title: const Text('ブラウザで開く'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final account = ref.read(activeAccountProvider);
                  if (account == null) return;
                  final uri = Uri.parse(
                    'https://${account.host}/notes/${widget.note.id}',
                  );
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                },
              ),
              // チャンネル内で引用（チャンネルのノートのみ）
              if (channel != null)
                ListTile(
                  leading: const Icon(Icons.format_quote),
                  title: const Text('チャンネル内で引用'),
                  onTap: canRenote
                      ? () {
                          Navigator.pop(sheetCtx);
                          _openQuoteCompose(context, channelId: channel.id);
                        }
                      : null,
                ),
              // 引用してリノート（外部へのリノートを禁止しているチャンネル以外）
              if (widget.note.canRenoteOutsideChannel)
                ListTile(
                  leading: const Icon(Icons.format_quote),
                  title: const Text('引用してリノート'),
                  onTap: canRenote
                      ? () {
                          Navigator.pop(sheetCtx);
                          _openQuoteCompose(context);
                        }
                      : null,
                ),
              // 他のアカウントでリノート（複数アカウント登録時のみ）
              if (otherAccounts.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.repeat),
                  title: const Text('他のアカウントでリノート'),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await _renoteWithOtherAccount(context, otherAccounts);
                  },
                ),
              // クリップに追加（全員）
              ListTile(
                leading: const Icon(Icons.bookmark_add_outlined),
                title: const Text('クリップに追加'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await _addNoteToClip(context);
                },
              ),
              // お気に入り追加/削除（全員）
              ListTile(
                leading: Icon(
                  isFavorited ? Icons.star : Icons.star_outline,
                  color: isFavorited
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                title: Text(isFavorited ? 'お気に入りから削除' : 'お気に入りに追加'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await _toggleFavorite(context);
                },
              ),
              // 前後のタイムライン（全員）
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('前後のタイムラインを見る'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  // リノートのメニューでもリノートされた時刻ではなく、
                  // ノート自体の投稿時刻を起点にする（メニュー全体が中身の
                  // ノートを対象にしているのに合わせる）。
                  // TL 以外（プロフィール・検索等）から開いたらホームTL。
                  context.push(
                    timeMachineLocation(
                      timelineType:
                          TimelineTypeScope.maybeOf(context) ??
                          AppConstants.tabTypeHome,
                      at: widget.note.createdAt,
                      anchorNoteId: widget.note.id,
                    ),
                  );
                },
              ),
              // 削除 / ピン留め（自分の投稿のみ）
              if (isOwn) ...[
                // ピン留め（追加/解除）
                FutureBuilder<UserModel?>(
                  future: meFuture,
                  builder: (ctx, snap) {
                    final loading =
                        snap.connectionState != ConnectionState.done;
                    final me = snap.data;
                    final isPinned =
                        me?.pinnedNoteIds.contains(widget.note.id) == true;
                    return ListTile(
                      leading: const Icon(Icons.push_pin_outlined),
                      title: Text(
                        loading ? 'ピン留め...' : (isPinned ? 'ピン留め解除' : 'ピン留めに追加'),
                      ),
                      onTap: loading || api == null || me == null
                          ? null
                          : () async {
                              Navigator.pop(sheetCtx);
                              try {
                                // 表示に使った結果をそのまま使う（getMe の二重呼び出しを避ける）
                                final currentlyPinned = me.pinnedNoteIds
                                    .contains(widget.note.id);
                                if (!context.mounted) return;
                                if (currentlyPinned) {
                                  final confirmed = await confirmAction(
                                    context,
                                    ref,
                                    title: 'ピン留めを解除',
                                    message: 'ピン留めを解除してもよろしいですか？',
                                    confirmLabel: '解除',
                                  );
                                  if (!confirmed) return;

                                  await api.unpinNote(widget.note.id);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('ピン留めを解除しました'),
                                      ),
                                    );
                                    widget.onPinnedChanged?.call();
                                    final activeAccount = ref.read(
                                      activeAccountProvider,
                                    );
                                    if (activeAccount != null) {
                                      ref.invalidate(
                                        pinnedNotesProvider(
                                          activeAccount.userId,
                                        ),
                                      );
                                    }
                                  }
                                } else {
                                  await api.pinNote(widget.note.id);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('ピン留めしました')),
                                    );
                                    widget.onPinnedChanged?.call();
                                    final activeAccount = ref.read(
                                      activeAccountProvider,
                                    );
                                    if (activeAccount != null) {
                                      ref.invalidate(
                                        pinnedNotesProvider(
                                          activeAccount.userId,
                                        ),
                                      );
                                    }
                                  }
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  showApiErrorSnackBar(
                                    context,
                                    e,
                                    fallback: '操作に失敗しました',
                                  );
                                }
                              }
                            },
                    );
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    '削除',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await _deleteNote(context);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('削除して再編集'),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await _deleteAndEdit(context);
                  },
                ),
              ],
              // 通報（他人の投稿のみ）
              if (!isOwn)
                ListTile(
                  leading: Icon(
                    Icons.flag_outlined,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    '通報',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      builder: (_) => ReportAbuseSheet(
                        userId: widget.note.user.id,
                        initialComment: buildReportComment(),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteNote(BuildContext context) async {
    final confirmed = await confirmAction(
      context,
      ref,
      title: 'ノートを削除',
      message: 'このノートを削除しますか？この操作は取り消せません。',
      confirmLabel: '削除',
    );
    if (!confirmed) return;

    final api = ref.read(misskeyApiProvider);
    if (api == null) return;
    try {
      await api.deleteNote(widget.note.id);
      // 標準タイムライン（ホーム/ローカル/ソーシャル/グローバル）から該当ノートを削除する。
      // リスト・アンテナ・チャンネルのタブは対象外のため、次回の再取得まで表示が残る。
      for (final type in [
        AppConstants.tabTypeHome,
        AppConstants.tabTypeLocal,
        AppConstants.tabTypeSocial,
        AppConstants.tabTypeGlobal,
      ]) {
        ref.read(timelineProvider(type).notifier).removeNote(widget.note.id);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('投稿を削除しました'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        showApiErrorSnackBar(context, e, fallback: '削除に失敗しました');
      }
    }
  }

  Future<void> _deleteAndEdit(BuildContext context) async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;
    final note = widget.note;
    final confirmed = await confirmAction(
      context,
      ref,
      title: '削除して再編集',
      message: 'このノートを削除して再編集しますか？元のノートは削除され、この操作は取り消せません。',
      confirmLabel: '削除して再編集',
    );
    if (!confirmed) return;

    final router = ref.read(routerProvider);
    try {
      await api.deleteNote(note.id);
      router.push('/compose', extra: {'redraftNote': note});
    } catch (e) {
      if (context.mounted) {
        showApiErrorSnackBar(context, e, fallback: '削除に失敗しました');
      }
    }
  }

  Future<void> _addNoteToClip(BuildContext context) async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;

    // クリップ一覧を取得
    List<ClipModel> clips;
    try {
      clips = await api.getClips(limit: 100);
    } catch (e) {
      if (context.mounted) {
        showApiErrorSnackBar(context, e, fallback: 'クリップを取得できませんでした');
      }
      return;
    }

    if (!context.mounted) return;

    // クリップ一覧ボトムシートを表示
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) =>
          _ClipPickerSheet(clips: clips, noteId: widget.note.id),
    );
  }

  void _openQuoteCompose(BuildContext context, {String? channelId}) {
    context.push(
      '/compose',
      extra: {
        'renoteId': widget.note.id,
        'renoteToNote': widget.note,
        'channelId': channelId,
      },
    );
  }

  Future<void> _renoteWithOtherAccount(
    BuildContext context,
    List<AccountModel> accounts,
  ) async {
    final activeHost = ref.read(activeAccountProvider)?.host;
    if (activeHost == null) return;
    final account = await showModalBottomSheet<AccountModel>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RenoteWithOtherAccountSheet(
        note: widget.note,
        activeHost: activeHost,
        accounts: accounts,
      ),
    );
    if (account == null || !context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('${account.acct} でリノートしました')));
  }

  Future<void> _renote() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null || _isRenoting) return;

    final options = await confirmRenote(
      context,
      ref,
      note: widget.note,
      accountId: ref.read(activeAccountProvider)?.id ?? '',
    );
    if (!mounted || options == null) return;

    setState(() => _isRenoting = true);
    try {
      await api.renote(
        widget.note.id,
        visibility: options.visibility,
        channelId: options.channelId,
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('リノートしました')));
      }
    } catch (e) {
      if (mounted) {
        showApiErrorSnackBar(context, e, fallback: 'リノートに失敗しました');
      }
    } finally {
      if (mounted) setState(() => _isRenoting = false);
    }
  }

  Future<void> _pickReaction() async {
    final isRemoteNote = widget.note.uri != null;
    final onReaction = widget.onReaction;
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => EmojiPickerSheet(isRemoteNote: isRemoteNote),
    );
    // シートを開いている間に新着が挿入されると、カードが作り直されてこの State は
    // 破棄される。ユーザーの選択は有効なので、mounted では打ち切らない。
    if (name == null) return;
    await onReaction(name);
  }

  Future<void> _showRenoteUsers() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;

    // future をビルダー内で作るとリビルドのたびに再リクエストされるため、
    // シートを開く前に1度だけ生成しておく。
    final usersFuture = api.getNoteRenotes(widget.note.id);

    await showUserListSheet(
      context,
      title: Row(
        children: [
          const Icon(Icons.repeat, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'リノートしたユーザー',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ],
      ),
      usersFuture: usersFuture,
      emptyMessage: 'リノートしたユーザーはいません',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeAccount = ref.read(activeAccountProvider);
    final canRenote = widget.note.canRenoteBy(activeAccount?.userId);
    return Row(
      children: [
        _ActionButton(
          icon: Icons.chat_bubble_outline,
          count: widget.note.repliesCount,
          onTap: () => context.push(
            '/compose',
            extra: {'replyId': widget.note.id, 'replyToNote': widget.note},
          ),
        ),
        _ActionButton(
          icon: _isRenoting ? Icons.hourglass_empty : Icons.repeat,
          count: widget.note.renoteCount,
          onTap: canRenote ? _renote : null,
          onLongPress: widget.note.renoteCount > 0 ? _showRenoteUsers : null,
          color: canRenote
              ? theme.colorScheme.tertiary
              : theme.colorScheme.onSurface.withValues(alpha: 0.3),
        ),
        _ActionButton(
          icon: Icons.add_reaction_outlined,
          count: 0,
          onTap: _pickReaction,
        ),
        const Spacer(),
        IconButton(
          icon: const Icon(Icons.more_horiz, size: 18),
          onPressed: () => _showNoteMenu(context),
        ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final int count;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  const _ActionButton({
    required this.icon,
    required this.count,
    this.onTap,
    this.onLongPress,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = color ?? theme.colorScheme.outline;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: c),
            if (count > 0) ...[
              const SizedBox(width: 2),
              Text('$count', style: TextStyle(fontSize: 12, color: c)),
            ],
          ],
        ),
      ),
    );
  }
}

class _MediaGrid extends ConsumerWidget {
  final List<DriveFileModel> files;

  /// 通信量節約モードで「メディアを表示」を押したかをノート単位で記録するためのID。
  final String noteId;

  const _MediaGrid({required this.files, required this.noteId});

  Widget _wrapSensitive({
    required WidgetRef ref,
    required DriveFileModel file,
    required bool isRevealed,
    required Widget child,
  }) {
    if (!file.isSensitive) return child;
    final notifier = ref.read(sensitiveRevealProvider.notifier);
    if (isRevealed) {
      return Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned(
            top: 6,
            right: 6,
            child: Tooltip(
              message: 'ぼかす',
              child: GestureDetector(
                onTap: () => notifier.hide(file.id),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.visibility_off,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    // サイズは child に決めさせる。StackFit.expand だと動画のように
    // Column 直下（高さ無制限）で使われた際に h=Infinity が child へ伝播し、
    // レイアウト例外でタイムライン全体がスクロール不能になる。
    // loose ではなく passthrough なのは、グリッドのセル（tight 制約）内で
    // 画像が縮まずセル全体を埋めるようにするため。
    // ぼかし面全体を opaque でタップ可能にしているのは、ぼかし面自体は
    // ヒットテストされず、下の child（ビューア起動の GestureDetector）へ
    // タップが素通りしてぼかしたまま開いてしまうのを防ぐため。
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => notifier.reveal(file.id),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  color: Colors.black.withValues(alpha: 0.3),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(
                          Icons.visibility_off,
                          color: Colors.white,
                          size: 16,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'センシティブ',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (files.isEmpty) return const SizedBox.shrink();
    final revealedIds = ref.watch(sensitiveRevealProvider);

    // 音声・その他ファイルはタップするまで何も取得しない行表示なので、
    // 通信量節約モードでも保留の対象にしない。
    final visualFiles = files.where((f) => f.isImage || f.isVideo).toList();
    final deferVisuals =
        visualFiles.isNotEmpty &&
        ref.watch(dataSaverModeProvider).blocksMedia &&
        !ref.watch(dataSaverRevealProvider.select((s) => s.contains(noteId)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (deferVisuals)
          DataSaverMediaButton(
            count: visualFiles.length,
            totalBytes: visualFiles.fold(0, (sum, f) => sum + f.size),
            onPressed: () =>
                ref.read(dataSaverRevealProvider.notifier).reveal(noteId),
          )
        else ...[
          // ── 画像グリッド ──
          Builder(
            builder: (_) {
              final imageFiles = files.where((f) => f.isImage).toList();
              if (imageFiles.isEmpty) return const SizedBox.shrink();
              final count = imageFiles.length;
              return GridView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: count == 1 ? 1 : 2,
                  crossAxisSpacing: 4,
                  mainAxisSpacing: 4,
                  childAspectRatio: count == 1 ? 16 / 9 : 1,
                ),
                itemCount: count,
                itemBuilder: (ctx, i) {
                  final file = imageFiles[i];
                  return _wrapSensitive(
                    ref: ref,
                    file: file,
                    isRevealed: revealedIds.contains(file.id),
                    child: GestureDetector(
                      onTap: () => Navigator.push(
                        ctx,
                        MaterialPageRoute<void>(
                          builder: (_) => ImageViewerScreen(
                            files: imageFiles,
                            initialIndex: i,
                          ),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CachedNetworkImage(
                          cacheManager: AppCacheManager(),
                          imageUrl: file.thumbnailUrl ?? file.url,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),

          // ── 動画 ──
          ...files.where((f) => f.isVideo).map((f) {
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _wrapSensitive(
                ref: ref,
                file: f,
                isRevealed: revealedIds.contains(f.id),
                child: GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          MediaPlayerScreen(url: f.url, title: f.name),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (f.thumbnailUrl != null)
                            CachedNetworkImage(
                              cacheManager: AppCacheManager(),
                              imageUrl: f.thumbnailUrl!,
                              fit: BoxFit.cover,
                              errorWidget: (_, _, _) =>
                                  Container(color: Colors.black),
                            )
                          else
                            Container(color: Colors.black),
                          const Center(
                            child: CircleAvatar(
                              radius: 28,
                              backgroundColor: Colors.black54,
                              child: Icon(
                                Icons.play_arrow,
                                color: Colors.white,
                                size: 36,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ],

        // ── 音声 ──
        ...files
            .where((f) => f.isAudio)
            .map(
              (f) => Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _FileTile(
                  icon: Icons.audiotrack_outlined,
                  label: f.name,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => MediaPlayerScreen(
                        url: f.url,
                        title: f.name,
                        isAudio: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),

        // ── その他 ──
        ...files
            .where((f) => !f.isImage && !f.isVideo && !f.isAudio)
            .map(
              (f) => Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _FileTile(
                  icon: Icons.insert_drive_file_outlined,
                  label: f.name,
                  onTap: () async {
                    final uri = Uri.tryParse(f.url);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                ),
              ),
            ),
      ],
    );
  }
}

/// 音声・その他ファイルの行表示
class _FileTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _FileTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
            Icon(Icons.open_in_new, size: 14, color: theme.colorScheme.outline),
          ],
        ),
      ),
    );
  }
}

// ---- リノート解除ボタン ----

class _UnrenoteButton extends ConsumerStatefulWidget {
  final String originalNoteId; // 元ノートのID（API呼び出し用）
  final String renoteWrapperNoteId; // リノートラッパーのID（TL削除用）

  const _UnrenoteButton({
    required this.originalNoteId,
    required this.renoteWrapperNoteId,
  });

  @override
  ConsumerState<_UnrenoteButton> createState() => _UnrenoteButtonState();
}

class _UnrenoteButtonState extends ConsumerState<_UnrenoteButton> {
  bool _isLoading = false;

  Future<void> _unrenote() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null || _isLoading) return;

    final confirmed = await confirmAction(
      context,
      ref,
      title: 'リノートを解除',
      message: 'このリノートを解除しますか？',
      confirmLabel: '解除',
    );
    if (!mounted || !confirmed) return;

    setState(() => _isLoading = true);
    try {
      await api.unrenote(widget.originalNoteId);
      // 標準タイムライン（ホーム/ローカル/ソーシャル/グローバル）からリノートラッパーを削除する。
      // リスト・アンテナ・チャンネルのタブは対象外のため、次回の再取得まで表示が残る。
      for (final type in [
        AppConstants.tabTypeHome,
        AppConstants.tabTypeLocal,
        AppConstants.tabTypeSocial,
        AppConstants.tabTypeGlobal,
      ]) {
        ref
            .read(timelineProvider(type).notifier)
            .removeNote(widget.renoteWrapperNoteId);
      }
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('リノートを解除しました')));
      }
    } catch (e) {
      if (mounted) {
        showApiErrorSnackBar(context, e, fallback: 'リノート解除に失敗しました');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _isLoading
        ? const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : GestureDetector(
            onTap: _unrenote,
            behavior: HitTestBehavior.opaque,
            child: Tooltip(
              message: 'リノートを解除',
              child: Icon(
                Icons.repeat_one_outlined,
                size: 14,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          );
  }
}

// ---- 省略表示ウィジェット ----

/// [_CollapsibleNoteContent] 用のクリッパー。上端と（省略していないときの）下端は
/// 行からはみ出す絵文字のぶんだけ余裕を持たせる。
///
/// 下端を切るかどうかは `_overflows` ではなく実際の高さで判定する。`_overflows` は
/// 初回フレームの後に確定するため、それを使うと初回フレームだけ長文が
/// 省略されずに下へはみ出して描画されてしまう。
class _CollapseClipper extends CustomClipper<Rect> {
  final double maxHeight;

  const _CollapseClipper({required this.maxHeight});

  /// はみ出しを許す量。大きくした絵文字のはみ出しは文字サイズの数割程度なので十分に大きく取る。
  static const double _bleed = 64;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    0,
    -_bleed,
    size.width,
    size.height >= maxHeight ? size.height : size.height + _bleed,
  );

  @override
  bool shouldReclip(_CollapseClipper oldClipper) =>
      oldClipper.maxHeight != maxHeight;
}

class _CollapsibleNoteContent extends StatefulWidget {
  final Widget child;
  final double maxHeight;
  final String contentId;

  const _CollapsibleNoteContent({
    required this.child,
    required this.maxHeight,
    required this.contentId,
  });

  @override
  State<_CollapsibleNoteContent> createState() =>
      _CollapsibleNoteContentState();
}

class _CollapsibleNoteContentState extends State<_CollapsibleNoteContent> {
  final _scrollController = ScrollController();
  bool _expanded = false;
  bool _overflows = false;

  @override
  void initState() {
    super.initState();
    _scheduleOverflowCheck();
  }

  @override
  void didUpdateWidget(_CollapsibleNoteContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentId != widget.contentId) {
      _expanded = false;
      _overflows = false;
      _scheduleOverflowCheck();
    }
  }

  void _scheduleOverflowCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients &&
          _scrollController.position.maxScrollExtent > 0) {
        setState(() => _overflows = true);
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_expanded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          widget.child,
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setState(() => _expanded = false),
              child: const Text('折りたたむ'),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.maxHeight),
              // 大きくしたカスタム絵文字は行からはみ出して描画されるため、
              // スクロールビュー既定の四辺クリップだと先頭行・末尾行の絵文字が欠ける。
              // 省略の境界である下端だけを、省略しうるときに限って切る。
              child: ClipRect(
                clipper: _CollapseClipper(maxHeight: widget.maxHeight),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  physics: const NeverScrollableScrollPhysics(),
                  clipBehavior: Clip.none,
                  child: widget.child,
                ),
              ),
            ),
            if (_overflows)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          (theme.cardTheme.color ??
                                  theme.colorScheme.surfaceContainerLow)
                              .withValues(alpha: 0),
                          theme.cardTheme.color ??
                              theme.colorScheme.surfaceContainerLow,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (_overflows)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => setState(() => _expanded = true),
              child: const Text('続きを読む'),
            ),
          ),
      ],
    );
  }
}
// ---- クリップ選択ボトムシート ----

class _ClipPickerSheet extends ConsumerStatefulWidget {
  final List<ClipModel> clips;
  final String noteId;

  const _ClipPickerSheet({required this.clips, required this.noteId});

  @override
  ConsumerState<_ClipPickerSheet> createState() => _ClipPickerSheetState();
}

class _ClipPickerSheetState extends ConsumerState<_ClipPickerSheet> {
  bool _isProcessing = false;

  Future<void> _addToClip(ClipModel clip) async {
    final api = ref.read(misskeyApiProvider);
    if (api == null || _isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      await api.addNoteToClip(clipId: clip.id, noteId: widget.noteId);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('「${clip.name}」に追加しました')));
      }
    } catch (e) {
      if (mounted) {
        showApiErrorSnackBar(context, e, fallback: '追加に失敗しました');
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _createAndAdd() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null || _isProcessing) return;

    final nameController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新しいクリップを作成'),
        content: TextField(
          controller: nameController,
          decoration: const InputDecoration(
            labelText: 'タイトル',
            hintText: 'クリップのタイトルを入力',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('作成して追加'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final name = nameController.text.trim();
    if (name.isEmpty) return;

    setState(() => _isProcessing = true);
    try {
      final clip = await api.createClip(name: name);
      await api.addNoteToClip(clipId: clip.id, noteId: widget.noteId);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('「${clip.name}」に追加しました')));
      }
    } catch (e) {
      if (mounted) {
        showApiErrorSnackBar(context, e, fallback: 'クリップに追加できませんでした');
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            child: Row(
              children: [
                const Icon(Icons.bookmark_add_outlined),
                const SizedBox(width: 8),
                Text('クリップに追加', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                if (_isProcessing)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.add_circle_outline),
            title: const Text('新しいクリップを作成'),
            onTap: _isProcessing ? null : _createAndAdd,
          ),
          if (widget.clips.isNotEmpty) const Divider(height: 1),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.4,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: widget.clips.length,
              itemBuilder: (ctx, i) {
                final clip = widget.clips[i];
                return ListTile(
                  leading: Icon(
                    clip.isPublic ? Icons.bookmark : Icons.bookmark_outline,
                  ),
                  title: Text(clip.name),
                  subtitle: clip.description != null
                      ? Text(
                          clip.description!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : null,
                  onTap: _isProcessing ? null : () => _addToClip(clip),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
