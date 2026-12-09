import 'dart:async';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coerie/core/services/cache_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
// wechat_assets_picker が内部で package:provider を使うため、その
// DefaultAssetPickerProvider を読むためだけに import している。
// 本アプリの状態管理は Riverpod で統一しており、新規用途では使用しないこと。
import 'package:provider/provider.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/image_compression_level.dart';
import '../../core/errors/api_error_message.dart';
import '../../core/services/image_compression_service.dart';
import '../../data/local/hive_service.dart';
import '../../data/models/account_model.dart';
import '../../data/models/channel_model.dart';
import '../../data/models/custom_emoji_model.dart';
import '../../data/models/draft_local_file_model.dart';
import '../../data/models/draft_model.dart';
import '../../data/models/drive_file_model.dart';
import '../../data/models/note_draft_model.dart';
import '../../data/models/note_model.dart';
import '../../data/models/user_model.dart';
import '../../data/remote/misskey_api.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/mention_history_provider.dart';
import '../../shared/providers/account_visibility_provider.dart';
import '../../shared/utils/format_utils.dart';
import '../../shared/utils/media_type_utils.dart';
import '../../shared/utils/visibility_utils.dart';
import '../../shared/providers/settings_provider.dart';
import '../timeline/data_saver_reveal_provider.dart';
import '../../shared/providers/custom_emoji_provider.dart';
import '../draft/draft_provider.dart';
import '../scheduled_notes/scheduled_notes_provider.dart';
import 'emoji_picker_sheet.dart';
import '../../shared/utils/emoji_utils.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/custom_emoji_detail_sheet.dart';
import '../../shared/widgets/cw_bar.dart';
import '../../shared/widgets/mfm_content.dart';
import '../../shared/widgets/user_avatar.dart';

sealed class _AttachedMedia {}

final class _LocalMedia extends _AttachedMedia {
  final XFile file;
  ImageCompressionLevel compressionLevel;
  bool isSensitive;

  /// 圧縮中の Future。null の場合は圧縮しない（無圧縮）か非対象ファイル。
  Future<File>? compressFuture;

  _LocalMedia(this.file)
    : compressionLevel = ImageCompressionLevel.none,
      isSensitive = false,
      compressFuture = null;
}

final class _DriveMedia extends _AttachedMedia {
  final DriveFileModel driveFile;
  bool isSensitive;
  _DriveMedia(this.driveFile) : isSensitive = driveFile.isSensitive;
}

enum _MediaSource { gallery, osPicker, camera, drive, videoCamera, audio }

class ComposeScreen extends ConsumerStatefulWidget {
  final String? draftId;
  final String? replyId;
  final NoteModel? replyToNote;
  final String? renoteId;
  final NoteModel? renoteToNote;
  final String? initialText;
  final String? initialVisibility;
  final List<DriveFileModel>? initialFiles;
  final List<XFile>? initialLocalFiles;
  final String? initialCw;
  final String? initialChannelId;
  final bool initialIsSensitive;

  /// 編集する予約投稿。指定時は予約投稿の編集画面として開く。
  ///
  /// サーバーには下書きを1件だけ取得する API が無いため、ID ではなく
  /// 一覧で取得済みの内容をそのまま受け取る。
  final NoteDraftModel? scheduledDraft;

  /// 「削除して再編集」の元ノート。指定時はその内容・属性を引き継いで開く。
  ///
  /// 個別の initial* で渡すと、投稿画面に UI の無い属性（連合なし等）や
  /// 投票のように変換が要る項目まで呼び出し側に散らばるため、ノートごと受け取る。
  final NoteModel? redraftNote;

  const ComposeScreen({
    super.key,
    this.draftId,
    this.replyId,
    this.replyToNote,
    this.renoteId,
    this.renoteToNote,
    this.initialText,
    this.initialVisibility,
    this.initialFiles,
    this.initialLocalFiles,
    this.initialCw,
    this.initialChannelId,
    this.initialIsSensitive = false,
    this.scheduledDraft,
    this.redraftNote,
  });

