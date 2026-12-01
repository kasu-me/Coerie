import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/router/misskey_link_resolver.dart';
import '../providers/account_provider.dart';
import '../providers/settings_provider.dart';

/// 本文中のリンクなど「ユーザーがタップしたURL」を開く。
///
/// アプリ内で表示できる Misskey のURLならアプリ内画面へ遷移し、
/// それ以外は外部ブラウザで開く。「ブラウザで開く」のように外部で開くことを
/// 明示的に選ぶ操作には使わないこと。
Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;

  final container = ProviderScope.containerOf(context, listen: false);
  final inAppEnabled = container.read(settingsProvider).openLocalLinksInApp;
  final localHost = inAppEnabled
      ? container.read(activeAccountProvider)?.host
      : null;

  final link = resolveMisskeyLink(uri, localHost: localHost);
  if (link != null && _hasRoute(context, link)) {
    context.push(link.location);
    return;
  }

  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// [link] の遷移先となるルートがアプリに実装済みか。
///
/// 未実装画面の予約パスは、対応する GoRoute が追加されるまで false になり
/// ブラウザにフォールバックする。
bool _hasRoute(BuildContext context, AppLink link) {
  final router = GoRouter.maybeOf(context);
  if (router == null) return false;
  final match = router.configuration.findMatch(Uri.parse(link.location));
  return !match.isError && match.fullPath == link.routeTemplate;
}
