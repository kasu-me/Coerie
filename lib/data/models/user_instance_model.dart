/// リモートユーザーの所属サーバー情報（UserLite の `instance` フィールド）。
///
/// Misskey はローカルユーザーにはこのフィールドを含めないため、
/// 存在するかどうかでリモートユーザーかを判定できる。
/// （[UserModel.host] はローカルユーザーでも接続先ホストで埋めているため判定に使えない）
class UserInstanceModel {
  final String? name;
  final String? softwareName;
  final String? iconUrl;
  final String? faviconUrl;

  /// `#RRGGBB` 形式。サーバー側でテーマカラーを設定していなければ null。
  final String? themeColor;

  const UserInstanceModel({
    this.name,
    this.softwareName,
    this.iconUrl,
    this.faviconUrl,
    this.themeColor,
  });

  factory UserInstanceModel.fromJson(Map<String, dynamic> json) {
    return UserInstanceModel(
      name: json['name'] as String?,
      softwareName: json['softwareName'] as String?,
      iconUrl: json['iconUrl'] as String?,
      faviconUrl: json['faviconUrl'] as String?,
      themeColor: json['themeColor'] as String?,
    );
  }
}
