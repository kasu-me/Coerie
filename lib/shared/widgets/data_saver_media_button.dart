import 'package:flutter/material.dart';

import '../utils/format_utils.dart';

/// 通信量節約モード中、読み込みを保留したメディアの代わりに置くボタン。
///
/// 押すまで画像を一切取得しないため、プレースホルダーにサムネイルやぼかしは使えない。
/// 何をどれだけ読み込むかを判断できるよう、件数と元ファイルの合計容量を出す。
class DataSaverMediaButton extends StatelessWidget {
  final int count;

  /// 元ファイルの合計バイト数。サーバーが返さない場合は 0 で、そのときは容量を出さない。
  final int totalBytes;

  final VoidCallback onPressed;

  const DataSaverMediaButton({
    super.key,
    required this.count,
    required this.totalBytes,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      if (count > 1) '$count件',
      if (totalBytes > 0) formatBytes(totalBytes),
    ].join('・');
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              Icons.image_outlined,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                details.isEmpty ? 'メディアを表示' : 'メディアを表示（$details）',
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
            Icon(
              Icons.download_outlined,
              size: 16,
              color: theme.colorScheme.outline,
            ),
          ],
        ),
      ),
    );
  }
}
