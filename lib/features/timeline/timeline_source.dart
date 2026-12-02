/// タイムライン種別キー（`home` / `list:<id>` など）から取得先を決める関数群。
///
/// ホームのタブ（TimelineNotifier）とタイムマシンが同じ種別キーで同じ TL を
/// 取得するため、エンドポイントやタブ設定（リプライ・リノート表示など）の
/// 解釈を食い違わせないようにここへまとめている。
library;

import '../../core/constants/app_constants.dart';
import '../../data/models/app_settings_model.dart';

String timelineEndpoint(String type) {
  if (type.startsWith('list:')) return 'notes/user-list-timeline';
  if (type.startsWith('antenna:')) return 'antennas/notes';
  if (type.startsWith('channel:')) return 'channels/timeline';
  return switch (type) {
    AppConstants.tabTypeHome => 'notes/timeline',
    AppConstants.tabTypeLocal => 'notes/local-timeline',
    AppConstants.tabTypeSocial => 'notes/hybrid-timeline',
    AppConstants.tabTypeGlobal => 'notes/global-timeline',
    _ => 'notes/timeline',
  };
}

/// [type] の取得に必要な追加パラメータ。[tab] はその種別に対応するタブ設定
/// （ホームのタブに無い種別なら null で、サーバー既定の表示条件になる）。
Map<String, dynamic> timelineExtraParams(String type, TabConfigModel? tab) {
  final params = <String, dynamic>{};

  if (type.startsWith('list:')) {
    params['listId'] = type.substring(5);
  } else if (type.startsWith('antenna:')) {
    return {'antennaId': type.substring(8)};
  } else if (type.startsWith('channel:')) {
    return {'channelId': type.substring(8)};
  }

  // withReplies: ローカルTL・ソーシャルTLのみ対応
  if (type == AppConstants.tabTypeLocal || type == AppConstants.tabTypeSocial) {
    if (tab?.withReplies != null) {
      params['withReplies'] = tab!.withReplies;
    }
  }

  // withRenotes / withFiles: ホーム/ローカル/ソーシャル/グローバル/リストTLに対応
  if (type == AppConstants.tabTypeHome ||
      type == AppConstants.tabTypeLocal ||
      type == AppConstants.tabTypeSocial ||
      type == AppConstants.tabTypeGlobal ||
      type.startsWith('list:')) {
    if (tab?.withRenotes != null) {
      params['withRenotes'] = tab!.withRenotes;
    }
    if (tab?.withFiles != null) {
      params['withFiles'] = tab!.withFiles;
    }
  }

  return params;
}

/// タブ設定から [type] に対応するものを探す。
TabConfigModel? findTabConfig(List<TabConfigModel> tabs, String type) {
  for (final tab in tabs) {
    if (type.startsWith('list:') && tab.type == AppConstants.tabTypeList) {
      if (tab.sourceId == type.substring(5)) return tab;
    } else if (type.startsWith('antenna:') &&
        tab.type == AppConstants.tabTypeAntenna) {
      if (tab.sourceId == type.substring(8)) return tab;
    } else if (type.startsWith('channel:') &&
        tab.type == AppConstants.tabTypeChannel) {
      if (tab.sourceId == type.substring(8)) return tab;
    } else if (tab.type == type) {
      return tab;
    }
  }
  return null;
}

/// ホームのタブ設定からタイムライン種別キーを作る。
///
/// リスト/アンテナ/チャンネルタブは "list:id" / "antenna:id" / "channel:id" 形式。
String timelineTypeOfTab(TabConfigModel tab) {
  if ((tab.type == AppConstants.tabTypeList ||
          tab.type == AppConstants.tabTypeAntenna ||
          tab.type == AppConstants.tabTypeChannel) &&
      tab.sourceId != null) {
    return '${tab.type}:${tab.sourceId}';
  }
  return tab.type;
}
