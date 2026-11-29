/// ユーザーに付与されている公開ロール（`users/show` の `roles` 要素）。
///
/// サーバーは isPublic なロールだけを displayOrder の降順で返すため、
/// クライアント側でのフィルタ・並べ替えはしない。
class UserRoleModel {
  final String id;
  final String name;

  /// `#RRGGBB` 形式。管理者が色を設定していないロールでは null。
  final String? color;
  final String? iconUrl;
  final String description;

  const UserRoleModel({
    required this.id,
    required this.name,
    this.color,
    this.iconUrl,
    this.description = '',
  });

  factory UserRoleModel.fromJson(Map<String, dynamic> json) {
    return UserRoleModel(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      color: json['color'] as String?,
      iconUrl: json['iconUrl'] as String?,
      description: json['description'] as String? ?? '',
    );
  }
}
