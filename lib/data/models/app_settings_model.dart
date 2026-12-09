import 'dart:convert';
import '../../core/constants/data_saver_mode.dart';
import '../../core/constants/image_compression_level.dart';

class TabConfigModel {
  final String id;
  final String label;
  final String type;
  final String? sourceId; // リスト/アンテナタブ用のID
  final bool? withReplies; // 他の人へのリプライを表示（ローカルTL・ソーシャルTLのみ）
  final bool? withRenotes; // リノートを表示（ホーム/ローカル/ソーシャル/グローバル/リストTL）
  final bool? withFiles; // ファイル付きのみ表示（ホーム/ローカル/ソーシャル/グローバル/リストTL）

  const TabConfigModel({
    required this.id,
    required this.label,
    required this.type,
    this.sourceId,
    this.withReplies,
    this.withRenotes,
    this.withFiles,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'type': type,
    if (sourceId != null) 'sourceId': sourceId,
    if (withReplies != null) 'withReplies': withReplies,
    if (withRenotes != null) 'withRenotes': withRenotes,
    if (withFiles != null) 'withFiles': withFiles,
  };

  factory TabConfigModel.fromJson(Map<String, dynamic> json) => TabConfigModel(
    id: json['id'] as String,
    label: json['label'] as String,
    type: json['type'] as String,
    sourceId: json['sourceId'] as String?,
    withReplies: json['withReplies'] as bool?,
    withRenotes: json['withRenotes'] as bool?,
    withFiles: json['withFiles'] as bool?,
  );

  TabConfigModel copyWith({
    String? id,
    String? label,
    String? type,
    String? sourceId,
    bool? withReplies,
    bool? withRenotes,
    bool? withFiles,
  }) => TabConfigModel(
    id: id ?? this.id,
    label: label ?? this.label,
    type: type ?? this.type,
    sourceId: sourceId ?? this.sourceId,
    withReplies: withReplies ?? this.withReplies,
    withRenotes: withRenotes ?? this.withRenotes,
    withFiles: withFiles ?? this.withFiles,
  );
}

class AppSettingsModel {
  static const double minCustomEmojiScale = 0.5;
  static const double maxCustomEmojiScale = 2.0;

  final String theme; // 'light', 'dark', 'system'
  final double fontSize;
  final double customEmojiScale; // 本文中のカスタム絵文字の大きさ（文字サイズに対する倍率、0.5〜2.0）
  final bool realtimeUpdate;
  final List<TabConfigModel> tabs;
  final bool notificationsEnabled;
  final bool notifyReply;
  final bool notifyFollow;
  final bool notifyReaction;
  final bool dateTimeRelative; // true=相対表示, false=絶対表示
  final String defaultVisibility; // 投稿のデフォルト公開範囲
  final int? timezoneOffsetHours; // null=デバイスのローカルタイムゾーン, 数値=UTC+N
  final bool confirmDestructive; // 破壊的操作の確認ダイアログを表示する
  final bool mfmAnimation; // MFMアニメーションを有効にする（デフォルト: false=静的表示）
  final bool collapseNote; // 長い投稿を省略表示する（デフォルト: true）
  final double avatarRadius; // タイムラインのユーザーアイコンの半径（デフォルト: 20.0）
  final bool showAvatarDecorations; // アイコンデコレーションを表示する（デフォルト: true）
  final bool showInstanceTicker; // リモートユーザーのノートにサーバーラベルを表示する（デフォルト: true）
  final ImageCompressionLevel
  defaultImageCompressionLevel; // 画像アップロード時のデフォルト圧縮レベル
  final String renoteVisibility; // リノート時の公開範囲（デフォルト: 'same_as_last_post'）
  final List<String>
  hiddenDrawerButtons; // ホームドロワーで非表示にするボタン（DrawerButtonKey.name）。未収載のキーは常に表示扱い
  final bool openLocalLinksInApp; // 自サーバのリンクをアプリ内で開く（デフォルト: true）
  final bool
  groupNotifications; // 同じノートへのリアクション・リノート通知をまとめる（デフォルト: true。ブラウザ版の既定に合わせる）
  final DataSaverMode dataSaverMode; // 通信量節約モード（デフォルト: off）

