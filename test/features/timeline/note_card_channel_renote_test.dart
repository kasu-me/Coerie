import 'package:coerie/core/streaming/streaming_service.dart';
import 'package:coerie/data/models/account_model.dart';
import 'package:coerie/data/models/channel_model.dart';
import 'package:coerie/data/models/custom_emoji_model.dart';
import 'package:coerie/data/models/note_model.dart';
import 'package:coerie/data/models/user_model.dart';
import 'package:coerie/data/remote/misskey_api.dart';
import 'package:coerie/features/timeline/widgets/note_card.dart';
import 'package:coerie/shared/providers/account_provider.dart';
import 'package:coerie/shared/providers/custom_emoji_provider.dart';
import 'package:coerie/shared/providers/misskey_api_provider.dart';
import 'package:coerie/shared/providers/settings_provider.dart';
import 'package:coerie/shared/providers/shared_preferences_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

NoteModel _note({ChannelModel? channel}) => NoteModel(
  id: 'note',
  createdAt: DateTime(2026),
  user: const UserModel(
    id: 'author',
    name: 'author',
    username: 'author',
    host: '',
  ),
  text: 'text',
  visibility: 'public',
  // 未知だとメニューを開くときに notes/state を取りに行くため、確定させておく。
  isFavorited: false,
  channel: channel,
);

class _FakeApi extends MisskeyApi {
  _FakeApi() : super(host: 'example.com', token: 't');

  final List<({String noteId, String visibility, String? channelId})> renotes =
      [];

  @override
  Future<NoteModel> renote(
    String noteId, {
    String visibility = 'public',
    String? channelId,
  }) async {
    renotes.add((noteId: noteId, visibility: visibility, channelId: channelId));
    return _note();
  }
}

/// Hive を開かずに、アカウント一覧が空の状態を作る。
class _FakeAccountNotifier extends StateNotifier<List<AccountModel>>
    implements AccountNotifier {
  _FakeAccountNotifier() : super(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const openChannel = ChannelModel(id: 'ch', name: 'channel');
  const closedChannel = ChannelModel(
    id: 'ch',
    name: 'channel',
    allowRenoteToExternal: false,
  );

  late _FakeApi api;
  late ProviderContainer container;
  Map<String, dynamic>? composeExtra;

  Future<void> pumpCard(WidgetTester tester, {ChannelModel? channel}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    api = _FakeApi();
    composeExtra = null;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(
              child: NoteCard(note: _note(channel: channel)),
            ),
          ),
        ),
        GoRoute(
          path: '/compose',
          builder: (_, state) {
            composeExtra = state.extra as Map<String, dynamic>?;
            return const Scaffold(body: Text('compose'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          accountProvider.overrideWith((ref) => _FakeAccountNotifier()),
          activeAccountProvider.overrideWithValue(
            AccountModel(
              id: 'account',
              host: 'example.com',
              token: 't',
              userId: 'me',
              username: 'me',
              name: 'me',
              isActive: true,
            ),
          ),
          misskeyApiProvider.overrideWithValue(api),
          streamingServiceProvider.overrideWithValue(null),
          customEmojisProvider.overrideWith(
            (ref) async => const <CustomEmojiModel>[],
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    container = ProviderScope.containerOf(
      tester.element(find.byType(NoteCard)),
    );
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
  }

  Future<void> openRenoteDialog(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.repeat));
    await tester.pumpAndSettle();
  }

  Future<void> submitRenote(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'リノート'));
    await tester.pumpAndSettle();
  }

  group('引用メニュー', () {
    testWidgets('チャンネル内で引用すると投稿画面にチャンネルが渡る', (tester) async {
      await pumpCard(tester, channel: openChannel);
      await openMenu(tester);
      await tester.tap(find.text('チャンネル内で引用'));
      await tester.pumpAndSettle();

      expect(composeExtra?['renoteId'], 'note');
      expect(composeExtra?['channelId'], 'ch');
    });

    testWidgets('引用してリノートはチャンネル外への引用になる', (tester) async {
      await pumpCard(tester, channel: openChannel);
      await openMenu(tester);
      await tester.tap(find.text('引用してリノート'));
      await tester.pumpAndSettle();

      expect(composeExtra?['renoteId'], 'note');
      expect(composeExtra?['channelId'], isNull);
    });

    testWidgets('外部リノート禁止のチャンネルではチャンネル内だけ引用できる', (tester) async {
      await pumpCard(tester, channel: closedChannel);
      await openMenu(tester);

      expect(find.text('チャンネル内で引用'), findsOneWidget);
      expect(find.text('引用してリノート'), findsNothing);
    });

    testWidgets('チャンネル以外のノートにはチャンネル内の引用を出さない', (tester) async {
      await pumpCard(tester);
      await openMenu(tester);

      expect(find.text('チャンネル内で引用'), findsNothing);
      expect(find.text('引用してリノート'), findsOneWidget);
    });
  });

  group('リノート', () {
    testWidgets('チャンネルのノートは既定でチャンネル内にリノートする', (tester) async {
      await pumpCard(tester, channel: openChannel);
      await openRenoteDialog(tester);
      await submitRenote(tester);

      expect(api.renotes.single, (
        noteId: 'note',
        visibility: 'public',
        channelId: 'ch',
      ));
    });

    testWidgets('チャンネル外を選ぶと選んだ公開範囲でリノートする', (tester) async {
      await pumpCard(tester, channel: openChannel);
      await openRenoteDialog(tester);
      await tester.tap(find.text('チャンネル外'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ホーム'));
      await tester.pumpAndSettle();
      await submitRenote(tester);

      expect(api.renotes.single, (
        noteId: 'note',
        visibility: 'home',
        channelId: null,
      ));
    });

    testWidgets('外部リノート禁止のチャンネルではチャンネル外を選べない', (tester) async {
      await pumpCard(tester, channel: closedChannel);
      await openRenoteDialog(tester);
      await tester.tap(find.text('チャンネル外'));
      await tester.pumpAndSettle();
      await submitRenote(tester);

      expect(api.renotes.single.channelId, 'ch');
    });

    testWidgets('確認を省く設定でもチャンネル内にリノートする', (tester) async {
      await pumpCard(tester, channel: closedChannel);
      container.read(settingsProvider.notifier).setConfirmDestructive(false);
      await openRenoteDialog(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(api.renotes.single.channelId, 'ch');
    });

    testWidgets('チャンネル以外のノートにはリノート先の選択を出さない', (tester) async {
      await pumpCard(tester);
      await openRenoteDialog(tester);
      expect(find.text('リノート先'), findsNothing);
      await submitRenote(tester);

      expect(api.renotes.single.channelId, isNull);
    });
  });
}
