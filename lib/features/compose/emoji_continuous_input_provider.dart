import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../shared/providers/shared_preferences_provider.dart';

/// 絵文字ピッカーの連続入力モード（選んでもシートを閉じない）のオン/オフ。
/// 次にピッカーを開いたときも前回の状態を引き継ぐため永続化する。
final emojiContinuousInputProvider =
    StateNotifierProvider<EmojiContinuousInputNotifier, bool>(
      (ref) =>
          EmojiContinuousInputNotifier(ref.read(sharedPreferencesProvider)),
    );

class EmojiContinuousInputNotifier extends StateNotifier<bool> {
  final SharedPreferences _prefs;

  EmojiContinuousInputNotifier(this._prefs)
    : super(_prefs.getBool(AppConstants.emojiContinuousInputKey) ?? false);

  Future<void> set(bool value) async {
    state = value;
    await _prefs.setBool(AppConstants.emojiContinuousInputKey, value);
  }
}