  const AppSettingsModel({
    this.theme = 'system',
    this.fontSize = 14.0,
    this.customEmojiScale = 1.0,
    this.realtimeUpdate = true,
    this.tabs = const [],
    this.notificationsEnabled = true,
    this.notifyReply = true,
    this.notifyFollow = true,
    this.notifyReaction = true,
    this.dateTimeRelative = true,
    this.defaultVisibility = 'public',
    this.timezoneOffsetHours,
    this.confirmDestructive = true,
    this.mfmAnimation = false,
    this.collapseNote = true,
    this.avatarRadius = 20.0,
    this.showAvatarDecorations = true,
    this.showInstanceTicker = true,
    this.defaultImageCompressionLevel = ImageCompressionLevel.none,
    this.renoteVisibility = 'same_as_last_post',
    this.hiddenDrawerButtons = const [],
    this.openLocalLinksInApp = true,
    this.groupNotifications = true,
    this.dataSaverMode = DataSaverMode.off,
  });

  AppSettingsModel copyWith({
    String? theme,
    double? fontSize,
    double? customEmojiScale,
    bool? realtimeUpdate,
    List<TabConfigModel>? tabs,
    bool? notificationsEnabled,
    bool? notifyReply,
    bool? notifyFollow,
    bool? notifyReaction,
    bool? dateTimeRelative,
    String? defaultVisibility,
    Object? timezoneOffsetHours = _sentinel,
    bool? confirmDestructive,
    bool? mfmAnimation,
    bool? collapseNote,
    double? avatarRadius,
    bool? showAvatarDecorations,
    bool? showInstanceTicker,
    ImageCompressionLevel? defaultImageCompressionLevel,
    String? renoteVisibility,
    List<String>? hiddenDrawerButtons,
    bool? openLocalLinksInApp,
    bool? groupNotifications,
    DataSaverMode? dataSaverMode,
  }) => AppSettingsModel(
    theme: theme ?? this.theme,
    fontSize: fontSize ?? this.fontSize,
    customEmojiScale: customEmojiScale ?? this.customEmojiScale,
    realtimeUpdate: realtimeUpdate ?? this.realtimeUpdate,
    tabs: tabs ?? this.tabs,
    notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
    notifyReply: notifyReply ?? this.notifyReply,
    notifyFollow: notifyFollow ?? this.notifyFollow,
    notifyReaction: notifyReaction ?? this.notifyReaction,
    dateTimeRelative: dateTimeRelative ?? this.dateTimeRelative,
    defaultVisibility: defaultVisibility ?? this.defaultVisibility,
    timezoneOffsetHours: identical(timezoneOffsetHours, _sentinel)
        ? this.timezoneOffsetHours
        : timezoneOffsetHours as int?,
    confirmDestructive: confirmDestructive ?? this.confirmDestructive,
    mfmAnimation: mfmAnimation ?? this.mfmAnimation,
    collapseNote: collapseNote ?? this.collapseNote,
    avatarRadius: avatarRadius ?? this.avatarRadius,
    showAvatarDecorations: showAvatarDecorations ?? this.showAvatarDecorations,
    showInstanceTicker: showInstanceTicker ?? this.showInstanceTicker,
    defaultImageCompressionLevel:
        defaultImageCompressionLevel ?? this.defaultImageCompressionLevel,
    renoteVisibility: renoteVisibility ?? this.renoteVisibility,
    hiddenDrawerButtons: hiddenDrawerButtons ?? this.hiddenDrawerButtons,
    openLocalLinksInApp: openLocalLinksInApp ?? this.openLocalLinksInApp,
    groupNotifications: groupNotifications ?? this.groupNotifications,
    dataSaverMode: dataSaverMode ?? this.dataSaverMode,
  );

  static const Object _sentinel = Object();

