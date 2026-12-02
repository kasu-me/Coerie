import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../data/models/app_settings_model.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/account_tabs_provider.dart';
import '../../shared/utils/format_utils.dart';
import '../timeline/timeline_source.dart';

/// タイムマシンで選べる TL。
typedef TimelineOption = ({String type, String label});

/// タイムマシンで選べる TL の一覧。
///
/// 標準の4種は常に出す。リスト・アンテナ・チャンネルは数が多くなり得るうえ
/// 一覧取得の通信も要るため、ホームのタブに追加済みのものに限る
/// （普段見ている TL を遡る機能なので、それで足りる）。
List<TimelineOption> timeMachineTimelineOptions(List<TabConfigModel> tabs) {
  final options = <TimelineOption>[
    for (final type in const [
      AppConstants.tabTypeHome,
      AppConstants.tabTypeLocal,
      AppConstants.tabTypeSocial,
      AppConstants.tabTypeGlobal,
    ])
      (type: type, label: AppConstants.tabTypeLabels[type]!),
  ];
  for (final tab in tabs) {
    if (tab.type != AppConstants.tabTypeList &&
        tab.type != AppConstants.tabTypeAntenna &&
        tab.type != AppConstants.tabTypeChannel) {
      continue;
    }
    final type = timelineTypeOfTab(tab);
    if (options.any((o) => o.type == type)) continue;
    options.add((type: type, label: tab.label));
  }
  return options;
}

/// [type] の表示名。一覧に無い（タブから外された等）場合は種別名で代用する。
String timelineOptionLabel(List<TimelineOption> options, String type) {
  for (final o in options) {
    if (o.type == type) return o.label;
  }
  final kind = type.split(':').first;
  return AppConstants.tabTypeLabels[kind] ?? type;
}

/// 時刻指定ダイアログで選ばれた行き先。
typedef TimeMachineTarget = ({String timelineType, DateTime at});

/// 遡る TL と日時を選ばせる。キャンセルなら null。
Future<TimeMachineTarget?> showTimeMachineDialog(
  BuildContext context, {
  required String initialTimelineType,
  DateTime? initialAt,
}) => showDialog<TimeMachineTarget>(
  context: context,
  builder: (_) => _TimeMachineDialog(
    initialTimelineType: initialTimelineType,
    initialAt: initialAt,
  ),
);

class _TimeMachineDialog extends ConsumerStatefulWidget {
  final String initialTimelineType;
  final DateTime? initialAt;

  const _TimeMachineDialog({
    required this.initialTimelineType,
    required this.initialAt,
  });

  @override
  ConsumerState<_TimeMachineDialog> createState() => _TimeMachineDialogState();
}

class _TimeMachineDialogState extends ConsumerState<_TimeMachineDialog> {
  static const List<({String label, Duration ago})> _presets = [
    (label: '1時間前', ago: Duration(hours: 1)),
    (label: '6時間前', ago: Duration(hours: 6)),
    (label: '1日前', ago: Duration(days: 1)),
    (label: '3日前', ago: Duration(days: 3)),
    (label: '1週間前', ago: Duration(days: 7)),
    (label: '1ヶ月前', ago: Duration(days: 30)),
  ];

  late String _type = widget.initialTimelineType;

  /// 分単位に丸めた日時（端末のローカル時刻）。
  late DateTime _at = _truncateToMinute(
    widget.initialAt?.toLocal() ??
        DateTime.now().subtract(const Duration(hours: 1)),
  );

  static DateTime _truncateToMinute(DateTime d) =>
      DateTime(d.year, d.month, d.day, d.hour, d.minute);

  bool get _isFuture => _at.isAfter(DateTime.now());

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _at.isAfter(now) ? now : _at,
      // Misskey 自体の公開（2014年）より前に投稿は存在しない。
      firstDate: DateTime(2014),
      lastDate: now,
      helpText: '日付を選択',
    );
    if (date == null || !mounted) return;
    setState(() {
      _at = DateTime(date.year, date.month, date.day, _at.hour, _at.minute);
    });
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_at),
      helpText: '時刻を選択',
    );
    if (time == null || !mounted) return;
    setState(() {
      _at = DateTime(_at.year, _at.month, _at.day, time.hour, time.minute);
    });
  }

  @override
  Widget build(BuildContext context) {
    final accountId = ref.watch(activeAccountProvider)?.id ?? '';
    final tabs = accountId.isEmpty
        ? const <TabConfigModel>[]
        : ref.watch(accountTabsProvider(accountId));
    final options = timeMachineTimelineOptions(tabs);
    if (!options.any((o) => o.type == _type)) {
      options.add((type: _type, label: timelineOptionLabel(options, _type)));
    }
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      icon: const Icon(Icons.history),
      title: const Text('タイムマシン'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _type,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'タイムライン',
                prefixIcon: Icon(Icons.dynamic_feed_outlined),
              ),
              items: [
                for (final o in options)
                  DropdownMenuItem(
                    value: o.type,
                    child: Text(o.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _type = v);
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: Text(formatYmd(_at)),
                    onPressed: _pickDate,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.schedule, size: 18),
                    label: Text(formatHm(_at)),
                    onPressed: _pickTime,
                  ),
                ),
              ],
            ),
            if (_isFuture)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '未来の日時は指定できません',
                  style: TextStyle(color: colorScheme.error, fontSize: 12),
                ),
              ),
            const SizedBox(height: 16),
            Text('クイック選択', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final p in _presets)
                  ActionChip(
                    avatar: const Icon(Icons.history, size: 16),
                    label: Text(p.label),
                    onPressed: () => setState(
                      () => _at = _truncateToMinute(
                        DateTime.now().subtract(p.ago),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.history),
          label: const Text('移動'),
          onPressed: _isFuture
              ? null
              : () => Navigator.of(
                  context,
                ).pop<TimeMachineTarget>((timelineType: _type, at: _at)),
        ),
      ],
    );
  }
}