  @override
  ConsumerState<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends ConsumerState<ComposeScreen> {
  late final TextEditingController _textController;
  late final TextEditingController _cwController;
  late String _visibility;
  String? _currentDraftId;

  // 返信先/引用元は下書きから復元することもあり、その場合は widget 側に無い。
  // 参照を1か所に寄せるため、widget 経由で来た分もここに写して使う。
  String? _replyId;
  NoteModel? _replyToNote;
  String? _renoteId;
  NoteModel? _renoteToNote;

  final List<_AttachedMedia> _attachedMedia = [];
  bool _isPosting = false;
  bool _isUploadingMedia = false;
  bool _cwEnabled = false;
  bool _showPreview = false;
  List<CustomEmojiModel> _emojiSuggestions = [];
  List<UserModel> _userSuggestions = [];

  /// 入力のたびに users/search-by-username-and-host を叩かないためのデバウンス
  Timer? _userSuggestDebounce;

  /// 検索結果の到着順が入れ替わっても古い候補で上書きしないための世代番号
  int _userSuggestSeq = 0;

  /// 補完から選んだユーザー。投稿時の履歴記録で API 問い合わせを省くために持つ。
  /// キーは `username@host`（小文字）。
  final Map<String, UserModel> _pickedMentionUsers = {};
  AccountModel? _selectedAccount;
  String? _selectedChannelId;
  String? _selectedChannelName;
  Map<String, dynamic>? _poll;

  /// 予約日時（端末のローカル時刻）。null なら即時投稿。
  DateTime? _scheduledAt;

  /// 編集中の予約投稿のサーバー上のID。
  ///
  /// 「今すぐ投稿」に切り替えた際は投稿前に予約を削除し、ここを null にする。
  /// その後の投稿が失敗してから予約し直した場合に、消えた予約を update しようと
  /// せず新規作成に回すため。
  String? _scheduledDraftId;

  bool get _isEditingScheduled => widget.scheduledDraft != null;

  // 以下は投稿画面に UI が無く、予約投稿の編集・削除して再編集で元の値を
  // そのまま送り直すためだけに持つ。落とすと「連合なしだったノートが連合
  // される」のように、ユーザーが変えていない属性が黙って変わってしまう。
  List<String> _inheritedVisibleUserIds = const [];
  bool _localOnly = false;
  String? _reactionAcceptance;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController();
    _cwController = TextEditingController();
    _currentDraftId = widget.draftId;
    _replyId = widget.replyId;
    _replyToNote = widget.replyToNote;
    _renoteId = widget.renoteId;
    _renoteToNote = widget.renoteToNote;
    // 投稿アカウントを現在のアクティブアカウントで初期化（グローバル切り替えなし）
    _selectedAccount = ref.read(activeAccountProvider);
    // アカウント別のデフォルト公開範囲で初期化
    final accountId = _selectedAccount?.id ?? '';
    _visibility = _clampVisibility(
      widget.initialVisibility ??
          ref.read(accountVisibilityProvider(accountId)),
    );

    if (widget.initialText != null) {
      _textController.text = widget.initialText!;
    }

    if (widget.initialCw != null) {
      _cwController.text = widget.initialCw!;
      _cwEnabled = true;
    }

    if (widget.initialFiles != null && widget.initialFiles!.isNotEmpty) {
      _attachedMedia.addAll(widget.initialFiles!.map((f) => _DriveMedia(f)));
    }

    if (widget.initialLocalFiles != null &&
        widget.initialLocalFiles!.isNotEmpty) {
      _attachedMedia.addAll(widget.initialLocalFiles!.map(_LocalMedia.new));
    }

    if (widget.draftId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        // 保存されているのはパスだけで実体が消えていることがあるため、
        // 読み込む前に取り除く。
        final removed = await ref
            .read(draftProvider.notifier)
            .pruneMissingLocalFiles(widget.draftId!);
        if (!mounted) return;
        final draft = ref
            .read(draftProvider.notifier)
            .getDraft(widget.draftId!);
        if (draft != null) {
          _textController.text = draft.text;
          setState(() {
            _visibility = draft.visibility;
            if (draft.cw != null && draft.cw!.isNotEmpty) {
              _cwController.text = draft.cw!;
              _cwEnabled = true;
            }
            _attachedMedia.addAll(_restoreAttachedMedia(draft));
            _replyId = draft.replyId;
            _renoteId = draft.renoteId;
            _selectedChannelId = draft.channelId;
            _selectedChannelName = draft.channelName;
          });
        }
        if (removed > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('端末から見つからない添付$removed件を除外しました')),
          );
        }
        if (draft != null) {
          await _restoreDraftRefs(
            replyId: draft.replyId,
            renoteId: draft.renoteId,
            channelId: draft.channelId,
          );
        }
      });
    }

    final scheduled = widget.scheduledDraft;
    if (scheduled != null) _loadScheduledDraft(scheduled);
    final redraft = widget.redraftNote;
    if (redraft != null) _loadRedraftNote(redraft);

    // 初期チャネルが渡されていれば名前を取得して表示
    _selectedChannelId =
        widget.initialChannelId ?? scheduled?.channelId ?? redraft?.channel?.id;
    _selectedChannelName = scheduled?.channelName ?? redraft?.channel?.name;
    if (_selectedChannelId != null && _selectedChannelName == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final account = _selectedAccount;
        if (account == null) return;
        final api = MisskeyApi(host: account.host, token: account.token);
        try {
          final ch = await api.getChannel(_selectedChannelId!);
          if (mounted) {
            setState(() => _selectedChannelName = ch.name);
          }
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    _userSuggestDebounce?.cancel();
    _textController.dispose();
    _cwController.dispose();
    super.dispose();
  }

  int get _charCount => _textController.text.length;
  int get _charLimit => AppConstants.defaultNoteLimit;
  bool get _isOverLimit => _charCount > _charLimit;

  Future<void> _handleCancel() async {
    final settings = ref.read(settingsProvider);
    if (_isEditingScheduled) {
      // 予約投稿の編集はローカル下書きに逃がさない。予約はサーバーに残って
      // いるので、閉じても変更が失われるだけで予約そのものは消えない。
      final discard = await confirmAction(
        context,
        ref,
        title: '変更を破棄',
        message: '予約投稿の変更を保存せずに閉じますか？',
        confirmLabel: '破棄',
      );
      if (discard && mounted) context.pop();
      return;
    }
    if ((_textController.text.trim().isEmpty && _attachedMedia.isEmpty) ||
        !settings.confirmDestructive) {
      context.pop();
      return;
    }
    final unsavable = _unsavableInDraft;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('内容が変更されています。下書き保存しますか？'),
        content: unsavable.isNotEmpty
            ? Text('${unsavable.join('・')}は下書きに保存されません。')
            : null,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('保存しない'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('保存する'),
          ),
        ],
      ),
    );
    if (result == null) return;
    if (!result) {
      if (mounted) context.pop();
      return;
    }
    await _saveDraft();
  }

  /// 未アップロードの添付を下書き保存用の形式に変換する。
  ///
  /// 圧縮は「圧縮後のファイル」ではなく設定値だけを持ち回す。こうしておくと
  /// 下書きを開き直した後でもレベルを変更できる。
  List<DraftLocalFileModel> _collectLocalFiles() {
    final result = <DraftLocalFileModel>[];
    for (var i = 0; i < _attachedMedia.length; i++) {
      final media = _attachedMedia[i];
      if (media is! _LocalMedia) continue;
      result.add(
        DraftLocalFileModel(
          path: media.file.path,
          compressionLevel: media.compressionLevel,
          isSensitive: media.isSensitive,
          position: i,
        ),
      );
    }
    return result;
  }

  /// 下書きの添付を、保存時の並び順のまま復元する。
  List<_AttachedMedia> _restoreAttachedMedia(DraftModel draft) {
    final restored = draft.files.map<_AttachedMedia>(_DriveMedia.new).toList();
    final locals = draft.localFiles.toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    for (final local in locals) {
      final media = _LocalMedia(XFile(local.path))
        ..isSensitive = local.isSensitive;
      _restoreCompression(media, local.compressionLevel);
      // 位置が不明（旧形式）または範囲外なら末尾に置く。
      if (local.position < 0 || local.position > restored.length) {
        restored.add(media);
      } else {
        restored.insert(local.position, media);
      }
    }
    return restored;
  }

  /// 下書きから復元した添付に、保存されていた圧縮レベルを適用する。
  /// 設定の既定値で上書きしないよう [_applyDefaultCompression] とは分けている。
  void _restoreCompression(_LocalMedia media, ImageCompressionLevel level) {
    final isCompressible = ImageCompressionService.isCompressible(
      media.file.path,
    );
    media.compressionLevel = isCompressible
        ? level
        : ImageCompressionLevel.none;
    media.compressFuture = media.compressionLevel == ImageCompressionLevel.none
        ? null
        : ImageCompressionService.compress(
            file: File(media.file.path),
            level: media.compressionLevel,
          );
  }

  /// 編集する予約投稿の内容を画面に読み込む。initState から呼ぶ。
  void _loadScheduledDraft(NoteDraftModel draft) {
    _scheduledDraftId = draft.id;
    _scheduledAt = draft.scheduledAt;
    _textController.text = draft.text ?? '';
    if (draft.cw != null && draft.cw!.isNotEmpty) {
      _cwController.text = draft.cw!;
      _cwEnabled = true;
    }
    _attachedMedia.addAll(draft.files.map(_DriveMedia.new));
    _replyId = draft.replyId;
    _replyToNote = draft.reply;
    _renoteId = draft.renoteId;
    _renoteToNote = draft.renote;
    _inheritedVisibleUserIds = draft.visibleUserIds;
    _localOnly = draft.localOnly;
    _reactionAcceptance = draft.reactionAcceptance;
    // 予約投稿は作成したアカウントに属するため、アカウント別の既定値ではなく
    // 予約時の公開範囲をそのまま使う。
    _visibility = _clampVisibility(draft.visibility);

    final poll = draft.poll;
    if (poll != null) {
      // 投票エディタは「現在から何時間後」で期限を扱うため、その形に揃える。
      // 絶対日時で期限を持つ予約（Misskey Web で作成したもの）は、
      // 予約日時からの時間に換算する。
      final after =
          poll.expiredAfter ??
          (poll.expiresAt != null && draft.scheduledAt != null
              ? poll.expiresAt!.difference(draft.scheduledAt!)
              : null);
      final hours = after == null ? 0 : (after.inMinutes / 60).ceil();
      _poll = {
        'choices': poll.choices,
        'multiple': poll.multiple,
        if (hours > 0) 'expiresHours': hours,
      };
    }

    // 一覧の応答に返信先/引用元の本体が含まれなかった場合だけ取り直す。
    final missingReply = draft.replyId != null && draft.reply == null;
    final missingRenote = draft.renoteId != null && draft.renote == null;
    if (missingReply || missingRenote) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _restoreDraftRefs(
          replyId: missingReply ? draft.replyId : null,
          renoteId: missingRenote ? draft.renoteId : null,
        );
      });
    }
  }

  /// 削除して再編集する元ノートの内容を画面に読み込む。initState から呼ぶ。
  ///
  /// チャンネルは initState で他の初期チャンネルと合わせて設定する。
  void _loadRedraftNote(NoteModel note) {
    _textController.text = note.text ?? '';
    final cw = note.cw;
    if (cw != null && cw.isNotEmpty) {
      _cwController.text = cw;
      _cwEnabled = true;
    }
    _attachedMedia.addAll(note.files.map(_DriveMedia.new));
    _replyId = note.reply?.id;
    _replyToNote = note.reply;
    _renoteId = note.renote?.id;
    _renoteToNote = note.renote;
    // 返信先で絞られる公開範囲の判定に _replyToNote を使うため、その後に設定する。
    _visibility = _clampVisibility(note.visibility);
    _inheritedVisibleUserIds = note.visibleUserIds;
    // チャンネルのノートはサーバーが強制的に連合なしにする。ユーザーの選択では
    // ないため、引き継ぐとチャンネルを外して投稿したときに意図せず連合なしになる。
    _localOnly = note.channel == null && note.localOnly;
    _reactionAcceptance = note.reactionAcceptance;

    final poll = note.poll;
    if (poll != null) {
      // 締切日時ではなく元の投票期間（投稿から締切まで）を引き継ぐ。締切日時を
      // 残すと再投稿までの時間だけ期間が削られ、締切済みの投票は投稿できない。
      final expiresAt = poll.expiresAt;
      final hours = expiresAt == null
          ? 0
          : (expiresAt.difference(note.createdAt).inMinutes / 60).ceil();
      _poll = {
        'choices': poll.choices.map((c) => c.text).toList(),
        'multiple': poll.multiple,
        if (hours > 0) 'expiresHours': hours,
      };
    }
  }

  /// API に送る投票（通常投稿・予約投稿共通）。
  ///
  /// 期限は絶対日時（expiresAt）ではなく「投稿されてから何ms後」
  /// （expiredAfter）で送る。
  /// - 予約投稿: 絶対日時にすると予約日時までの待ち時間だけ投票期間が削られ、
  ///   予約日時より前なら投稿時に締切済みになる。
  /// - 通常投稿: notes/create の expiresAt は UNIX ミリ秒の数値しか受け付けず、
  ///   端末時計がサーバーとずれていると期限もずれる。expiredAfter ならサーバー
  ///   側の作成時刻を基準に計算される。
  Map<String, dynamic>? _pollForRequest() {
    final poll = _poll;
    if (poll == null) return null;
    final hours = poll['expiresHours'] as int? ?? 0;
    return {
      'choices': poll['choices'],
      'multiple': poll['multiple'] as bool? ?? false,
      if (hours > 0) 'expiredAfter': hours * 60 * 60 * 1000,
    };
  }

  /// 公開範囲「指定ユーザー」で送る宛先。
  ///
  /// 予約投稿の編集・削除して再編集では元の宛先を引き継ぎ、返信時は返信相手を
  /// 加える。それ以外は宛先を指定する UI が無いため送らない（自分だけが見られる
  /// ノートになる）。
  List<String>? get _visibleUserIdsForPost {
    if (_visibility != AppConstants.visibilitySpecified) return null;
    final reply = _replyToNote;
    return {
      ..._inheritedVisibleUserIds,
      if (reply != null) reply.user.id,
    }.toList();
  }

  /// ローカル下書きに保存できない設定のうち、現在使われているもの。
  ///
  /// DraftModel を拡張すると既存端末の Hive データとの互換対応が要るため
  /// 見送った。黙って落とさないよう、保存時にこれを伝える。
  List<String> get _unsavableInDraft => [
    if (_scheduledAt != null) '予約日時',
    if (_poll != null) '投票',
    if (_visibility == AppConstants.visibilitySpecified &&
        _inheritedVisibleUserIds.isNotEmpty)
      '宛先',
    if (_localOnly) '連合なし',
    if (_reactionAcceptance != null) 'リアクションの受け入れ設定',
  ];

  /// 下書きに保存されている返信先/引用元のノートと投稿先チャンネルを取得し直す。
  ///
  /// 下書きにはIDしか持たせていない。ノート本体を写しておくと、返信先が
  /// 編集・削除されても古い内容を見せ続けることになるため。
  ///
  /// 取得できない場合（削除済み・権限なし・別インスタンスのアカウントで
  /// 開いた）は、投稿時に弾かれる無効なIDを抱え込まないよう関係を外し、
  /// 通常の投稿として編集を続けられるようにする。
  Future<void> _restoreDraftRefs({
    String? replyId,
    String? renoteId,
    String? channelId,
  }) async {
    if (replyId == null && renoteId == null && channelId == null) return;
    final account = _selectedAccount;
    // アカウントが無ければそもそも投稿できないので、関係は外さず何もしない。
    if (account == null) return;

    final api = MisskeyApi(host: account.host, token: account.token);
    NoteModel? reply;
    NoteModel? renote;
    ChannelModel? channel;
    if (replyId != null) {
      try {
        reply = await api.getNote(replyId);
      } catch (_) {}
    }
    if (renoteId != null) {
      try {
        renote = await api.getNote(renoteId);
      } catch (_) {}
    }
    if (channelId != null) {
      try {
        final ch = await api.getChannel(channelId);
        // notes/create はアーカイブ済みチャンネルへの投稿を noSuchChannel で
        // 弾くため、取得できても投稿先としては使えない。
        if (!ch.isArchived) channel = ch;
      } catch (_) {}
    }
    if (!mounted) return;

    setState(() {
      // 引数に無い側（予約投稿で取得済みのもの）は触らない。
      if (replyId != null) {
        _replyToNote = reply;
        if (reply == null) _replyId = null;
      }
      if (renoteId != null) {
        _renoteToNote = renote;
        if (renote == null) _renoteId = null;
      }
      // 検証中にユーザーが別のチャンネルを選び直していたら上書きしない。
      if (channelId != null && _selectedChannelId == channelId) {
        _selectedChannelId = channel?.id;
        _selectedChannelName = channel?.name;
      }
      _visibility = _clampVisibility(_visibility);
    });

    final lost = [
      if (replyId != null && reply == null) '返信先',
      if (renoteId != null && renote == null) '引用元',
      if (channelId != null && channel == null) 'チャンネル',
    ];
    if (lost.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${lost.join('と')}が見つからないため、通常の投稿として開きました')),
      );
    }
  }

  Future<void> _saveDraft() async {
    if (_textController.text.trim().isEmpty && _attachedMedia.isEmpty) {
      context.pop();
      return;
    }
    // isSensitiveはファイル単位で管理するため、変更された値をDriveFileModelに反映して保存
    final driveFiles = _attachedMedia
        .whereType<_DriveMedia>()
        .map(
          (m) => DriveFileModel(
            id: m.driveFile.id,
            name: m.driveFile.name,
            type: m.driveFile.type,
            url: m.driveFile.url,
            thumbnailUrl: m.driveFile.thumbnailUrl,
            size: m.driveFile.size,
            isSensitive: m.isSensitive,
          ),
        )
        .toList();
    _currentDraftId = await ref
        .read(draftProvider.notifier)
        .saveDraft(
          text: _textController.text,
          visibility: _visibility,
          existingId: _currentDraftId,
          files: driveFiles,
          localFiles: _collectLocalFiles(),
          cw: _cwEnabled && _cwController.text.isNotEmpty
              ? _cwController.text
              : null,
          isSensitive: false,
          replyId: _replyId,
          replyAcct: _replyToNote?.user.acct,
          renoteId: _renoteId,
          renoteAcct: _renoteToNote?.user.acct,
          channelId: _selectedChannelId,
          channelName: _selectedChannelName,
        );
    if (!mounted) return;

    final unsavable = _unsavableInDraft;
    if (unsavable.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${unsavable.join('・')}は下書きに保存されません')),
      );
    }

    // 保存先がメモリ上のみに落ちている場合、box.put() は成功し一覧にも出るが
    // 再起動で全部消える。保存できたと誤解させないよう明示する。
    if (HiveService.isVolatile(AppConstants.draftsBox)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('保存領域を利用できないため、この下書きはアプリを終了すると失われます。'),
          duration: Duration(seconds: 5),
        ),
      );
    }
    context.pop();
  }

  Future<void> _pickMedia() async {
    if (_attachedMedia.length >= 16) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('添付できるファイルは最大16件です')));
      return;
    }
    final source = await showModalBottomSheet<_MediaSource>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('ギャラリーから画像/動画を選択'),
              onTap: () => Navigator.pop(context, _MediaSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.audio_file_outlined),
              title: const Text('音声ファイルを選択'),
              onTap: () => Navigator.pop(context, _MediaSource.audio),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('カメラで写真を撮影'),
              onTap: () => Navigator.pop(context, _MediaSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('カメラで動画を撮影'),
              onTap: () => Navigator.pop(context, _MediaSource.videoCamera),
            ),
            ListTile(
              leading: const Icon(Icons.cloud_outlined),
              title: const Text('Misskeyドライブから選択'),
              onTap: () => Navigator.pop(context, _MediaSource.drive),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final remaining = 16 - _attachedMedia.length;

    if (source == _MediaSource.drive) {
      if (!mounted) return;
      final selected = await context.push<List<DriveFileModel>>(
        '/drive',
        extra: {'selectionMode': true, 'maxSelection': remaining},
      );
      if (selected != null && selected.isNotEmpty && mounted) {
        setState(() {
          for (final f in selected) {
            _attachedMedia.add(_DriveMedia(f));
          }
        });
      }
      return;
    }

    final picker = ImagePicker();

    if (source == _MediaSource.gallery) {
      if (!mounted) return;
      final permOpt = PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.common,
          mediaLocation: false,
        ),
      );
      final pickerAccentColor = Theme.of(context).colorScheme.primary;
      final ps = await AssetPicker.permissionCheck(requestOption: permOpt);
      if (!mounted) return;
      final pickerProvider = DefaultAssetPickerProvider(
        maxAssets: remaining,
        requestType: RequestType.common,
        // 1ページあたりの取得件数を増やし、無限スクロール時の
        // 逐次ロード回数を減らしてもたつきを軽減する（既定80）。
        pageSize: 240,
      );
      // OS標準ピッカーボタン経由の結果をここでキャプチャする。
      // AssetPicker は List<AssetEntity>? を返すため XFile を直接 pop できず、
      // デリゲートから onOsPickerSelected で受け取って null pop する方式を取る。
      List<XFile>? osPickerResult;
      final assets =
          await AssetPicker.pickAssetsWithDelegate<
            AssetEntity,
            AssetPathEntity,
            DefaultAssetPickerProvider
          >(
            context,
            delegate: _WideSelectPickerDelegate(
              provider: pickerProvider,
              initialPermission: ps,
              textDelegate: const _JaConfirmAssetPickerTextDelegate(),
              confirmDestructive: ref.read(settingsProvider).confirmDestructive,
              themeColor: pickerAccentColor,
              onOpenOsPicker: () async {
                final files = await picker.pickMultipleMedia(
                  limit: remaining >= 2 ? remaining : null,
                );
                return files.isEmpty ? null : files.take(remaining).toList();
              },
              onOsPickerSelected: (files) => osPickerResult = files,
            ),
            permissionRequestOption: permOpt,
          );
      // OS標準ピッカー経由の選択を優先処理する。
      if (osPickerResult != null && osPickerResult!.isNotEmpty) {
        final selected = osPickerResult!
            .map((xfile) => _LocalMedia(xfile))
            .toList();
        setState(() {
          for (final m in selected) {
            _applyDefaultCompression(m);
          }
          _attachedMedia.addAll(selected);
        });
        return;
      }
      if (assets != null && assets.isNotEmpty) {
        final files = await Future.wait(
          assets.map((a) async {
            final file = await a.originFile;
            if (file == null) return null;
            final xfile = XFile(file.path);
            return _LocalMedia(xfile);
          }),
        );
        final validFiles = files.whereType<_LocalMedia>().toList();
        if (validFiles.isNotEmpty) {
          setState(() {
            for (final m in validFiles) {
              _applyDefaultCompression(m);
            }
            _attachedMedia.addAll(validFiles);
          });
        }
      }
      return;
    }

    if (source == _MediaSource.osPicker) {
      // OS標準（Android Photo Picker等）で画像/動画を複数選択する。
      // limit は 2 未満だと例外になるため、残り枠が1のときは指定しない。
      final pickedFiles = await picker.pickMultipleMedia(
        limit: remaining >= 2 ? remaining : null,
      );
      if (pickedFiles.isNotEmpty) {
        // limit が無視されるプラットフォームに備えて残り枠でクランプする。
        final selected = pickedFiles
            .take(remaining)
            .map((xfile) => _LocalMedia(xfile))
            .toList();
        if (selected.isNotEmpty) {
          setState(() {
            for (final m in selected) {
              _applyDefaultCompression(m);
            }
            _attachedMedia.addAll(selected);
          });
        }
      }
      return;
    }

    if (source == _MediaSource.audio) {
      final result = await FilePicker.pickFiles(type: FileType.audio);
      final selected = result
          .where((pf) => pf.path != null)
          .take(remaining)
          .map((pf) => _LocalMedia(XFile(pf.path!)))
          .toList();
      if (selected.isNotEmpty) {
        setState(() {
          for (final m in selected) {
            _applyDefaultCompression(m);
          }
          _attachedMedia.addAll(selected);
        });
      }
      return;
    }

    if (source == _MediaSource.videoCamera) {
      final file = await picker.pickVideo(source: ImageSource.camera);
      if (file != null) {
        final media = _LocalMedia(file);
        _applyDefaultCompression(media);
        setState(() => _attachedMedia.add(media));
      }
      return;
    }

    if (source == _MediaSource.camera) {
      final file = await picker.pickImage(source: ImageSource.camera);
      if (file != null) {
        final media = _LocalMedia(file);
        _applyDefaultCompression(media);
        setState(() => _attachedMedia.add(media));
      }
    }
  }

  void _removeMedia(int index) {
    setState(() => _attachedMedia.removeAt(index));
  }

  /// ローカル画像メディアにデフォルト圧縮レベルを適用して圧縮を開始する
  void _applyDefaultCompression(_LocalMedia media) {
    final defaultLevel = ref
        .read(settingsProvider)
        .defaultImageCompressionLevel;
    if (!ImageCompressionService.isCompressible(media.file.path)) {
      media.compressionLevel = ImageCompressionLevel.none;
      media.compressFuture = null;
      return;
    }
    media.compressionLevel = defaultLevel;
    if (defaultLevel == ImageCompressionLevel.none) {
      media.compressFuture = null;
    } else {
      media.compressFuture = ImageCompressionService.compress(
        file: File(media.file.path),
        level: defaultLevel,
      );
    }
  }

  /// 圧縮レベルを変更して圧縮を再開する
  void _changeCompression(_LocalMedia media, ImageCompressionLevel level) {
    setState(() {
      media.compressionLevel = level;
      if (level == ImageCompressionLevel.none ||
          !ImageCompressionService.isCompressible(media.file.path)) {
        media.compressFuture = null;
      } else {
        media.compressFuture = ImageCompressionService.compress(
          file: File(media.file.path),
          level: level,
        );
      }
    });
  }

  /// メディア設定シートを表示する（圧縮率 + センシティブ設定）
  Future<void> _showMediaSettings(_AttachedMedia media) async {
    final _LocalMedia? localMedia = media is _LocalMedia ? media : null;
    final isCompressible =
        localMedia != null &&
        ImageCompressionService.isCompressible(localMedia.file.path);

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheetState) {
          final currentSensitive = switch (media) {
            _LocalMedia m => m.isSensitive,
            _DriveMedia m => m.isSensitive,
          };
          final currentLevel = localMedia?.compressionLevel;

          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'メディアの設定',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                if (isCompressible) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '画像の圧縮',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  ...ImageCompressionLevel.values.map(
                    (level) => ListTile(
                      leading: Icon(_compressionIcon(level)),
                      title: Text(level.label),
                      subtitle: level == ImageCompressionLevel.none
                          ? const Text('そのままアップロード')
                          : Text(
                              '最大 ${level.maxDimension}px / JPEG品質 ${level.quality}%',
                            ),
                      trailing: currentLevel == level
                          ? const Icon(Icons.check, color: Colors.green)
                          : null,
                      onTap: () {
                        _changeCompression(localMedia, level);
                        setSheetState(() {});
                      },
                    ),
                  ),
                  const Divider(height: 1),
                ],
                SwitchListTile(
                  secondary: Icon(
                    currentSensitive
                        ? Icons.disabled_visible
                        : Icons.disabled_visible_outlined,
                  ),
                  title: const Text('センシティブ設定'),
                  subtitle: const Text('このメディアをセンシティブとしてマーク'),
                  value: currentSensitive,
                  onChanged: (v) {
                    if (media is _LocalMedia) media.isSensitive = v;
                    if (media is _DriveMedia) media.isSensitive = v;
                    setState(() {});
                    setSheetState(() {});
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  IconData _compressionIcon(ImageCompressionLevel level) {
    return switch (level) {
      ImageCompressionLevel.none => Icons.image_outlined,
      ImageCompressionLevel.low => Icons.compress,
      ImageCompressionLevel.medium => Icons.compress,
      ImageCompressionLevel.high => Icons.compress,
    };
  }

  /// テキスト変更時に絵文字／メンションのサジェストを更新する。
  ///
  /// `:` と `@` の両方が入力済みのこともあるため、カーソルに近い方だけを
  /// 有効なトリガーとして扱い、もう一方の候補は消す。
  void _updateSuggestions(String text) {
    final selection = _textController.selection;
    if (!selection.isValid || selection.baseOffset < 0) {
      _clearSuggestions();
      return;
    }
    final cursorPos = selection.baseOffset.clamp(0, text.length);
    final textBeforeCursor = text.substring(0, cursorPos);
    if (textBeforeCursor.lastIndexOf('@') > textBeforeCursor.lastIndexOf(':')) {
      _updateMentionSuggestions(textBeforeCursor);
    } else {
      _updateEmojiSuggestions(textBeforeCursor);
    }
  }

  void _clearSuggestions() {
    _userSuggestDebounce?.cancel();
    // 発行済みのリクエストが後から候補を復活させないよう、世代を進めて無効化する
    _userSuggestSeq++;
    if (_emojiSuggestions.isEmpty && _userSuggestions.isEmpty) return;
    setState(() {
      _emojiSuggestions = [];
      _userSuggestions = [];
    });
  }

  void _updateEmojiSuggestions(String textBeforeCursor) {
    final lastColon = textBeforeCursor.lastIndexOf(':');
    if (lastColon < 0) {
      _clearSuggestions();
      return;
    }
    final partial = textBeforeCursor.substring(lastColon + 1);
    // スペース・改行・コロンが含まれる場合はサジェスト非表示
    if (partial.isEmpty ||
        partial.contains(' ') ||
        partial.contains('\n') ||
        partial.contains(':')) {
      _clearSuggestions();
      return;
    }
    final emojis = ref.read(customEmojisProvider).value ?? [];
    // 件数を絞る前に並べ替える。先に絞ると、一覧の後ろにある前方一致の絵文字が
    // 部分一致の絵文字に押し出されて候補から漏れる。
    // 別名を対象にしないのは、`:` に続けて打つのは挿入される名前そのものであるため。
    final suggestions = searchCustomEmojis(
      emojis,
      partial,
      matchAliases: false,
    ).take(20).toList();
    _userSuggestDebounce?.cancel();
    _userSuggestSeq++;
    setState(() {
      _emojiSuggestions = suggestions;
      _userSuggestions = [];
    });
  }

  /// メンション補完のトリガー。行頭または空白の直後の `@` だけを拾い、
  /// メールアドレスや `@user@host` の2つ目の `@` を誤検出しないようにする。
  /// group(1)=ユーザー名部分, group(2)=ホスト部分（`@` が1つなら null）。
  static final RegExp _mentionTriggerRegExp = RegExp(
    r'(?:^|\s)@([a-zA-Z0-9_]*)(?:@([a-zA-Z0-9._-]*))?$',
  );

  /// 本文から送信済みメンションを拾うための正規表現（投稿後の履歴記録用）
  static final RegExp _mentionRegExp = RegExp(
    r'(?:^|\s)@([a-zA-Z0-9_]+)(?:@([a-zA-Z0-9._-]+))?',
  );

  void _updateMentionSuggestions(String textBeforeCursor) {
    final match = _mentionTriggerRegExp.firstMatch(textBeforeCursor);
    if (match == null) {
      _clearSuggestions();
      return;
    }
    final username = match.group(1) ?? '';
    final userHost = match.group(2);

    // 履歴は手元にあるので、API 応答を待たずに先に出す
    final history = _matchedHistory(username, userHost);
    setState(() {
      _emojiSuggestions = [];
      _userSuggestions = history;
    });

    final seq = ++_userSuggestSeq;
    _userSuggestDebounce?.cancel();
    // `@` だけの時点で全ユーザーを引くと候補が無意味に広がるため、履歴だけを見せる
    if (username.isEmpty && userHost == null) return;
    _userSuggestDebounce = Timer(
      const Duration(milliseconds: 250),
      () => _fetchUserSuggestions(username, userHost, seq),
    );
  }

  /// 入力中の文字列に前方一致する履歴を新しい順で返す
  List<UserModel> _matchedHistory(String username, String? userHost) {
    final account = _selectedAccount;
    if (account == null) return const [];
    final q = username.toLowerCase();
    final hostQ = userHost?.toLowerCase();
    return ref
        .read(mentionHistoryProvider(account.id))
        .where((e) {
          if (!e.username.toLowerCase().startsWith(q)) return false;
          if (hostQ == null) return true;
          return e.host.toLowerCase().startsWith(hostQ);
        })
        .map((e) => e.toUserModel())
        .toList();
  }

  Future<void> _fetchUserSuggestions(
    String username,
    String? userHost,
    int seq,
  ) async {
    final account = _selectedAccount;
    if (account == null) return;
    final api = MisskeyApi(host: account.host, token: account.token);
    try {
      final users = await api.searchUsersByUsernameAndHost(
        username: username,
        userHost: userHost,
      );
      if (!mounted || seq != _userSuggestSeq) return;
      // 履歴由来の候補を上位に残したまま、重複しないものだけを後ろに足す
      final shownIds = _userSuggestions.map((u) => u.id).toSet();
      setState(() {
        _userSuggestions = [
          ..._userSuggestions,
          ...users.where((u) => !shownIds.contains(u.id)),
        ];
      });
    } catch (_) {
      // 補完は付加機能なので、失敗時は履歴だけ出したままにする
    }
  }

  /// サジェストから絵文字を選択して挿入する
  void _insertEmojiSuggestion(String name) {
    final selection = _textController.selection;
    final text = _textController.text;
    final cursorPos = (selection.isValid && selection.baseOffset >= 0)
        ? selection.baseOffset.clamp(0, text.length)
        : text.length;
    final textBeforeCursor = text.substring(0, cursorPos);
    final lastColon = textBeforeCursor.lastIndexOf(':');
    if (lastColon < 0) return;
    final insert = ':$name:';
    final newText =
        text.substring(0, lastColon) + insert + text.substring(cursorPos);
    _textController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: lastColon + insert.length),
    );
    setState(() => _emojiSuggestions = []);
  }

  /// 絵文字ピッカーで選んだ絵文字をカーソル位置に挿入する
  void _insertPickedEmoji(String emoji) {
    final text = _textController.text;
    final pos = _textController.selection.baseOffset;
    final cursorPos = pos < 0 ? text.length : pos.clamp(0, text.length);
    _textController.value = TextEditingValue(
      text: text.substring(0, cursorPos) + emoji + text.substring(cursorPos),
      selection: TextSelection.collapsed(offset: cursorPos + emoji.length),
    );
    setState(() {});
  }

  /// 連続入力の取り消し。ピッカー表示中は本文を操作できず、カーソルは直前に
  /// 挿入した絵文字の直後にあるはずだが、念のため一致するときだけ消す。
  void _removePickedEmoji(String emoji) {
    final text = _textController.text;
    final pos = _textController.selection.baseOffset;
    final cursorPos = pos < 0 ? text.length : pos.clamp(0, text.length);
    final before = text.substring(0, cursorPos);
    if (!before.endsWith(emoji)) return;
    final start = cursorPos - emoji.length;
    _textController.value = TextEditingValue(
      text: text.substring(0, start) + text.substring(cursorPos),
      selection: TextSelection.collapsed(offset: start),
    );
    setState(() {});
  }

  /// サジェストからユーザーを選択してメンションを挿入する
  void _insertMentionSuggestion(UserModel user) {
    final selection = _textController.selection;
    final text = _textController.text;
    final cursorPos = (selection.isValid && selection.baseOffset >= 0)
        ? selection.baseOffset.clamp(0, text.length)
        : text.length;
    final textBeforeCursor = text.substring(0, cursorPos);
    final match = _mentionTriggerRegExp.firstMatch(textBeforeCursor);
    if (match == null) return;
    final atIndex = textBeforeCursor.indexOf('@', match.start);

    final insert = '${_acctFor(user)} ';
    final newText =
        text.substring(0, atIndex) + insert + text.substring(cursorPos);
    _textController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: atIndex + insert.length),
    );
    _pickedMentionUsers[_mentionKey(user.username, user.host)] = user;
    _userSuggestDebounce?.cancel();
    setState(() => _userSuggestions = []);
  }

  /// 本文に書き込むメンション表記。自ホストのユーザーはホスト部を省く。
  String _acctFor(UserModel user) {
    final account = _selectedAccount;
    if (user.host.isEmpty || user.host == account?.host) {
      return '@${user.username}';
    }
    return '@${user.username}@${user.host}';
  }

  /// メンションの同一性を判定するキー。ホスト省略表記と完全表記を同じものとして扱う。
  String _mentionKey(String username, String? userHost) {
    final host = (userHost == null || userHost.isEmpty)
        ? (_selectedAccount?.host ?? '')
        : userHost;
    return '${username.toLowerCase()}@${host.toLowerCase()}';
  }

  /// 投稿した相手をメンション履歴に積む。
  ///
  /// 画面を閉じた後に走るため [ref]・[setState] には触れず、必要なものは引数で受け取る。
  /// 手入力されたメンションは補完キャッシュに無いので `users/show` で解決するが、
  /// 打ち間違いなどで解決できないものは黙って捨てる。
  Future<void> _recordMentionHistory(
    MentionHistoryNotifier notifier,
    MisskeyApi api,
    AccountModel account,
    String text,
  ) async {
    final resolved = <String, UserModel>{};
    final unresolved = <String, ({String username, String? host})>{};

    void addUser(UserModel user) {
      if (user.id == account.userId) return;
      resolved[_mentionKey(user.username, user.host)] = user;
    }

    // 返信相手を先に積み、履歴の最上位に来るようにする
    if (_replyId != null && _replyToNote != null) {
      addUser(_replyToNote!.user);
    }

    for (final match in _mentionRegExp.allMatches(text)) {
      final username = match.group(1)!;
      final userHost = match.group(2);
      final key = _mentionKey(username, userHost);
      if (resolved.containsKey(key) || unresolved.containsKey(key)) continue;
      final picked = _pickedMentionUsers[key];
      if (picked != null) {
        addUser(picked);
        continue;
      }
      if (username.toLowerCase() == account.username.toLowerCase() &&
          (userHost == null ||
              userHost.toLowerCase() == account.host.toLowerCase())) {
        continue;
      }
      unresolved[key] = (username: username, host: userHost);
    }

    for (final target in unresolved.values) {
      try {
        addUser(
          await api.getUserByUsername(
            target.username,
            userHost: target.host == account.host ? null : target.host,
          ),
        );
      } catch (_) {}
    }

    await notifier.record(resolved.values);
  }

  /// 通信量節約モードで、アップロードする容量を示して投稿してよいか確かめる。
  ///
  /// ドライブから選んだファイルは既にサーバーにありアップロードが発生しないため数えない。
  /// 容量は圧縮後の実際に送るファイルで測る。添付後に圧縮率を変えられるので、
  /// 添付した時点ではなく投稿直前に確かめている。
  Future<bool> _confirmDataSaverUpload() async {
    final localMedia = _attachedMedia.whereType<_LocalMedia>().toList();
    if (localMedia.isEmpty) return true;

    var totalBytes = 0;
    for (final media in localMedia) {
      File file;
      try {
        file = media.compressFuture != null
            ? await media.compressFuture!
            : File(media.file.path);
      } catch (_) {
        // 圧縮の失敗はこの後のアップロード処理で改めて扱われるので、ここでは元の容量で見積もる
        file = File(media.file.path);
      }
      totalBytes += await file.length();
    }
    if (!mounted) return false;

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.data_saver_on_outlined),
        title: const Text('通信量節約モード'),
        content: Text(
          '通信量節約モードが有効です。このメディア（${formatBytes(totalBytes)}）を投稿しますか？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.upload_outlined, size: 18),
            label: const Text('投稿する'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _post() async {
    if (_textController.text.trim().isEmpty && _attachedMedia.isEmpty) return;
    if (_isOverLimit || _isPosting) return;

    // 投稿に使用するAPIは _selectedAccount から生成（グローバル切り替えなし）
    final account = _selectedAccount;
    if (account == null) return;
    final api = MisskeyApi(host: account.host, token: account.token);

    final scheduledAt = _scheduledAt;
    // アップロードしてから弾かれると無駄になるため、送信前に確かめる。
    // 投稿に失敗した予約を開き直した場合もここで日時の指定し直しを促す。
    if (scheduledAt != null && !scheduledAt.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('予約日時が過ぎています。日時を指定し直してください')),
      );
      return;
    }

    // 予約完了の案内は pop 後の画面に出すため、先に取り出しておく。
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _isPosting = true);

    // 「破壊的操作の前に確認する」がオフでも出す。誤操作の防止ではなく、
    // 通信量を抑えたいユーザーに送信量を把握してもらうための確認なので。
    if (ref.read(dataSaverModeProvider).blocksMedia) {
      final proceed = await _confirmDataSaverUpload();
      if (!mounted) return;
      if (!proceed) {
        setState(() => _isPosting = false);
        return;
      }
    }

    // 予約日時を決めた後に、予約投稿を使えないサーバーのアカウントへ
    // 切り替えられることがある。
    if (scheduledAt != null && !_isEditingScheduled) {
      final limit = await ref.read(
        scheduledNoteLimitProvider(account.id).future,
      );
      if (!mounted) return;
      if (limit <= 0) {
        setState(() => _isPosting = false);
        messenger.showSnackBar(
          const SnackBar(content: Text('このアカウントでは予約投稿を利用できません')),
        );
        return;
      }
    }

    try {
      // メディアを先にアップロード（端末のファイルのみアップロード、ドライブはIDをそのまま使用）
      final fileIds = <String>[];
      if (_attachedMedia.isNotEmpty) {
        setState(() => _isUploadingMedia = true);
        try {
          for (final media in _attachedMedia) {
            if (media is _LocalMedia) {
              // 圧縮が進行中の場合は完了を待つ
              File uploadFile;
              if (media.compressFuture != null) {
                uploadFile = await media.compressFuture!;
              } else {
                uploadFile = File(media.file.path);
              }
              final id = await api.uploadFile(
                uploadFile,
                isSensitive: media.isSensitive,
              );
              fileIds.add(id);
            } else if (media is _DriveMedia) {
              // センシティブ設定が変更された場合はドライブファイルを更新
              if (media.isSensitive != media.driveFile.isSensitive) {
                await api.updateFileSensitive(
                  media.driveFile.id,
                  isSensitive: media.isSensitive,
                );
              }
              fileIds.add(media.driveFile.id);
            }
          }
        } catch (e) {
          if (mounted) {
            setState(() {
              _isPosting = false;
              _isUploadingMedia = false;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(apiErrorMessage(e, fallback: 'アップロードに失敗しました')),
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
            );
          }
          return;
        }
        setState(() => _isUploadingMedia = false);
      }

      final text = _textController.text.trim().isEmpty
          ? null
          : _textController.text;
      final cw = _cwEnabled && _cwController.text.isNotEmpty
          ? _cwController.text
          : null;
      final visibleUserIds = _visibleUserIdsForPost;
      String? doneMessage;

      if (scheduledAt != null) {
        final draftId = _scheduledDraftId;
        final original = widget.scheduledDraft;
        if (draftId != null && original != null) {
          await api.updateScheduledNote(
            draftId: draftId,
            scheduledAt: scheduledAt,
            text: text,
            cw: cw,
            visibility: _visibility,
            visibleUserIds: visibleUserIds ?? const [],
            fileIds: fileIds,
            replyId: _replyId,
            renoteId: _renoteId,
            poll: _pollForRequest(),
            channelId: _selectedChannelId,
            localOnly: _localOnly,
            reactionAcceptance: _reactionAcceptance,
            hashtag: original.hashtag,
          );
          doneMessage = '予約投稿を更新しました（${formatYmdWeekdayHm(scheduledAt)}）';
        } else {
          await api.createScheduledNote(
            scheduledAt: scheduledAt,
            text: text,
            cw: cw,
            visibility: _visibility,
            visibleUserIds: visibleUserIds ?? const [],
            fileIds: fileIds,
            replyId: _replyId,
            renoteId: _renoteId,
            poll: _pollForRequest(),
            channelId: _selectedChannelId,
            localOnly: _localOnly,
            reactionAcceptance: _reactionAcceptance,
          );
          doneMessage = '${formatYmdWeekdayHm(scheduledAt)} に予約しました';
        }
      } else {
        // 予約を「今すぐ投稿」に切り替えた場合。予約を残したまま投稿すると
        // 予約日時にもう一度投稿されてしまうため、先に予約を消す。消せなければ
        // （サーバーが既に投稿した等）二重投稿を避けるため投稿もしない。
        final draftId = _scheduledDraftId;
        if (draftId != null) {
          await api.deleteNoteDraft(draftId);
          _scheduledDraftId = null;
        }
        await api.createNote(
          text: text,
          cw: cw,
          visibility: _visibility,
          fileIds: fileIds,
          replyId: _replyId,
          renoteId: _renoteId,
          visibleUserIds: visibleUserIds,
          poll: _pollForRequest(),
          channelId: _selectedChannelId,
          localOnly: _localOnly,
          reactionAcceptance: _reactionAcceptance,
        );
      }

      // 画面を閉じた後も走らせたいので、ref に触るのは pop の前に済ませる。
      // 履歴記録の失敗や遅延で投稿完了を待たせないため、あえて await しない。
      unawaited(
        _recordMentionHistory(
          ref.read(mentionHistoryProvider(account.id).notifier),
          api,
          account,
          _textController.text,
        ),
      );

      if (_currentDraftId != null) {
        await ref.read(draftProvider.notifier).deleteDraft(_currentDraftId!);
      }

      // 予約投稿の管理画面から開いた場合に一覧を更新させるため、結果を返す。
      if (mounted) context.pop(true);
      if (doneMessage != null) {
        messenger.showSnackBar(SnackBar(content: Text(doneMessage)));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPosting = false;
          _isUploadingMedia = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _postErrorMessage(e, account.id, scheduled: scheduledAt != null),
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPosting = false);
    }
  }

  String _postErrorMessage(
    Object error,
    String accountId, {
    required bool scheduled,
  }) {
    if (apiErrorCode(error) == 'TOO_MANY_SCHEDULED_NOTES') {
      final limit = ref.read(scheduledNoteLimitProvider(accountId)).valueOrNull;
      if (limit != null && limit > 0) {
        return '予約投稿は最大$limit件までです。予約投稿の一覧から不要な予約を削除してください';
      }
    }
    return apiErrorMessage(
      error,
      fallback: scheduled ? '予約に失敗しました' : '投稿に失敗しました',
    );
  }

  /// 予約日時を日付→時刻の順に選ばせる。過去の日時は受け付けない。
  Future<void> _pickScheduledAt() async {
    final now = DateTime.now();
    // 初回は「次の正時の1時間後」（10:20 なら 12:00）を出す。現在時刻から
    // 始めると分の端数を毎回直すことになり、次の正時だと近すぎて使いにくい。
    final initial =
        _scheduledAt ??
        DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
        ).add(const Duration(hours: 2));
    final initialDate = initial.isBefore(now) ? now : initial;

    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(now.year, now.month, now.day),
      // サーバー側に上限は無いが、入力ミスで遠い未来に飛ばさないよう1年に絞る。
      lastDate: now.add(const Duration(days: 365)),
      helpText: '予約日を選択',
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initialDate),
      helpText: '予約時刻を選択',
    );
    if (time == null || !mounted) return;

    final picked = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!picked.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('過去の日時は指定できません')));
      return;
    }
    setState(() => _scheduledAt = picked);
  }

  Future<void> _showPollEditor() async {
    // Prepare controllers and state outside the modal builder so they persist across rebuilds
    final existing = _poll;
    final initChoices = (existing != null && existing['choices'] is List)
        ? List<String>.from(existing['choices'] as List)
        : <String>['', ''];
    final controllers = initChoices
        .map((s) => TextEditingController(text: s))
        .toList();
    bool multiple = existing != null
        ? (existing['multiple'] as bool? ?? false)
        : false;
    int expiresHours = existing?['expiresHours'] as int? ?? 0;

    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              // keyboard inset + system nav bar safe area will be respected by SafeArea
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              left: 16,
              right: 16,
              top: 12,
            ),
            child: StatefulBuilder(
              builder: (c, setModalState) {
                void addChoice() {
                  if (controllers.length >= 6) return;
                  controllers.add(TextEditingController());
                  setModalState(() {});
                }

                void removeChoice(int idx) {
                  if (controllers.length <= 2) return;
                  controllers.removeAt(idx);
                  setModalState(() {});
                }

                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            const Text(
                              '投票を作成',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('キャンセル'),
                            ),
                          ],
                        ),
                      ),
                      ...List.generate(controllers.length, (i) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: controllers[i],
                                  decoration: InputDecoration(
                                    hintText: '選択肢 ${i + 1}',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (controllers.length > 2)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => removeChoice(i),
                                ),
                            ],
                          ),
                        );
                      }),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: addChoice,
                            icon: const Icon(Icons.add),
                            label: const Text('選択肢を追加'),
                          ),
                          const Spacer(),
                        ],
                      ),
                      SwitchListTile(
                        value: multiple,
                        onChanged: (v) => setModalState(() => multiple = v),
                        title: const Text('複数選択を許可'),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            const Text('有効期限（時間）:'),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 90,
                              child: TextField(
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: '0 (無期限)',
                                ),
                                onChanged: (v) => setModalState(
                                  () => expiresHours = int.tryParse(v) ?? 0,
                                ),
                                controller: TextEditingController(
                                  text: expiresHours > 0 ? '$expiresHours' : '',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () {
                                final choices = controllers
                                    .map((c) => c.text.trim())
                                    .where((s) => s.isNotEmpty)
                                    .toList();
                                if (choices.length < 2) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('選択肢は2つ以上必要です'),
                                    ),
                                  );
                                  return;
                                }
                                final Map<String, dynamic> out = {
                                  'choices': choices,
                                  'multiple': multiple,
                                };
                                if (expiresHours > 0) {
                                  out['expiresHours'] = expiresHours;
                                }
                                Navigator.pop(ctx, out);
                              },
                              child: const Text('保存'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );

    if (result != null) {
      setState(() => _poll = result);
    }
  }

  /// 公開範囲を広い順に並べたもの。返信時の制限判定で順序を使う。
  static const _visibilitiesWideToNarrow = [
    AppConstants.visibilityPublic,
    AppConstants.visibilityHome,
    AppConstants.visibilityFollowers,
    AppConstants.visibilitySpecified,
  ];

  /// 返信先より広い公開範囲は選択肢から外す。
  /// サーバー（2026.7.0以降）は返信先より広い範囲を指定されるとエラーにせず
  /// 黙って返信先の範囲まで狭めるため、選択肢に残すと画面で選んだ範囲と
  /// 実際に投稿された範囲が食い違う。2026.6.0以前のサーバーでは
  /// フォロワー限定への返信をホームで出せたが、意図と異なる範囲で出るより
  /// 安全側に倒している。
  List<String> get _allowedVisibilities {
    final reply = _replyToNote;
    if (reply == null) return _visibilitiesWideToNarrow;
    final index = _visibilitiesWideToNarrow.indexOf(reply.visibility);
    // 未知の公開範囲はサーバー側の挙動が読めないため制限しない
    if (index <= 0) return _visibilitiesWideToNarrow;
    return _visibilitiesWideToNarrow.sublist(index);
  }

  bool get _isVisibilityRestrictedByReply =>
      _allowedVisibilities.length < _visibilitiesWideToNarrow.length;

  String _clampVisibility(String visibility) {
    if (!_isVisibilityRestrictedByReply) return visibility;
    final allowed = _allowedVisibilities;
    return allowed.contains(visibility) ? visibility : allowed.first;
  }

  void _showVisibilityPicker() {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '公開範囲',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            ..._allowedVisibilities.map(
              (v) => ListTile(
                leading: Icon(visibilityIcon(v)),
                title: Text(AppConstants.visibilityLabels[v]!),
                trailing: _visibility == v
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () {
                  setState(() => _visibility = v);
                  // 返信先に縛られた選択をデフォルトとして保存すると、
                  // 以降の通常投稿まで狭い範囲になってしまうため永続化しない
                  if (!_isVisibilityRestrictedByReply) {
                    final accountId = ref.read(activeAccountProvider)?.id ?? '';
                    ref
                        .read(accountVisibilityProvider(accountId).notifier)
                        .setVisibility(v);
                  }
                  Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAccountSwitcher(BuildContext context, WidgetRef ref) {
    final accounts = ref.read(accountProvider);
    if (accounts.length <= 1) return; // 1アカウントのみなら何もしない
    // 予約投稿は作成したアカウントのサーバーに保存されており、別アカウントへ
    // 付け替える API は無い。
    if (_isEditingScheduled) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('予約投稿の編集中はアカウントを切り替えられません')));
      return;
    }
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '投稿アカウントを切り替え',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            ...accounts.map(
              (a) => ListTile(
                leading: UserAvatar(avatarUrl: a.avatarUrl),
                title: Text(a.name),
                subtitle: Text(a.acct),
                trailing: a.id == (_selectedAccount?.id)
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () {
                  // グローバルアカウントは切り替えず、この投稿のみに適用
                  final newVisibility = ref.read(
                    accountVisibilityProvider(a.id),
                  );
                  setState(() {
                    _selectedAccount = a;
                    _visibility = _clampVisibility(newVisibility);
                  });
                  Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<List<ChannelModel>> _fetchChannels(MisskeyApi api) async {
    final followed = await api.getChannelsFollowed(limit: 100);
    final owned = await api.getChannelsOwned(limit: 100);
    final map = <String, ChannelModel>{};
    for (final c in [...followed, ...owned]) {
      if (c.id.isNotEmpty) map[c.id] = c;
    }
    final list = map.values.toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  /// チャンネル選択シートで「なし」を選んだことを表す番兵。
  static final _noChannel = ChannelModel(id: '', name: '');

  Future<void> _showChannelPicker() async {
    final account = _selectedAccount ?? ref.read(activeAccountProvider);
    if (account == null) return;
    final api = MisskeyApi(host: account.host, token: account.token);
    final selected = await showModalBottomSheet<ChannelModel>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.6,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'チャンネルを選択',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Expanded(
                    child: FutureBuilder<List<ChannelModel>>(
                      future: _fetchChannels(api),
                      builder: (c, snap) {
                        if (snap.connectionState == ConnectionState.waiting) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (snap.hasError) {
                          return Padding(
                            padding: const EdgeInsets.all(16),
                            child: Center(
                              child: Text('チャンネルの読み込みに失敗しました: ${snap.error}'),
                            ),
                          );
                        }
                        final list = snap.data ?? [];
                        return ListView.separated(
                          itemCount: list.length + 1,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (ctx2, i) {
                            if (i == 0) {
                              return ListTile(
                                title: const Text('なし（チャンネル選択を解除）'),
                                onTap: () => Navigator.pop(ctx, _noChannel),
                              );
                            }
                            final ch = list[i - 1];
                            final name = ch.name;
                            final desc = ch.description;
                            return ListTile(
                              title: Text(name),
                              subtitle: desc != null && desc.isNotEmpty
                                  ? Text(
                                      desc,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(ctx, ch),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (selected == null) return;
    if (selected.id.isEmpty) {
      setState(() {
        _selectedChannelId = null;
        _selectedChannelName = null;
      });
    } else {
      setState(() {
        _selectedChannelId = selected.id;
        _selectedChannelName = selected.name;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = _selectedAccount ?? ref.read(activeAccountProvider);
    final theme = Theme.of(context);
    final scheduleLimit = account == null
        ? 0
        : ref.watch(scheduledNoteLimitProvider(account.id)).valueOrNull ?? 0;
    // 予約済みのものを編集している・日時を決めた後にアカウントを切り替えた
    // 場合は、取り消せるようボタンを残す。
    final showScheduleButton =
        scheduleLimit > 0 || _isEditingScheduled || _scheduledAt != null;
    final renoteNoteId = _renoteToNote?.id;
    final deferRenoteMedia =
        ref.watch(dataSaverModeProvider).blocksMedia &&
        !ref.watch(
          dataSaverRevealProvider.select((s) => s.contains(renoteNoteId)),
        );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleCancel();
      },
      child: TooltipTheme(
        data: const TooltipThemeData(preferBelow: false),
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            leading: TextButton(
              onPressed: _handleCancel,
              child: const Text('キャンセル', softWrap: false),
            ),
            leadingWidth: 110,
            title: _isEditingScheduled ? const Text('予約投稿を編集') : null,
            actions: [
              // 予約投稿の編集内容は端末の下書きへは保存しない（予約は
              // サーバーに残っているため、二重に管理させない）。
              if (!_isEditingScheduled)
                TextButton.icon(
                  onPressed: _saveDraft,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('下書き保存'),
                ),
            ],
          ),
          body: Column(
            children: [
              // リプライ先プレビュー（テキストエリアの外に固定表示）
              if (_replyToNote != null)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _replyToNote!.user.acct,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (_replyToNote!.text != null)
                        Text(
                          _replyToNote!.text!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                    ],
                  ),
                ),

              // 引用プレビュー（引用して投稿する場合）
              if (_renoteToNote != null)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.format_quote, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            _renoteToNote!.user.acct,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      if (_renoteToNote!.text != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _renoteToNote!.text!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      if (_renoteToNote!.files.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: SizedBox(
                            height: 80,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _renoteToNote!.files.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (ctx, i) {
                                final f = _renoteToNote!.files[i];
                                return ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: f.isImage && !deferRenoteMedia
                                      ? CachedNetworkImage(
                                          cacheManager: AppCacheManager(),
                                          imageUrl: f.thumbnailUrl ?? f.url,
                                          width: 140,
                                          height: 80,
                                          fit: BoxFit.cover,
                                        )
                                      : Container(
                                          width: 140,
                                          height: 80,
                                          color: theme
                                              .colorScheme
                                              .surfaceContainerHighest,
                                          padding: const EdgeInsets.all(8),
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                f.isVideo
                                                    ? Icons.play_arrow
                                                    : f.isImage
                                                    ? Icons.image_outlined
                                                    : Icons
                                                          .insert_drive_file_outlined,
                                                size: 28,
                                                color:
                                                    theme.colorScheme.primary,
                                              ),
                                              const SizedBox(height: 6),
                                              Text(
                                                f.name,
                                                style:
                                                    theme.textTheme.labelSmall,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ],
                                          ),
                                        ),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

              // CW入力エリア / CWプレビュー
              // 空の警告文言は投稿時に送らないので、プレビューでも出さない。
              if (_cwEnabled && _showPreview && _cwController.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: CwBar(
                    cw: _cwController.text,
                    emojiResolver: EmojiResolver(
                      instanceEmojis: ref.watch(customEmojiUrlMapProvider),
                    ),
                    enableAnimations: true,
                  ),
                )
              else if (_cwEnabled && !_showPreview)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: TextField(
                    controller: _cwController,
                    maxLines: 1,
                    decoration: InputDecoration(
                      hintText: '警告文言（CW）...',
                      prefixIcon: const Icon(
                        Icons.warning_amber_outlined,
                        size: 18,
                      ),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),

              // テキスト入力 / MFMプレビュー切り替えエリア
              Expanded(
                child: _showPreview
                    ? _MfmPreviewArea(text: _textController.text)
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: TextField(
                          controller: _textController,
                          maxLines: null,
                          expands: true,
                          textAlignVertical: TextAlignVertical.top,
                          autofocus: true,
                          scrollPadding: EdgeInsets.zero,
                          decoration: InputDecoration(
                            hintText: _replyToNote != null
                                ? '${_replyToNote!.user.name} に返信...'
                                : '何かつぶやく...',
                            border: InputBorder.none,
                          ),
                          onChanged: (_) {
                            setState(() {});
                            _updateSuggestions(_textController.text);
                          },
                        ),
                      ),
              ),

              // 絵文字サジェストバー
              if (_emojiSuggestions.isNotEmpty)
                _EmojiSuggestBar(
                  suggestions: _emojiSuggestions,
                  onSelect: _insertEmojiSuggestion,
                ),

              // メンションサジェストバー
              if (_userSuggestions.isNotEmpty)
                _MentionSuggestBar(
                  suggestions: _userSuggestions,
                  acctOf: _acctFor,
                  onSelect: _insertMentionSuggestion,
                ),

              // 投票プレビュー
              if (_poll != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                      color: theme.colorScheme.surfaceContainerHighest,
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.poll, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            (_poll?['choices'] as List<dynamic>)
                                .take(3)
                                .join(' / '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if ((_poll?['multiple'] as bool? ?? false))
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              '複数可',
                              style: theme.textTheme.labelSmall,
                            ),
                          ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: '投票を削除',
                          onPressed: () => setState(() => _poll = null),
                        ),
                      ],
                    ),
                  ),
                ),

              // 添付画像プレビュー（テキストエリアとフッターの間）
              if (_attachedMedia.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: SizedBox(
                    height: 100,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _attachedMedia.length,
                      separatorBuilder: (context, i) =>
                          const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final media = _attachedMedia[i];
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            GestureDetector(
                              onTap: () => _showMediaSettings(media),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: switch (media) {
                                  _LocalMedia m =>
                                    isImagePath(m.file.path)
                                        ? Image.file(
                                            File(m.file.path),
                                            width: 100,
                                            height: 100,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(
                                            width: 100,
                                            height: 100,
                                            color: theme
                                                .colorScheme
                                                .surfaceContainerHighest,
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  isVideoPath(m.file.path)
                                                      ? Icons.play_arrow
                                                      : Icons.audiotrack,
                                                  color:
                                                      theme.colorScheme.primary,
                                                ),
                                                const SizedBox(height: 6),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                      ),
                                                  child: Text(
                                                    File(
                                                      m.file.path,
                                                    ).uri.pathSegments.last,
                                                    style: theme
                                                        .textTheme
                                                        .labelSmall,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.center,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                  _DriveMedia m =>
                                    m.driveFile.isImage
                                        ? CachedNetworkImage(
                                            cacheManager: AppCacheManager(),
                                            imageUrl:
                                                m.driveFile.thumbnailUrl ??
                                                m.driveFile.url,
                                            width: 100,
                                            height: 100,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(
                                            width: 100,
                                            height: 100,
                                            color: theme
                                                .colorScheme
                                                .surfaceContainerHighest,
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  Icons
                                                      .insert_drive_file_outlined,
                                                  color:
                                                      theme.colorScheme.primary,
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                      ),
                                                  child: Text(
                                                    m.driveFile.name,
                                                    style: theme
                                                        .textTheme
                                                        .labelSmall,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.center,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                },
                              ),
                            ),
                            // 圧縮アイコン（ローカル画像かつ圧縮対象の場合）
                            if (media is _LocalMedia &&
                                ImageCompressionService.isCompressible(
                                  media.file.path,
                                ))
                              Positioned(
                                bottom: 4,
                                left: 4,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color:
                                        media.compressionLevel ==
                                            ImageCompressionLevel.none
                                        ? theme.colorScheme.surface.withValues(
                                            alpha: 0.75,
                                          )
                                        : theme.colorScheme.primary.withValues(
                                            alpha: 0.85,
                                          ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        media.compressionLevel ==
                                                ImageCompressionLevel.none
                                            ? Icons.image_outlined
                                            : Icons.compress,
                                        size: 12,
                                        color:
                                            media.compressionLevel ==
                                                ImageCompressionLevel.none
                                            ? theme.colorScheme.onSurface
                                            : theme.colorScheme.onPrimary,
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        media.compressionLevel.label,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontSize: 9,
                                              color:
                                                  media.compressionLevel ==
                                                      ImageCompressionLevel.none
                                                  ? theme.colorScheme.onSurface
                                                  : theme.colorScheme.onPrimary,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            // センシティブインジケーター
                            if (switch (media) {
                              _LocalMedia m => m.isSensitive,
                              _DriveMedia m => m.isSensitive,
                            })
                              Positioned(
                                bottom: 4,
                                right: 4,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.error.withValues(
                                      alpha: 0.85,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  padding: const EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.disabled_visible,
                                    size: 12,
                                    color: theme.colorScheme.onError,
                                  ),
                                ),
                              ),
                            Positioned(
                              top: -6,
                              right: -6,
                              child: GestureDetector(
                                onTap: () => _removeMedia(i),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.error,
                                    shape: BoxShape.circle,
                                  ),
                                  padding: const EdgeInsets.all(2),
                                  child: Icon(
                                    Icons.close,
                                    size: 22,
                                    color: theme.colorScheme.onError,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),

              // 予約日時
              if (_scheduledAt != null)
                _ScheduledAtChip(
                  scheduledAt: _scheduledAt!,
                  onTap: _isPosting ? null : _pickScheduledAt,
                  onDeleted: _isPosting
                      ? null
                      : () => setState(() => _scheduledAt = null),
                ),

              // アップロード中インジケーター
              if (_isUploadingMedia)
                LinearProgressIndicator(
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),

              // フッター上段
              Container(
                // 下段で SafeArea を使っているためここではナビゲーションバー分の余白は付けない
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                child: Row(
                  children: [
                    // アカウントアイコン（タップで切り替え）
                    GestureDetector(
                      onTap: () => _showAccountSwitcher(context, ref),
                      child: UserAvatar(
                        avatarUrl: account?.avatarUrl,
                        radius: 16,
                        iconSize: 16,
                      ),
                    ),
                    const SizedBox(width: 8),

                    // 文字数カウンター
                    Text(
                      '$_charCount / $_charLimit',
                      style: TextStyle(
                        fontSize: 12,
                        color: _isOverLimit
                            ? theme.colorScheme.error
                            : theme.colorScheme.outline,
                        fontWeight: _isOverLimit ? FontWeight.bold : null,
                      ),
                    ),
                    const SizedBox(width: 8),

                    // チャンネル選択ボタン
                    IconButton(
                      icon: Icon(
                        Icons.tag,
                        size: 20,
                        color: _selectedChannelId != null
                            ? theme.colorScheme.primary
                            : null,
                      ),
                      tooltip: _selectedChannelName != null
                          ? 'チャンネル: ${_selectedChannelName!}'
                          : 'チャンネルを選択',
                      onPressed: _showChannelPicker,
                    ),

                    // チャンネル名を Expanded で中央エリアに収める（右側ボタンを押し出さない）
                    Expanded(
                      child: _selectedChannelName != null
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: InputChip(
                                label: Text(
                                  _selectedChannelName!.isEmpty
                                      ? 'チャンネル'
                                      : _selectedChannelName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                                onDeleted: () => setState(() {
                                  _selectedChannelId = null;
                                  _selectedChannelName = null;
                                }),
                                backgroundColor:
                                    theme.colorScheme.surfaceContainerHighest,
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: theme.colorScheme.outlineVariant,
                                  ),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),

                    // 公開範囲ボタン
                    IconButton(
                      icon: Icon(visibilityIcon(_visibility), size: 20),
                      tooltip: AppConstants.visibilityLabels[_visibility],
                      onPressed: _showVisibilityPicker,
                    ),

                    // 投稿ボタン
                    FilledButton(
                      onPressed:
                          ((_textController.text.trim().isEmpty &&
                                  _attachedMedia.isEmpty) ||
                              _isOverLimit ||
                              _isPosting)
                          ? null
                          : _post,
                      child: _isPosting
                          ? const SizedBox(
                              height: 14,
                              width: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_scheduledAt != null ? '予約' : '投稿'),
                    ),
                  ],
                ),
              ),

              // フッター下段
              SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Row(
                    children: [
                      // メディア添付（最大16件）
                      IconButton(
                        icon: _attachedMedia.isNotEmpty
                            ? Badge(
                                label: Text('${_attachedMedia.length}'),
                                child: const Icon(Icons.image_outlined),
                              )
                            : const Icon(Icons.image_outlined),
                        tooltip: 'メディアを添付（最大16件）',
                        onPressed: _isPosting ? null : _pickMedia,
                      ),

                      // 下書き一覧
                      IconButton(
                        icon: const Icon(Icons.edit_note),
                        tooltip: '下書き一覧',
                        onPressed: () => context.push('/drafts'),
                      ),

                      // CWトグル
                      IconButton(
                        icon: Icon(
                          Icons.warning_amber_outlined,
                          color: _cwEnabled ? theme.colorScheme.primary : null,
                        ),
                        tooltip: 'CW（警告文言）',
                        onPressed: () => setState(() {
                          _cwEnabled = !_cwEnabled;
                          if (!_cwEnabled) _cwController.clear();
                        }),
                      ),

                      // 投票作成
                      IconButton(
                        icon: Icon(
                          Icons.poll,
                          color: _poll != null
                              ? theme.colorScheme.primary
                              : null,
                        ),
                        tooltip: '投票を追加',
                        onPressed: _isPosting ? null : _showPollEditor,
                      ),

                      // 予約投稿
                      if (showScheduleButton)
                        IconButton(
                          icon: Icon(
                            Icons.schedule,
                            color: _scheduledAt != null
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          tooltip: '予約投稿',
                          onPressed: _isPosting ? null : _pickScheduledAt,
                        ),

                      // MFMプレビュートグル
                      IconButton(
                        icon: Icon(
                          Icons.visibility_outlined,
                          color: _showPreview
                              ? theme.colorScheme.primary
                              : null,
                        ),
                        tooltip: _showPreview ? '編集に戻る' : 'MFMプレビュー',
                        onPressed: () =>
                            setState(() => _showPreview = !_showPreview),
                      ),

                      // 絵文字ピッカー
                      IconButton(
                        icon: const Icon(Icons.emoji_emotions_outlined),
                        tooltip: '絵文字',
                        onPressed: () async {
                          final name = await showModalBottomSheet<String>(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) => EmojiPickerSheet(
                              onContinuousInsert: _insertPickedEmoji,
                              onContinuousUndo: _removePickedEmoji,
                            ),
                          );
                          if (name != null && mounted) {
                            _insertPickedEmoji(name);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- 予約日時チップ ----

/// 入力欄の下に出す予約日時。タップで日時を変更、✕で予約を外して即時投稿に戻す。
///
/// 日時は端末のローカル時刻で表示する。設定の「タイムゾーン」に合わせないのは、
/// 日時ピッカーの入力が端末のローカル時刻で、入力と表示を食い違わせないため。
class _ScheduledAtChip extends StatelessWidget {
  final DateTime scheduledAt;
  final VoidCallback? onTap;
  final VoidCallback? onDeleted;

  const _ScheduledAtChip({
    required this.scheduledAt,
    required this.onTap,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 投稿に失敗した予約を開き直したときなど、日時が過ぎていることがある。
    final isPast = !scheduledAt.isAfter(DateTime.now());
    final color = isPast ? theme.colorScheme.error : theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: InputChip(
          avatar: Icon(Icons.schedule, size: 18, color: color),
          label: Text(
            isPast
                ? '予約: ${formatYmdWeekdayHm(scheduledAt)}（日時を過ぎています）'
                : '予約: ${formatYmdWeekdayHm(scheduledAt)}',
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
          tooltip: '予約日時を変更',
          onPressed: onTap,
          onDeleted: onDeleted,
          deleteButtonTooltipMessage: '予約を解除',
          shape: StadiumBorder(side: BorderSide(color: color)),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

// ---- MFMプレビューエリア ----

class _MfmPreviewArea extends ConsumerWidget {
  final String text;
  const _MfmPreviewArea({required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    if (text.trim().isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(
          'プレビューするテキストがありません',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: MfmContent(
        text: text,
        emojiResolver: EmojiResolver(
          instanceEmojis: ref.watch(customEmojiUrlMapProvider),
        ),
        enableAnimations: true,
      ),
    );
  }
}

// ---- 絵文字サジェストバー ----

class _EmojiSuggestBar extends ConsumerWidget {
  final List<CustomEmojiModel> suggestions;
  final void Function(String name) onSelect;

  const _EmojiSuggestBar({required this.suggestions, required this.onSelect});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // 絵文字URLマップ
    final urlMap = ref.watch(customEmojiUrlMapProvider);
    final blocksIcons = ref.watch(dataSaverModeProvider).blocksIcons;

    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemCount: suggestions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 4),
        itemBuilder: (_, i) {
          final emoji = suggestions[i];
          final name = emoji.name;
          final url = urlMap[name] ?? emoji.url;
          return InkWell(
            onTap: () => onSelect(name),
            onLongPress: url == null
                ? null
                : () =>
                      showCustomEmojiDetailSheet(context, name: name, url: url),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.colorScheme.outline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 名前は常に横に出しているので、画像を取得しない場合は単に省く
                  if (!blocksIcons) ...[
                    if (url != null)
                      CachedNetworkImage(
                        cacheManager: AppCacheManager(),
                        imageUrl: url,
                        width: 24,
                        height: 24,
                        fit: BoxFit.contain,
                        errorWidget: (_, _, _) =>
                            const Icon(Icons.emoji_emotions, size: 20),
                      )
                    else
                      const Icon(Icons.emoji_emotions, size: 20),
                    const SizedBox(width: 4),
                  ],
                  Text(':$name:', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ---- メンションサジェストバー ----

class _MentionSuggestBar extends StatelessWidget {
  final List<UserModel> suggestions;

  /// 本文に挿入されるのと同じ表記をチップに出すため、変換は呼び出し元に任せる
  final String Function(UserModel user) acctOf;
  final void Function(UserModel user) onSelect;

  const _MentionSuggestBar({
    required this.suggestions,
    required this.acctOf,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemCount: suggestions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 4),
        itemBuilder: (_, i) {
          final user = suggestions[i];
          return InkWell(
            onTap: () => onSelect(user),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.colorScheme.outline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UserAvatar(avatarUrl: user.avatarUrl, radius: 12),
                  const SizedBox(width: 6),
                  Text(acctOf(user), style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _JaConfirmAssetPickerTextDelegate
    extends JapaneseAssetPickerTextDelegate {
  const _JaConfirmAssetPickerTextDelegate();

  @override
  String get confirm => '確定';
}

/// ビューアーで「選択」テキスト部分もタップ可能にするカスタムデリゲート
class _WideSelectViewerDelegate
    extends DefaultAssetPickerViewerBuilderDelegate {
  _WideSelectViewerDelegate({
    required super.currentIndex,
    required super.previewAssets,
    required super.themeData,
    super.selectorProvider,
    super.provider,
    super.selectedAssets,
    super.previewThumbnailSize,
    super.maxAssets,
    super.shouldReversePreview,
    super.selectPredicate,
    super.shouldAutoplayPreview,
  });

  @override
  Widget selectButton(BuildContext context) {
    return StreamBuilder<int>(
      initialData: currentIndex,
      stream: pageStreamController.stream,
      builder: (ctx, snapshot) {
        final index = snapshot.requireData;
        final assetIndex = shouldReversePreview
            ? previewAssets.length - index - 1
            : index;
        if (assetIndex < 0 || assetIndex >= previewAssets.length) {
          return const SizedBox.shrink();
        }
        final asset = previewAssets.elementAt(assetIndex);
        final p = provider;
        if (p == null) return const SizedBox.shrink();
        return AnimatedBuilder(
          animation: p,
          builder: (context, _) {
            final bool isSelected = p.currentlySelectedAssets.contains(asset);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChangingSelected(context, asset, isSelected),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    value: isSelected,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999999),
                    ),
                    onChanged: null,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  Text(
                    textDelegate.select,
                    style: const TextStyle(fontSize: 17, height: 1.2),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// ギャラリーピッカー用カスタムデリゲート（_WideSelectViewerDelegate を使用）
class _WideSelectPickerDelegate extends DefaultAssetPickerBuilderDelegate {
  // super に固定値（dragToSelect/gridCount）を渡すため明示的な super 呼び出しが必要
  // ignore: use_super_parameters
  _WideSelectPickerDelegate({
    required DefaultAssetPickerProvider provider,
    required PermissionState initialPermission,
    AssetPickerTextDelegate? textDelegate,
    Color? themeColor,
    required this.confirmDestructive,
    required this.onOpenOsPicker,
    required this.onOsPickerSelected,
  }) : super(
         provider: provider,
         initialPermission: initialPermission,
         textDelegate: textDelegate,
         themeColor: themeColor,
         // スクロール中の指の動きが pan ジェスチャとして拾われ、なぞった
         // タイルが連続選択されてしまう「ドラッグ選択」を無効化する。
         // （未指定だと !accessibleNavigation にフォールバックし通常端末では有効になる）
         dragToSelect: false,
       );

  final bool confirmDestructive;

  /// OS標準ピッカーを起動し、選択結果を [List<XFile>] で返す。
  /// null / 空の場合は操作なし（キャンセル等）とみなす。
  final Future<List<XFile>?> Function() onOpenOsPicker;

  /// OS標準ピッカーで選択が確定したとき、XFile リストを呼び出し元に渡す。
  /// デリゲートはこの後 null でピッカーを閉じる。
  final void Function(List<XFile>) onOsPickerSelected;

  @override
  AssetPickerAppBar appBar(BuildContext context) {
    final base = super.appBar(context);
    return AssetPickerAppBar(
      title: base.title,
      leading: base.leading,
      blurRadius: base.blurRadius,
      actions: [
        IconButton(
          tooltip: 'OS標準ピッカーで開く',
          icon: const Icon(Icons.collections_outlined),
          onPressed: () async {
            final xfiles = await onOpenOsPicker();
            if (xfiles == null || xfiles.isEmpty) return;
            onOsPickerSelected(xfiles);
            // List<XFile> を直接 pop すると型不一致エラーになるため、
            // 結果は onOsPickerSelected で渡し、ピッカー自体は null で閉じる。
            if (context.mounted) Navigator.of(context).maybePop();
          },
        ),
      ],
    );
  }

  Future<void> _clearAllSelections(BuildContext context) async {
    if (confirmDestructive) {
      final errorColor = theme.colorScheme.error;
      final onErrorColor = theme.colorScheme.onError;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('選択を全て解除しますか？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('キャンセル'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: errorColor,
                foregroundColor: onErrorColor,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.deselect_outlined, size: 18),
              label: const Text('解除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    provider.selectedAssets = [];
  }

  @override
  Widget bottomActionBar(BuildContext context) {
    return AnimatedBuilder(
      animation: provider,
      builder: (_, _) {
        final bottomPadding = MediaQuery.paddingOf(context).bottom;
        final hasSelection = provider.isSelectedNotEmpty;
        final children = <Widget>[
          if (isPermissionLimited) accessLimitedBottomTip(context),
          Container(
            height: bottomActionBarHeight + bottomPadding,
            padding: const EdgeInsets.symmetric(
              horizontal: 20,
            ).copyWith(bottom: bottomPadding),
            color: theme.bottomAppBarTheme.color,
            child: Row(
              children: [
                previewButton(context),
                const Spacer(),
                if (hasSelection)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                      padding: const EdgeInsetsDirectional.only(end: 12),
                    ),
                    onPressed: () => _clearAllSelections(context),
                    icon: const Icon(Icons.deselect_outlined, size: 18),
                    label: const Text('全解除'),
                  ),
                confirmButton(context),
              ],
            ),
          ),
        ];
        return Column(mainAxisSize: MainAxisSize.min, children: children);
      },
    );
  }

  @override
  Future<void> viewAsset(
    BuildContext context,
    int? index,
    AssetEntity currentAsset,
  ) async {
    // WeChat Momentモードは標準の実装を使用
    if (isWeChatMoment) {
      return super.viewAsset(context, index, currentAsset);
    }
    final p = context.read<DefaultAssetPickerProvider>();
    if (!p.selectedAssets.contains(currentAsset) && p.selectedMaximumAssets) {
      return;
    }
    final revert = effectiveShouldRevertGrid(context);
    final List<AssetEntity> current;
    final int effectiveIndex;
    final selected = p.selectedAssets;
    if (index == null) {
      final list = revert
          ? p.selectedAssets.reversed.toList(growable: false)
          : List<AssetEntity>.from(p.selectedAssets);
      effectiveIndex = list.indexOf(currentAsset);
      current = list;
    } else {
      current = p.currentAssets;
      effectiveIndex = revert ? current.length - index - 1 : index;
    }
    if (current.isEmpty) return;
    final viewerProvider = AssetPickerViewerProvider<AssetEntity>(
      selected,
      maxAssets: p.maxAssets,
    );
    final result = await AssetPickerViewer.pushToViewerWithDelegate(
      context,
      delegate: _WideSelectViewerDelegate(
        currentIndex: effectiveIndex.clamp(0, current.length - 1),
        previewAssets: current,
        themeData: theme,
        previewThumbnailSize: previewThumbnailSize,
        selectPredicate: selectPredicate,
        selectedAssets: selected,
        selectorProvider: p,
        maxAssets: p.maxAssets,
        shouldReversePreview: revert,
        shouldAutoplayPreview: shouldAutoplayPreview,
        provider: viewerProvider,
      ),
      useRootNavigator: viewerUseRootNavigator,
      pageRouteSettings: viewerPageRouteSettings,
      pageRouteBuilder: viewerPageRouteBuilder,
    );
    if (result != null && context.mounted) {
      Navigator.maybeOf(context)?.maybePop(result);
    }
  }
}