  Map<String, dynamic> toJson() => {
    'theme': theme,
    'fontSize': fontSize,
    'customEmojiScale': customEmojiScale,
    'realtimeUpdate': realtimeUpdate,
    'tabs': tabs.map((t) => t.toJson()).toList(),
    'notificationsEnabled': notificationsEnabled,
    'notifyReply': notifyReply,
    'notifyFollow': notifyFollow,
    'notifyReaction': notifyReaction,
    'dateTimeRelative': dateTimeRelative,
    'defaultVisibility': defaultVisibility,
    if (timezoneOffsetHours != null) 'timezoneOffsetHours': timezoneOffsetHours,
    'confirmDestructive': confirmDestructive,
    'mfmAnimation': mfmAnimation,
    'collapseNote': collapseNote,
    'avatarRadius': avatarRadius,
    'showAvatarDecorations': showAvatarDecorations,
    'showInstanceTicker': showInstanceTicker,
    'defaultImageCompressionLevel': defaultImageCompressionLevel.index,
    'renoteVisibility': renoteVisibility,
    'hiddenDrawerButtons': hiddenDrawerButtons,
    'openLocalLinksInApp': openLocalLinksInApp,
    'groupNotifications': groupNotifications,
    // enum の index ではなく name で保存する。段階を増やして並びが変わっても
    // 既存ユーザーの設定が別のモードに化けないようにするため。
    'dataSaverMode': dataSaverMode.name,
  };

  factory AppSettingsModel.fromJson(Map<String, dynamic> json) =>
      AppSettingsModel(
        theme: json['theme'] as String? ?? 'system',
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 14.0,
        // インポートした設定ファイルが手で書き換えられていてもスライダーの範囲外にならないよう丸める
        customEmojiScale:
            ((json['customEmojiScale'] as num?)?.toDouble() ?? 1.0)
                .clamp(minCustomEmojiScale, maxCustomEmojiScale),
        realtimeUpdate: json['realtimeUpdate'] as bool? ?? true,
        tabs: (json['tabs'] as List<dynamic>? ?? [])
            .map((t) => TabConfigModel.fromJson(t as Map<String, dynamic>))
            .toList(),
        notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
        notifyReply: json['notifyReply'] as bool? ?? true,
        notifyFollow: json['notifyFollow'] as bool? ?? true,
        notifyReaction: json['notifyReaction'] as bool? ?? true,
        dateTimeRelative: json['dateTimeRelative'] as bool? ?? true,
        defaultVisibility: json['defaultVisibility'] as String? ?? 'public',
        timezoneOffsetHours: json['timezoneOffsetHours'] as int?,
        confirmDestructive: json['confirmDestructive'] as bool? ?? true,
        mfmAnimation: json['mfmAnimation'] as bool? ?? false,
        collapseNote: json['collapseNote'] as bool? ?? true,
        avatarRadius: (json['avatarRadius'] as num?)?.toDouble() ?? 20.0,
        showAvatarDecorations: json['showAvatarDecorations'] as bool? ?? true,
        showInstanceTicker: json['showInstanceTicker'] as bool? ?? true,
        defaultImageCompressionLevel: ImageCompressionLevel
            .values[(json['defaultImageCompressionLevel'] as int?) ?? 0],
        renoteVisibility:
            json['renoteVisibility'] as String? ?? 'same_as_last_post',
        hiddenDrawerButtons:
            (json['hiddenDrawerButtons'] as List<dynamic>? ?? [])
                .map((e) => e as String)
                .toList(),
        openLocalLinksInApp: json['openLocalLinksInApp'] as bool? ?? true,
        groupNotifications: json['groupNotifications'] as bool? ?? true,
        dataSaverMode: DataSaverMode.fromName(json['dataSaverMode'] as String?),
      );

  factory AppSettingsModel.fromJsonString(String jsonString) =>
      AppSettingsModel.fromJson(jsonDecode(jsonString) as Map<String, dynamic>);

  String toJsonString() => jsonEncode(toJson());
}
