class AppConstants {
  AppConstants._();

  static const String appName = 'Coerie';
  static const int defaultNoteLimit = 3000;

  // Hive box names
  static const String draftsBox = 'drafts';
  static const String accountsBox = 'accounts';

  // SharedPreferences keys
  static const String settingsKey = 'app_settings';

  /// メンション履歴のキー接頭辞。末尾にアカウントIDを繋げる。
  /// 設定JSON（[settingsKey]）とは別キーにして、設定のエクスポート対象から外している。
  static const String mentionHistoryKeyPrefix = 'mention_history_';

  /// メンション履歴の保持件数上限
  static const int mentionHistoryLimit = 50;

  /// 絵文字ピッカーの連続入力モード。ピッカー上で切り替える使い勝手の状態なので、
  /// 設定JSON（[settingsKey]）には含めずエクスポート対象から外している。
  static const String emojiContinuousInputKey = 'emoji_continuous_input';

  // Misskey visibility
  static const String visibilityPublic = 'public';
  static const String visibilityHome = 'home';
  static const String visibilityFollowers = 'followers';
  static const String visibilitySpecified = 'specified';

  // リノートの公開範囲設定
  static const String renoteVisibilitySameAsLastPost = 'same_as_last_post';

  static const Map<String, String> renoteVisibilityLabels = {
    visibilityPublic: '全体公開',
    visibilityHome: 'ホームのみ',
    visibilityFollowers: 'フォロワーのみ',
    renoteVisibilitySameAsLastPost: '直前の投稿と同じ公開範囲',
  };

  // Tab types
  static const String tabTypeHome = 'home';
  static const String tabTypeLocal = 'local';
  static const String tabTypeSocial = 'social';
  static const String tabTypeGlobal = 'global';
  static const String tabTypeNotifications = 'notifications';
  static const String tabTypeList = 'list';
  static const String tabTypeAntenna = 'antenna';
  static const String tabTypeChannel = 'channel';

  static const Map<String, String> visibilityLabels = {
    visibilityPublic: '全体公開',
    visibilityHome: 'ホームのみ',
    visibilityFollowers: 'フォロワーのみ',
    visibilitySpecified: 'ユーザー指定',
  };

  static const Map<String, String> tabTypeLabels = {
    tabTypeHome: 'ホーム',
    tabTypeLocal: 'ローカル',
    tabTypeSocial: 'ソーシャル',
    tabTypeGlobal: '連合',
    tabTypeNotifications: '通知',
    tabTypeList: 'リスト',
    tabTypeAntenna: 'アンテナ',
    tabTypeChannel: 'チャンネル',
  };
}
