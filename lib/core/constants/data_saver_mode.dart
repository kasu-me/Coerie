/// 通信量節約モード。
///
/// 段階が上がるほど読み込みを抑える。上位のモードは下位のモードの制限をすべて含むため、
/// 2つの独立したスイッチではなく1つの段階として持つ。
enum DataSaverMode {
  off,

  /// ノートの添付メディア・OGPカード・バナーを読み込まない。
  saving,

  /// [saving] に加えて、アイコン・カスタム絵文字（Twemoji を含む）も読み込まない。
  superSaving;

  String get label => switch (this) {
    DataSaverMode.off => 'オフ',
    DataSaverMode.saving => '通信量節約モード',
    DataSaverMode.superSaving => '超通信量節約モード',
  };

  String get description => switch (this) {
    DataSaverMode.off => 'すべて通常どおり読み込む',
    DataSaverMode.saving => 'メディア・リンクのプレビュー・バナーを読み込まない',
    DataSaverMode.superSaving => '上記に加えて、アイコン・絵文字の画像も読み込まない',
  };

  /// 添付メディア・OGPカード・バナーの自動読み込みを止めるか。
  bool get blocksMedia => this != DataSaverMode.off;

  /// アバター・絵文字などの小さな画像の読み込みも止めるか。
  bool get blocksIcons => this == DataSaverMode.superSaving;

  static DataSaverMode fromName(String? name) => DataSaverMode.values
      .firstWhere((m) => m.name == name, orElse: () => DataSaverMode.off);
}
