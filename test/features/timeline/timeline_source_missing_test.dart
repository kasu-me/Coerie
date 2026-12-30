import 'package:coerie/core/streaming/streaming_service.dart';
import 'package:coerie/data/models/account_model.dart';
import 'package:coerie/data/models/antenna_model.dart';
import 'package:coerie/data/models/channel_model.dart';
import 'package:coerie/data/models/muted_word_model.dart';
import 'package:coerie/data/models/note_model.dart';
import 'package:coerie/data/models/user_list_model.dart';
import 'package:coerie/data/remote/misskey_api.dart';
import 'package:coerie/features/timeline/timeline_screen.dart';
import 'package:coerie/shared/providers/account_provider.dart';
import 'package:coerie/shared/providers/misskey_api_provider.dart';
import 'package:coerie/shared/providers/shared_preferences_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _options = RequestOptions(path: 'channels/show');

DioException _timeout() => DioException(
  requestOptions: _options,
  type: DioExceptionType.connectionTimeout,
);

DioException _response(int status, Object? data) => DioException(
  requestOptions: _options,
  type: DioExceptionType.badResponse,
  response: Response(requestOptions: _options, statusCode: status, data: data),
);

DioException _noSuchChannel() => _response(400, <String, dynamic>{
  'error': <String, dynamic>{'code': 'NO_SUCH_CHANNEL'},
});

/// 各エラーが null なら成功する。リスト・アンテナの成功時は空（＝削除済み）を返す。
class _FakeApi extends MisskeyApi {
  _FakeApi({this.timelineError, this.sourceError})
    : super(host: 'example.com', token: 't');

  Object? timelineError;
  Object? sourceError;
  int sourceChecks = 0;

  @override
  Future<List<NoteModel>> getTimeline({
    required String endpoint,
    int limit = 20,
    String? sinceId,
    int? untilDate,
    int? sinceDate,
    String? untilId,
    Map<String, dynamic> extraParams = const {},
  }) async {
    if (timelineError != null) throw timelineError!;
    return const [];
  }

  void _check() {
    sourceChecks++;
    if (sourceError != null) throw sourceError!;
  }

  @override
  Future<ChannelModel> getChannel(String channelId) async {
    _check();
    return ChannelModel(id: channelId, name: 'channel');
  }

  @override
  Future<List<UserListModel>> getLists() async {
    _check();
    return const [];
  }

  @override
  Future<List<AntennaModel>> getAntennas() async {
    _check();
    return const [];
  }

  @override
  Future<WordMuteSettings> getWordMuteSettings() async =>
      WordMuteSettings.empty;
}

/// Hive を開かずに、アカウント一覧が空の状態を作る。
class _FakeAccountNotifier extends StateNotifier<List<AccountModel>>
    implements AccountNotifier {
  _FakeAccountNotifier() : super(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> pumpTimeline(
    WidgetTester tester,
    _FakeApi api, {
    String type = 'channel:ch',
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          accountProvider.overrideWith((ref) => _FakeAccountNotifier()),
          activeAccountProvider.overrideWithValue(null),
          misskeyApiProvider.overrideWithValue(api),
          streamingServiceProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          home: Scaffold(body: TimelineScreen(timelineType: type)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> reload(WidgetTester tester) async {
    await tester.tap(find.text('再読み込み'));
    await tester.pumpAndSettle();
  }

  final failures = <String, DioException Function()>{
    'タイムアウト': _timeout,
    'サーバーエラー': () => _response(502, '<html></html>'),
    'レート制限': () => _response(429, <String, dynamic>{
      'error': <String, dynamic>{'code': 'RATE_LIMIT_EXCEEDED'},
    }),
  };
  for (final MapEntry(key: name, value: error) in failures.entries) {
    testWidgets('$nameではチャンネルを削除扱いにしない', (tester) async {
      final api = _FakeApi(timelineError: error(), sourceError: error());
      await pumpTimeline(tester, api);

      expect(api.sourceChecks, 1);
      expect(find.textContaining('削除されました'), findsNothing);
      expect(find.text('再読み込み'), findsOneWidget);
    });
  }

  testWidgets('存在確認だけが失敗しても取得済みのタイムラインを隠さない', (tester) async {
    await pumpTimeline(tester, _FakeApi(sourceError: _timeout()));

    expect(find.textContaining('削除されました'), findsNothing);
    expect(find.text('投稿がありません'), findsOneWidget);
  });

  testWidgets('NO_SUCH_CHANNEL なら削除扱いにする', (tester) async {
    await pumpTimeline(
      tester,
      _FakeApi(timelineError: _noSuchChannel(), sourceError: _noSuchChannel()),
    );

    expect(find.text('チャンネル は削除されました'), findsOneWidget);
    expect(find.text('ホームから削除'), findsOneWidget);
  });

  testWidgets('通信が回復すれば再読み込みでタイムラインに復帰する', (tester) async {
    final api = _FakeApi(timelineError: _timeout(), sourceError: _timeout());
    await pumpTimeline(tester, api);

    api
      ..timelineError = null
      ..sourceError = null;
    await reload(tester);

    expect(find.text('投稿がありません'), findsOneWidget);
    expect(api.sourceChecks, 2);
  });

  for (final (type, label) in [
    ('channel:ch', 'チャンネル'),
    ('list:li', 'リスト'),
    ('antenna:an', 'アンテナ'),
  ]) {
    testWidgets('$labelの確認に失敗しても、次の取得時に確認し直して削除を検出する', (tester) async {
      final api = _FakeApi(timelineError: _timeout(), sourceError: _timeout());
      await pumpTimeline(tester, api, type: type);
      expect(find.textContaining('削除されました'), findsNothing);

      api.sourceError = type.startsWith('channel:') ? _noSuchChannel() : null;
      await reload(tester);

      expect(find.text('$label は削除されました'), findsOneWidget);
      expect(api.sourceChecks, 2);
    });
  }
}
