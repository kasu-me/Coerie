import 'package:coerie/shared/providers/shared_preferences_provider.dart';
import 'package:coerie/shared/widgets/reaction_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('読み込み中は親の幅に広がらず正方形の枠に収まる', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: Row(
                  children: [
                    // リアクションチップと同じく、幅の上限だけが渡る配置
                    Flexible(
                      child: ReactionImage(
                        imageUrl: 'https://example.com/emoji.png',
                        size: 18,
                        fallback: Text('emoji'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(ReactionImage)), const Size(18, 18));
  });
}
