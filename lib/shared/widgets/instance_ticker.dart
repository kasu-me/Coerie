import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/cache_service.dart';
import '../../data/models/user_instance_model.dart';
import '../providers/settings_provider.dart';
import '../utils/color_utils.dart';

/// リモートユーザーの所属サーバーを示す帯ラベル。
///
/// 見た目は Misskey Web のインスタンスティッカーに合わせ、
/// サーバーのテーマカラーから透明へのグラデーションに文字を載せている。
class InstanceTicker extends ConsumerWidget {
  final UserInstanceModel instance;

  /// サーバー名が未設定のときに代わりに出すホスト名。
  final String host;

  const InstanceTicker({super.key, required this.instance, required this.host});

  // テーマカラー未設定のサーバーには Misskey Web と同じ灰色を使う
  static const _fallbackColor = Color(0xFF777777);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = colorFromHex(instance.themeColor) ?? _fallbackColor;
    final name = (instance.name?.isNotEmpty ?? false) ? instance.name! : host;
    final iconUrl = ref.watch(dataSaverModeProvider).blocksIcons
        ? null
        : instance.faviconUrl ?? instance.iconUrl;
    // Misskey Web は常に白文字だが、黄色やパステル系のテーマカラーでは読めなくなるため、
    // テーマカラーの明るさで文字色を反転させる。
    final isLightColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.light;
    final textColor = isLightColor ? Colors.black87 : Colors.white;
    // グラデーションの終端は透明でカード背景が透け、テーマカラーとカード背景の
    // どちらの上にも文字が載り得る。ぼかし影では明るい背景で効きが弱かったため、
    // 4方向にずらした影で文字色と反対色の縁取りを描き、どの背景でも輪郭を保つ。
    final outlineColor = isLightColor ? Colors.white : Colors.black87;
    final textShadow = [
      for (final offset in const [
        Offset(-0.8, -0.8),
        Offset(0.8, -0.8),
        Offset(-0.8, 0.8),
        Offset(0.8, 0.8),
      ])
        Shadow(color: outlineColor, offset: offset),
    ];
    final fallbackIcon = Icon(
      Icons.public,
      size: 12,
      color: textColor,
      shadows: textShadow,
    );

    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        gradient: LinearGradient(colors: [color, color.withAlpha(0)]),
      ),
      child: Row(
        children: [
          if (iconUrl == null)
            fallbackIcon
          else
            CachedNetworkImage(
              cacheManager: AppCacheManager(),
              imageUrl: iconUrl,
              width: 14,
              height: 14,
              fit: BoxFit.contain,
              // SVG や ICO の favicon はデコードできないため汎用アイコンで代替する
              errorWidget: (context, url, error) => fallbackIcon,
            ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.0,
                fontWeight: FontWeight.bold,
                color: textColor,
                shadows: textShadow,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
