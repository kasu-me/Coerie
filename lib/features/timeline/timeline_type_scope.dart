import 'package:flutter/widgets.dart';

/// 配下のノートがどのタイムライン（種別キー）に表示されているかを伝える。
///
/// ノートメニューの「前後のタイムライン」で、見ていた TL と同じ種別を
/// 開くために使う。NoteCard は TL 以外（プロフィール・検索・クリップ等）でも
/// 使われ、引数で受け渡すと経由する全画面に手を入れることになるため、
/// TL を描画する画面だけがこれで包む。
class TimelineTypeScope extends InheritedWidget {
  final String timelineType;

  const TimelineTypeScope({
    super.key,
    required this.timelineType,
    required super.child,
  });

  /// 配下が TL でなければ null。
  static String? maybeOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<TimelineTypeScope>()
      ?.timelineType;

  @override
  bool updateShouldNotify(TimelineTypeScope oldWidget) =>
      timelineType != oldWidget.timelineType;
}
