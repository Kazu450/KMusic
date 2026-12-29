import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/widgets/confirm_removal.dart';

void main() {
  testWidgets('only explicit confirmation permits removal', (tester) async {
    final answers = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                answers.add(
                  await confirmRemoval(
                    context,
                    'Clear cache?',
                    'Downloads will be removed.',
                    'Clear',
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    for (final action in ['Cancel', 'Back', 'Clear']) {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (action == 'Back') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text(action));
      }
      await tester.pumpAndSettle();
    }
    expect(answers, [false, false, true]);
  });
}
