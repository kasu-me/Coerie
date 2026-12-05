import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/api_error_message.dart';
import '../../data/models/note_model.dart';
import '../../shared/providers/misskey_api_provider.dart';
import '../../shared/providers/note_reaction_change_provider.dart';
import '../../shared/providers/word_mute_provider.dart';
import '../../shared/widgets/scroll_to_top_fab.dart';
import 'widgets/note_card.dart';

/// 指定した返信先IDから親を辿り、先祖ノートチェーン（古い順）を取得する。
///
/// family のキーは必ず ID（値の等価性が成立するもの）にすること。
/// NoteModel は == を実装していないため、キーにするとインスタンスが変わるたび
/// 別プロバイダーとして生成され、再取得と無制限のキャッシュ蓄積を招く。
final _ancestorsProvider = FutureProvider.autoDispose
    .family<List<NoteModel>, String>((ref, replyId) async {
      final api = ref.read(misskeyApiProvider);
      if (api == null) return [];

      final ancestors = <NoteModel>[];
      String? currentReplyId = replyId;

      while (currentReplyId != null) {
        try {
          final parent = await api.getNote(currentReplyId);
          ancestors.insert(0, parent);
          currentReplyId = parent.reply?.id;
        } catch (_) {
          break;
        }
      }

      return ancestors;
    });

/// 返信一覧。
///
/// 画面の主役ノート（ユーザーが明示的に開いたノート）と先祖チェーンは、
/// 会話が途切れて読めなくなるためワードミュートの対象にしない。
final _noteRepliesProvider = FutureProvider.autoDispose
    .family<List<NoteModel>, String>((ref, noteId) async {
      final api = ref.read(misskeyApiProvider);
      if (api == null) return [];
      final replies = await api.getNoteReplies(noteId);
      return ref.watch(wordMuteFilterProvider).apply(replies);
    });

class NoteDetailScreen extends ConsumerStatefulWidget {
  final NoteModel note;

  /// [note] が notes/show で取得した直後のものか。true なら取り直さない。
  final bool isFresh;

  const NoteDetailScreen({super.key, required this.note, this.isFresh = false});

  @override
  ConsumerState<NoteDetailScreen> createState() => _NoteDetailScreenState();
}

class _NoteDetailScreenState extends ConsumerState<NoteDetailScreen> {
  final _scrollController = ScrollController();

  /// notes/show で取り直したノート。取得できるまでは渡されたノートを表示する。
  NoteModel? _freshNote;

  /// 先祖・返信は FutureProvider の取得結果をそのまま表示しており書き戻せないため、
  /// この画面で受け取ったリアクション操作を表示時に重ねる。
  final _reactionLog = NoteReactionChangeLog();

  @override
  void initState() {
    super.initState();
    // 先祖・返信は ListView の children として作るので、記録を反映するには
    // 再描画が必要（スクロールで作り直されたカードは children から状態を取る）。
    ref.listenManual<NoteReactionChange?>(noteReactionChangeProvider, (
      prev,
      next,
    ) {
      if (next != null) setState(() => _reactionLog.record(next));
    });
    if (!widget.isFresh) _refetchNote();
  }

  /// 渡されたノートは、自分のリアクションを含め最新とは限らないため取り直す。
  ///
  /// タイムラインで埋め込まれている引用先には、Misskey が myReaction を付けない
  /// （まとめて取得する際に自分のリアクションを引くのは、外側のノートと
  /// 引用なしリノートの中身だけ）。また通知などの一覧が保持するノートは
  /// 取得した時点のままで、その後のリアクションが反映されていない。
  Future<void> _refetchNote() async {
    final api = ref.read(misskeyApiProvider);
    if (api == null) return;
    try {
      final fresh = await api.getNote(widget.note.id);
      if (!mounted) return;
      setState(() => _freshNote = fresh);
    } catch (_) {
      // 削除済みなどで取得できない場合は、渡されたノートのまま表示する
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 取り直しの応答より後に行った操作は記録の方が新しいので、記録を優先する
    final note = _reactionLog.apply(_freshNote ?? widget.note);
    // 返信でないノートは先祖を辿る必要がないため、プロバイダーを生成しない
    final rootReplyId = note.reply?.id;
    final ancestorsAsync = rootReplyId == null
        ? const AsyncValue<List<NoteModel>>.data([])
        : ref.watch(_ancestorsProvider(rootReplyId));
    final repliesAsync = ref.watch(_noteRepliesProvider(note.id));
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('スレッド')),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: ScrollToTopFab(scrollController: _scrollController),
      body: ListView(
        controller: _scrollController,
        children: [
          // ── 先祖ノート（上）: opacity を落とし文脈であることを示す ──
          ...ancestorsAsync.maybeWhen(
            data: (ancestors) => ancestors
                .map<Widget>(
                  (n) => Opacity(
                    opacity: 0.55,
                    child: NoteCard(
                      note: _reactionLog.apply(n),
                      navigatable: true,
                    ),
                  ),
                )
                .toList(),
            loading: () => [
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
            orElse: () => [],
          ),

          // ── フォーカスノート: primary 色の左ボーダーと淡い背景で強調 ──
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.18),
              border: Border(
                left: BorderSide(color: theme.colorScheme.primary, width: 3),
              ),
            ),
            child: NoteCard(note: note, navigatable: false),
          ),

          // ── 返信（下）: インデントしてスレッド感を演出 ──
          repliesAsync.when(
            data: (replies) {
              if (replies.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('返信はありません')),
                );
              }
              return Column(
                children: replies
                    .map(
                      (r) => Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: NoteCard(
                          note: _reactionLog.apply(r),
                          navigatable: true,
                        ),
                      ),
                    )
                    .toList(),
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(apiErrorMessage(e, fallback: '返信を読み込めませんでした')),
            ),
          ),
        ],
      ),
    );
  }
}
