import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/data_saver_mode.dart';
import '../../core/services/cache_service.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/account_tabs_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../data/models/account_model.dart';
import '../../data/models/app_settings_model.dart';
import '../../shared/utils/account_settings_transfer.dart';
import '../../shared/utils/format_utils.dart';
import '../../shared/widgets/section_header.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(
        children: [
          // --- アカウント設定 ---
          ListTile(
            leading: const Icon(Icons.manage_accounts_outlined),
            title: const Text('アカウント設定'),
            subtitle: const Text('アカウント情報の管理'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/account-settings'),
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- 外観 ---
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('外観'),
            subtitle: const Text('テーマ・フォントサイズ・アイコンサイズ'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/appearance'),
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- タイムライン表示 ---
          ListTile(
            leading: const Icon(Icons.view_list_outlined),
            title: const Text('タイムライン表示'),
            subtitle: const Text('リアルタイム更新・投稿日時・アニメーションなど'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/timeline'),
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- 画像投稿 ---
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('画像投稿'),
            subtitle: const Text('デフォルト圧縮率'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/image-posting'),
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- 通信量節約 ---
          ListTile(
            leading: const Icon(Icons.data_saver_on_outlined),
            title: const Text('通信量節約モード'),
            subtitle: Text(settings.dataSaverMode.label),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showDataSaverModePicker(context, ref, settings),
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- タブ ---
          Consumer(
            builder: (context, ref, _) {
              final accountId = ref.watch(activeAccountProvider)?.id ?? '';
              final tabs = ref.watch(accountTabsProvider(accountId));
              return ListTile(
                leading: const Icon(Icons.tab_outlined),
                title: const Text('タブ管理'),
                subtitle: Text('${tabs.length}個のタブ'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/tabs'),
              );
            },
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- ドロワーボタン ---
          ListTile(
            leading: const Icon(Icons.menu_open_outlined),
            title: const Text('ドロワーボタン'),
            subtitle: const Text('ホーム画面ドロワーに表示するボタンを選択'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/drawer-buttons'),
          ),
          const Divider(indent: 16, endIndent: 16),

          // --- 通知 ---
          // Misskey サーバーはブラウザ向けの Web Push（RFC 8030 / VAPID / RFC 8291 暗号化） しか送信手段を持たず、FCM に直接送る口はない。
          // つまり 「Web Push をどうやって Android アプリで受けるか」が最大の設計判断になる。
          // 手段は大きく分けて4つ (UnifiedPush/自前リレーサーバー/WebSocket常駐/定期ポーリング) あるが、どれも決定打に欠ける。
          // UnifiedPushを利用すると、自前サーバー不要・Google 非依存・Misskey の仕様にそのまま乗るが、ユーザーに別アプリ（ntfy）の導入が必要で、スタンドアロンなアプリを作る方針に合わない。
          // 自前リレーサーバーを用意するのは、挙動は素直だが、コスト面･全ユーザーのトークンを一元管理する安全面で現実的ではない。
          // WebSocketを常駐させるのは、サーバー不要でリアルタイム性が高いが、バッテリー消費の問題で現実的でない。
          // 定期ポーリングは、最短15分の遅延が発生するため、一般にプッシュ通知として期待される要件を満たさない。
          // 上述の理由により、プッシュ通知の機能の実装は当面の間見送りとし、設定画面から削除する。
          // 以下はアプリ内の通知画面に関する設定のみ。
          SectionHeader('通知'),
          SwitchListTile(
            secondary: const Icon(Icons.layers_outlined),
            title: const Text('通知をまとめて表示'),
            subtitle: const Text('同じノートへのリアクション・リノートを1件にまとめる'),
            value: settings.groupNotifications,
            onChanged: (v) =>
                ref.read(settingsProvider.notifier).setGroupNotifications(v),
          ),

          // --- 操作 ---
          SectionHeader('操作'),
          SwitchListTile(
            secondary: const Icon(Icons.warning_amber_outlined),
            title: const Text('破壊的操作の前に確認する'),
            subtitle: const Text('ノート削除・リノート解除などで確認ダイアログを表示する'),
            value: settings.confirmDestructive,
            onChanged: (v) =>
                ref.read(settingsProvider.notifier).setConfirmDestructive(v),
          ),
          ListTile(
            leading: const Icon(Icons.repeat),
            title: const Text('デフォルトのリノート公開範囲'),
            subtitle: Text(
              AppConstants.renoteVisibilityLabels[settings.renoteVisibility] ??
                  settings.renoteVisibility,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showRenoteVisibilityPicker(context, ref, settings),
          ),

          // --- データ管理 ---
          SectionHeader('データ管理'),
          ListTile(
            leading: const Icon(Icons.upload_outlined),
            title: const Text('設定をエクスポート'),
            subtitle: const Text('設定内容をJSONファイルとして保存'),
            onTap: () => _exportSettings(context, ref, settings),
          ),
          ListTile(
            leading: const Icon(Icons.upload_outlined),
            title: const Text('設定をエクスポート（アクセストークンを含む）'),
            subtitle: const Text('アクセストークンを含む設定内容をJSONファイルとして保存'),
            onTap: () => _exportSettingsWithToken(context, ref, settings),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('設定をインポート'),
            subtitle: const Text('JSONファイルから設定を復元'),
            onTap: () => _importSettings(context, ref),
          ),

          // --- キャッシュ管理 ---
          SectionHeader('キャッシュ管理'),
          const _CacheManagementTile(),
        ],
      ),
    );
  }

  void _showRenoteVisibilityPicker(
    BuildContext context,
    WidgetRef ref,
    AppSettingsModel settings,
  ) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'デフォルトのリノート公開範囲',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            ...AppConstants.renoteVisibilityLabels.entries.map(
              (e) => ListTile(
                leading: Icon(_renoteVisibilityIcon(e.key)),
                title: Text(e.value),
                trailing: settings.renoteVisibility == e.key
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () {
                  ref
                      .read(settingsProvider.notifier)
                      .setRenoteVisibility(e.key);
                  Navigator.pop(ctx);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDataSaverModePicker(
    BuildContext context,
    WidgetRef ref,
    AppSettingsModel settings,
  ) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '通信量節約モード',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            ...DataSaverMode.values.map(
              (mode) => ListTile(
                leading: Icon(switch (mode) {
                  DataSaverMode.off => Icons.data_saver_off_outlined,
                  DataSaverMode.saving => Icons.data_saver_on_outlined,
                  DataSaverMode.superSaving => Icons.signal_cellular_alt_1_bar,
                }),
                title: Text(mode.label),
                subtitle: Text(mode.description),
                trailing: settings.dataSaverMode == mode
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () {
                  ref.read(settingsProvider.notifier).setDataSaverMode(mode);
                  Navigator.pop(ctx);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _renoteVisibilityIcon(String visibility) {
    return switch (visibility) {
      AppConstants.visibilityPublic => Icons.public,
      AppConstants.visibilityHome => Icons.home_outlined,
      AppConstants.visibilityFollowers => Icons.lock_outline,
      AppConstants.renoteVisibilitySameAsLastPost => Icons.history,
      _ => Icons.public,
    };
  }

  Future<void> _exportSettingsWithToken(
    BuildContext context,
    WidgetRef ref,
    AppSettingsModel settings,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('セキュリティに関する警告'),
        content: const Text(
          'この操作にはアクセストークンの書き出しが含まれます。\n\n'
          'アクセストークンが第三者に渡ると、あなたのアカウントが不正に操作される可能性があります。'
          '保存したファイルの取り扱いには十分に注意してください。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('同意してエクスポート'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;

    final timestamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-')
        .substring(0, 19);
    final defaultName = 'coerie_settings_with_tokens_$timestamp.json';

    final accounts = ref.read(accountProvider);

    // バージョン3フォーマット: globalSettings + accountSettings + accounts（トークン含む）
    final exportData = {
      'version': 3,
      'globalSettings': settings.toJson(),
      'accountSettings': buildAccountSettingsForExport(ref),
      'accounts': accounts.map((a) => a.toJson()).toList(),
    };
    final jsonStr = jsonEncode(exportData);
    final jsonBytes = Uint8List.fromList(utf8.encode(jsonStr));

    try {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: '設定のエクスポート先を選択',
        fileName: defaultName,
        mimeType: 'application/json',
        bytes: jsonBytes,
      );

      if (savedUri == null) return;

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('保存しました: ${Uri.decodeFull(savedUri.path)}'),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('エクスポートに失敗しました')));
      }
    }
  }

  Future<void> _exportSettings(
    BuildContext context,
    WidgetRef ref,
    AppSettingsModel settings,
  ) async {
    final timestamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-')
        .substring(0, 19);
    final defaultName = 'coerie_settings_$timestamp.json';

    // バージョン2フォーマット: globalSettings + accountSettings
    final exportData = {
      'version': 2,
      'globalSettings': settings.toJson(),
      'accountSettings': buildAccountSettingsForExport(ref),
    };
    final jsonStr = jsonEncode(exportData);
    final jsonBytes = Uint8List.fromList(utf8.encode(jsonStr));

    try {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: '設定のエクスポート先を選択',
        fileName: defaultName,
        mimeType: 'application/json',
        bytes: jsonBytes,
      );

      if (savedUri == null) return;

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('保存しました: ${Uri.decodeFull(savedUri.path)}'),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('エクスポートに失敗しました')));
      }
    }
  }

  Future<void> _importSettings(BuildContext context, WidgetRef ref) async {
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('ファイルを選択できませんでした')));
      }
      return;
    }

    if (picked == null) return;

    String jsonStr;
    try {
      jsonStr = utf8.decode(await picked.readAsBytes());
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('ファイルを読み込めませんでした')));
      }
      return;
    }

    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final version = decoded['version'] as int? ?? 1;

      if (version >= 2) {
        // バージョン2: globalSettings + accountSettings
        final globalJson =
            decoded['globalSettings'] as Map<String, dynamic>? ?? decoded;
        final imported = AppSettingsModel.fromJson(globalJson);
        await ref.read(settingsProvider.notifier).importSettings(imported);

        // バージョン3: アカウント情報（トークン含む）
        final accountsJson = version >= 3
            ? decoded['accounts'] as List<dynamic>?
            : null;
        final importedAccounts = (accountsJson ?? const [])
            .map((e) => AccountModel.fromJson(e as Map<String, dynamic>))
            .toList();

        await applyImportedAccountSettings(
          ref,
          decoded['accountSettings'] as Map<String, dynamic>? ?? {},
          fileAccounts: importedAccounts,
        );

        if (importedAccounts.isNotEmpty) {
          await ref
              .read(accountProvider.notifier)
              .importAccounts(importedAccounts);
        }
      } else {
        // バージョン1（旧フォーマット）: AppSettingsModelのみ
        final imported = AppSettingsModel.fromJson(decoded);
        await ref.read(settingsProvider.notifier).importSettings(imported);

        // 旧フォーマットのtabsを現在のアクティブアカウントに適用
        if (imported.tabs.isNotEmpty) {
          final accountId = ref.read(activeAccountProvider)?.id ?? '';
          if (accountId.isNotEmpty) {
            await ref
                .read(accountTabsProvider(accountId).notifier)
                .setTabs(imported.tabs);
          }
        }
      }

      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('設定をインポートしました')));
      }
    } on FormatException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('無効なJSONです: ${e.message}')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('インポートに失敗しました')));
      }
    }
  }
}

