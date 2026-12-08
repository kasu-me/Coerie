import 'package:coerie/data/models/custom_emoji_model.dart';
import 'package:coerie/shared/utils/emoji_utils.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _names(List<CustomEmojiModel> list) =>
    list.map((e) => e.name).toList();

void main() {
  group('searchCustomEmojis', () {
    test('前方一致が部分一致より先に来る', () {
      const emojis = [
        CustomEmojiModel(name: 'ab'),
        CustomEmojiModel(name: 'bb'),
      ];
      expect(_names(searchCustomEmojis(emojis, 'a')), ['ab']);
      expect(_names(searchCustomEmojis(emojis, 'b')), ['bb', 'ab']);
    });

    test('名前前方一致 → 別名前方一致 → 名前部分一致 → 別名部分一致の順', () {
      const emojis = [
        CustomEmojiModel(name: 'zz', aliases: ['xcat']), // 別名部分一致
        CustomEmojiModel(name: 'xcat'), // 名前部分一致
        CustomEmojiModel(name: 'yy', aliases: ['catx']), // 別名前方一致
        CustomEmojiModel(name: 'catx'), // 名前前方一致
        CustomEmojiModel(name: 'dog'), // 不一致
      ];
      expect(_names(searchCustomEmojis(emojis, 'cat')), [
        'catx',
        'yy',
        'xcat',
        'zz',
      ]);
    });

    test('同じ順位の中では元の並びを保つ', () {
      const emojis = [
        CustomEmojiModel(name: 'b_3'),
        CustomEmojiModel(name: 'b_1'),
        CustomEmojiModel(name: 'xb'),
        CustomEmojiModel(name: 'b_2'),
      ];
      expect(_names(searchCustomEmojis(emojis, 'b')), [
        'b_3',
        'b_1',
        'b_2',
        'xb',
      ]);
    });

    test('大文字・小文字を区別しない', () {
      const emojis = [
        CustomEmojiModel(name: 'xCat'),
        CustomEmojiModel(name: 'CatFace'),
      ];
      expect(_names(searchCustomEmojis(emojis, 'CAT')), ['CatFace', 'xCat']);
    });

    test('matchAliases: false では別名を見ない', () {
      const emojis = [
        CustomEmojiModel(name: 'yy', aliases: ['cat']),
        CustomEmojiModel(name: 'cat'),
      ];
      expect(
        _names(searchCustomEmojis(emojis, 'cat', matchAliases: false)),
        ['cat'],
      );
    });
  });
}
