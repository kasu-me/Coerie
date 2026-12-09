import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/cache_service.dart';
import '../providers/settings_provider.dart';

/// リアクション絵文字の画像。
///
/// 文字を画像にした横長のカスタム絵文字は、正方形に収めると読めないほど小さくなるため、
/// 高さを [size] に揃えて横へ伸ばす。
///
/// 親の最大幅を超える場合は、比率を保ったまま親の幅に収まるよう縮小される。
/// `Row` の非 Flex 子には幅の上限が渡らずはみ出すので、呼び出し側で
/// `Flexible` などにより上限を与えること。
///
/// 超通信量節約モードでは画像を取得せず、常に [fallback] を表示する。
class ReactionImage extends ConsumerWidget {
  final String imageUrl;
  final double size;

  /// 読み込みに失敗したときに代わりに表示するウィジェット。
  final Widget fallback;

  const ReactionImage({
    super.key,
    required this.imageUrl,
    required this.size,
    required this.fallback,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(dataSaverModeProvider).blocksIcons) return fallback;
    return ConstrainedBox(
      // 読み込み中は比率が分からない。正方形の枠を確保しておくことで、大半を占める
      // 正方形の絵文字では読み込み完了時にレイアウトがずれない。
      // 縦長の絵文字も同じ枠に収まり、横幅が絵文字ごとにばらつかない。
      constraints: BoxConstraints(minWidth: size),
      child: CachedNetworkImage(
        cacheManager: AppCacheManager(),
        imageUrl: imageUrl,
        height: size,
        fit: BoxFit.contain,
        // 未指定だと CachedNetworkImage は空の Container() を置き、親の最大幅いっぱいに
        // 広がる（高さや幅を指定していてもプレースホルダーには適用されない）。
        // 読み込み完了後もフェードアウトが終わるまで残るので、枠と同じ大きさに固定する。
        placeholder: (_, _) => SizedBox.square(dimension: size),
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}
