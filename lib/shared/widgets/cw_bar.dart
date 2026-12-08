import 'package:flutter/material.dart';

import '../utils/emoji_utils.dart';
import 'mfm_content.dart';

/// CW（注釈）の警告文言を表示するバー。
///
/// タイムラインと投稿画面のプレビューで共用し、投稿前に見た目を確認できるようにしている。
///
/// 警告文言は Misskey Web 版と同じく通常の MFM として描画する（plain モードにしない）。
/// Web 版で装飾付きの CW を書く人がいるため、絵文字しか解釈しないと記法が生のまま見えてしまう。
class CwBar extends StatelessWidget {
  final String cw;
  final EmojiResolver emojiResolver;

  /// 本文が展開されているか。null のときは開閉の表示を出さない（投稿画面のプレビュー用）。
  final bool? expanded;
  final VoidCallback? onTap;
  final bool enableAnimations;
  final void Function(String username, String? host)? onMentionTap;
  final void Function(String name, String url)? onEmojiLongPress;

  const CwBar({
    super.key,
    required this.cw,
    required this.emojiResolver,
    this.expanded,
    this.onTap,
    this.enableAnimations = false,
    this.onMentionTap,
    this.onEmojiLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final expanded = this.expanded;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.warning_amber_outlined,
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: MfmContent(
                text: cw,
                emojiResolver: emojiResolver,
                enableAnimations: enableAnimations,
                onMentionTap: onMentionTap,
                onEmojiLongPress: onEmojiLongPress,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (expanded != null) ...[
              const SizedBox(width: 6),
              Text(
                expanded ? '折りたたむ' : '表示',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 14,
                color: theme.colorScheme.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
