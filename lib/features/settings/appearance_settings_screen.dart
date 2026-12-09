import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/app_settings_model.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/widgets/section_header.dart';

class AppearanceSettingsScreen extends ConsumerWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('外観')),
      body: ListView(
        children: [
          // --- テーマ ---
          SectionHeader('テーマ'),
          RadioGroup<String>(
            groupValue: settings.theme,
            onChanged: (v) => ref.read(settingsProvider.notifier).setTheme(v!),
            child: Column(
              children: const [
                RadioListTile<String>(
                  title: Text('システム設定に合わせる'),
                  value: 'system',
                ),
                RadioListTile<String>(title: Text('ライト'), value: 'light'),
                RadioListTile<String>(title: Text('ダーク'), value: 'dark'),
              ],
            ),
          ),

          // --- フォントサイズ ---
          SectionHeader('フォントサイズ'),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${settings.fontSize.toStringAsFixed(0)}pt'),
                Slider(
                  min: 10,
                  max: 22,
                  divisions: 12,
                  value: settings.fontSize,
                  label: settings.fontSize.toStringAsFixed(0),
                  onChanged: (v) =>
                      ref.read(settingsProvider.notifier).setFontSize(v),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const [Text('小'), Text('大')],
                ),
              ],
            ),
          ),

          // --- 絵文字サイズ ---
          SectionHeader('カスタム絵文字サイズ'),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('×${settings.customEmojiScale.toStringAsFixed(1)}'),
                Slider(
                  min: AppSettingsModel.minCustomEmojiScale,
                  max: AppSettingsModel.maxCustomEmojiScale,
                  divisions: 15,
                  value: settings.customEmojiScale,
                  label: '×${settings.customEmojiScale.toStringAsFixed(1)}',
                  // divisions で刻んだ値は 1.2000000000000002 のような誤差を含むため、
                  // 保存値を表示と一致させる目的で小数1桁に丸める
                  onChanged: (v) => ref
                      .read(settingsProvider.notifier)
                      .setCustomEmojiScale((v * 10).roundToDouble() / 10),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const [Text('小'), Text('大')],
                ),
              ],
            ),
          ),

          // --- アイコン ---
          SectionHeader('ユーザーアイコン'),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'サイズ: ${(settings.avatarRadius * 2).toStringAsFixed(0)}px',
                ),
                Slider(
                  min: 12,
                  max: 40,
                  divisions: 28,
                  value: settings.avatarRadius,
                  label: '${(settings.avatarRadius * 2).toStringAsFixed(0)}px',
                  onChanged: (v) =>
                      ref.read(settingsProvider.notifier).setAvatarRadius(v),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const [Text('小'), Text('大')],
                ),
              ],
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          SwitchListTile(
            secondary: const Icon(Icons.auto_awesome_outlined),
            title: const Text('アイコンデコレーションを表示'),
            subtitle: const Text('ユーザーがアイコンに付けている装飾を重ねて表示する'),
            value: settings.showAvatarDecorations,
            onChanged: (v) =>
                ref.read(settingsProvider.notifier).setShowAvatarDecorations(v),
          ),
        ],
      ),
    );
  }
}
