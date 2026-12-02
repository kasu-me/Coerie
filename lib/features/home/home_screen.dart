import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_constants.dart';
import '../../core/streaming/streaming_service.dart';
import '../../data/models/app_settings_model.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/account_tabs_provider.dart';
import '../../shared/providers/notifications_badge_provider.dart';
import '../../shared/providers/notifications_tab_visibility_provider.dart';
import 'widgets/home_app_bar.dart';
import 'widgets/home_drawer.dart';
import '../timeline/timeline_screen.dart';
import '../timeline/timeline_provider.dart';
import '../timeline/timeline_source.dart';
import '../time_machine/time_machine_dialog.dart';
import '../time_machine/time_machine_screen.dart';
import '../notifications/notification_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with TickerProviderStateMixin {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  TabController? _tabController;
  int _tabCount = 0;
  int? _lastTabIndex;
  // dispose 時は context から辿れないため、バナーを閉じる用に保持しておく
  ScaffoldMessengerState? _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
    final accountId = ref.read(activeAccountProvider)?.id ?? '';
    final tabs = ref.read(accountTabsProvider(accountId));
    _syncTabController(tabs.length);
  }

  void _syncTabController(int newCount) {
    if (newCount != _tabCount) {
      final prevIndex = _tabController?.index ?? 0;
      _tabController?.dispose();
      _tabCount = newCount;
      if (newCount > 0) {
        _tabController = TabController(
          length: newCount,
          vsync: this,
          // 前のインデックスが範囲外の場合は0に戻す
          initialIndex: prevIndex < newCount ? prevIndex : 0,
        );
        _lastTabIndex = _tabController?.index;
        _tabController?.addListener(() {
          // Wait until animation settled
          if (_tabController == null) return;
          if (_tabController!.indexIsChanging) return;
          final idx = _tabController!.index;
          if (_lastTabIndex == idx) return;
          _lastTabIndex = idx;
          _handleTabChanged(idx);
        });
        // 初期表示時の可視フラグ設定
        final accountId = ref.read(activeAccountProvider)?.id ?? '';
        final tabs = ref.read(accountTabsProvider(accountId));
        final currentIdx = _tabController!.index;
        final isNotificationsTab =
            currentIdx >= 0 &&
            currentIdx < tabs.length &&
            tabs[currentIdx].type == AppConstants.tabTypeNotifications;
        ref.read(notificationsTabVisibilityProvider(accountId).notifier).state =
            isNotificationsTab;
      } else {
        _tabController = null;
      }
    }
  }

  void _handleTabChanged(int newIndex) {
    final accountId = ref.read(activeAccountProvider)?.id ?? '';
    final tabs = ref.read(accountTabsProvider(accountId));
    if (newIndex < 0 || newIndex >= tabs.length) return;
    final tab = tabs[newIndex];
    // 通知タブの表示状態を更新する
    final isNotifications = tab.type == AppConstants.tabTypeNotifications;
    ref.read(notificationsTabVisibilityProvider(accountId).notifier).state =
        isNotifications;
  }

  @override
  Widget build(BuildContext context) {
    // テーマ・フォントサイズの変更は app.dart の MaterialApp が
    // settingsProvider を watch して配下ごと再構築するため、ここでは購読しない。
    final accountId = ref.watch(activeAccountProvider)?.id ?? '';
    final tabs = ref.watch(accountTabsProvider(accountId));

    // タブ数変化を同フレームで即座に同期する（次フレームへの遅延を避ける）
    if (tabs.length != _tabCount) {
      _syncTabController(tabs.length);
    }
    // リアルタイム更新を OFF にした等で接続先が差し替わると、新しい
    // サービスは初回接続成功時に connected を流さないため、旧サービスの
    // serverDown バナーが閉じられずに残ってしまう。差し替え時点で閉じる。
    ref.listen<StreamingService?>(streamingServiceProvider, (prev, next) {
      if (prev != next) {
        ScaffoldMessenger.of(context).hideCurrentMaterialBanner();
      }
    });
    // WebSocket 接続状態を監視：サーバーダウン時にバナー表示
    ref.listen<AsyncValue<StreamingStatus>>(streamingStatusProvider, (
      prev,
      next,
    ) {
      next.whenData((status) {
        final messenger = ScaffoldMessenger.of(context);
        if (status == StreamingStatus.serverDown) {
          messenger.hideCurrentMaterialBanner();
          messenger.showMaterialBanner(
            MaterialBanner(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              content: const Text('サーバーに接続できません。リアルタイム更新が停止しています。'),
              leading: const Icon(Icons.wifi_off, color: Colors.white),
              backgroundColor: Theme.of(context).colorScheme.error,
              contentTextStyle: TextStyle(
                color: Theme.of(context).colorScheme.onError,
              ),
              actions: [
                TextButton(
                  onPressed: () async {
                    ref.read(streamingServiceProvider)?.retryConnect();
                    final account = ref.read(activeAccountProvider);
                    if (account != null) {
                      try {
                        await ref
                            .read(
                              notificationsBadgeProvider(account.id).notifier,
                            )
                            .refreshFromApi();
                      } catch (_) {}
                    }
                  },
                  child: Text(
                    '再接続',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onError,
                    ),
                  ),
                ),
              ],
            ),
          );
        } else if (status == StreamingStatus.reconnecting) {
          // 再接続中はバナーを一旦閉じる（二重表示防止）
          messenger.hideCurrentMaterialBanner();
        } else if (status == StreamingStatus.connected) {
          // 再接続に成功したらバナーを閉じる
          messenger.hideCurrentMaterialBanner();
        }
      });
    });
    return Scaffold(
      key: _scaffoldKey,
      appBar: HomeAppBar(scaffoldKey: _scaffoldKey),
      drawer: HomeDrawer(onOpenTimeMachine: _openTimeMachine),
      body: tabs.isEmpty
          ? _EmptyTabsView()
          : Column(
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    // 1タブあたり最低72dpを目安に、画面幅に収まるか判定
                    const kMinTabWidth = 72.0;
                    final needsScroll =
                        tabs.length * kMinTabWidth > constraints.maxWidth;
                    return TabBar(
                      controller: _tabController,
                      isScrollable: needsScroll,
                      tabAlignment: needsScroll
                          ? TabAlignment.start
                          : TabAlignment.fill,
                      tabs: tabs.map((t) {
                        if (t.type == AppConstants.tabTypeNotifications) {
                          final unread = ref.watch(
                            notificationsBadgeProvider(accountId),
                          );
                          return unread > 0
                              ? Tab(
                                  child: Badge(
                                    label: Text('$unread'),
                                    child: Text(t.label),
                                  ),
                                )
                              : Tab(text: t.label);
                        }
                        return Tab(text: t.label);
                      }).toList(),
                    );
                  },
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    physics: const ClampingScrollPhysics(),
                    children: tabs
                        .map(
                          (t) => t.type == AppConstants.tabTypeNotifications
                              ? const NotificationScreen(embedded: true)
                              : TimelineScreen(
                                  // アカウントIDをKeyに含めることで、アカウント切り替え時に
                                  // ウィジェットを強制的に再作成して古いデータを即座にクリアする
                                  key: ValueKey(
                                    '$accountId:${_timelineKey(t)}',
                                  ),
                                  timelineType: _timelineKey(t),
                                ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          String? channelId;
          if (_tabController != null) {
            final idx = _tabController!.index;
            if (idx >= 0 && idx < tabs.length) {
              final tab = tabs[idx];
              if (tab.type == AppConstants.tabTypeChannel &&
                  tab.sourceId != null) {
                channelId = tab.sourceId;
              }
            }
          }

          if (channelId != null) {
            await context.push('/compose', extra: {'channelId': channelId});
          } else {
            await context.push('/compose');
          }

          // 投稿後にタイムラインを全タブでリフレッシュ
          if (mounted) {
            final currentAccountId = ref.read(activeAccountProvider)?.id ?? '';
            for (final tab in ref.read(accountTabsProvider(currentAccountId))) {
              if (tab.type != AppConstants.tabTypeNotifications) {
                ref
                    .read(timelineProvider(_timelineKey(tab)).notifier)
                    .refresh();
              }
            }
          }
        },
        child: const Icon(Icons.create),
      ),
    );
  }

  String _timelineKey(TabConfigModel tab) => timelineTypeOfTab(tab);

  /// タイムマシンの時刻指定ダイアログを開く。TL の初期値は表示中のタブ
  /// （通知タブ・タブ無しならホームTL）。
  Future<void> _openTimeMachine() async {
    final accountId = ref.read(activeAccountProvider)?.id ?? '';
    final tabs = ref.read(accountTabsProvider(accountId));
    final idx = _tabController?.index ?? -1;
    final current = idx >= 0 && idx < tabs.length ? tabs[idx] : null;
    final initialType =
        current == null || current.type == AppConstants.tabTypeNotifications
        ? AppConstants.tabTypeHome
        : _timelineKey(current);

    final target = await showTimeMachineDialog(
      context,
      initialTimelineType: initialType,
    );
    if (target == null || !mounted) return;
    context.push(
      timeMachineLocation(timelineType: target.timelineType, at: target.at),
    );
  }

  @override
  void dispose() {
    // アカウント切り替えでは routerProvider ごと作り直され、この画面は破棄される。
    // バナーはアプリ共通の ScaffoldMessenger に残り続けるうえ、「再接続」ボタンは
    // 破棄済みの ref を握っていて押しても何も起きないため、ここで閉じておく。
    // 破棄処理中はツリーがロックされており、アクセシビリティ設定次第で
    // hideCurrentMaterialBanner が同期的に setState するので次フレームへ逃がす。
    final messenger = _messenger;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (messenger != null && messenger.mounted) {
        messenger.hideCurrentMaterialBanner();
      }
    });
    _tabController?.dispose();
    super.dispose();
  }
}

class _EmptyTabsView extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.tab_unselected,
            size: 64,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          const SizedBox(height: 16),
          Text('タブが追加されていません', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text('設定からタブを追加してください', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () => context.push('/settings/tabs'),
            icon: const Icon(Icons.add),
            label: const Text('タブを追加'),
          ),
        ],
      ),
    );
  }
}