class _CacheManagementTile extends StatefulWidget {
  const _CacheManagementTile();

  @override
  State<_CacheManagementTile> createState() => _CacheManagementTileState();
}

class _CacheManagementTileState extends State<_CacheManagementTile> {
  int? _cacheBytes;
  bool _isLoading = false;
  bool _isClearing = false;

  @override
  void initState() {
    super.initState();
    _loadCacheSize();
  }

  Future<void> _loadCacheSize() async {
    setState(() => _isLoading = true);
    final size = await AppCacheManager.getCacheSize();
    if (mounted) {
      setState(() {
        _cacheBytes = size;
        _isLoading = false;
      });
    }
  }

  Future<void> _clearCache() async {
    setState(() => _isClearing = true);
    await AppCacheManager.clearAllCache();
    final size = await AppCacheManager.getCacheSize();
    if (!mounted) return;
    setState(() {
      _cacheBytes = size;
      _isClearing = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('キャッシュを削除しました')));
  }

  @override
  Widget build(BuildContext context) {
    final sizeText = _isLoading
        ? '計算中...'
        : _cacheBytes != null
        ? formatBytes(_cacheBytes!)
        : '不明';

    return ListTile(
      leading: const Icon(Icons.storage_outlined),
      title: const Text('画像キャッシュ'),
      subtitle: Text('現在のサイズ: $sizeText'),
      trailing: _isClearing
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : FilledButton.icon(
              onPressed: _cacheBytes == null || _cacheBytes! == 0
                  ? null
                  : _clearCache,
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('削除'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
              ),
            ),
    );
  }
}
