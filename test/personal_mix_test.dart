import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/models/listening_history.dart';
import 'package:kazu_music/models/personal_mix.dart';
import 'package:kazu_music/widgets/mix_cover.dart';

void main() {
  final now = DateTime(2026, 12, 20, 9);
  AudioTrack song(String id, String artist) => AudioTrack(
    id: id,
    filePath: id,
    title: id,
    artist: artist,
    album: 'Album',
    durationMs: 90000,
    format: 'mp3',
    fileSizeBytes: 200,
    folderPath: 'music',
    dateAdded: now,
  );
  final tracks = [song('a', 'One'), song('b', 'Two'), song('c', 'One')];
  PlayEvent play(String id, int days, int hour) => PlayEvent(
    trackId: id,
    title: id,
    artist: '',
    album: '',
    durationMs: 90000,
    listenedMs: 80000,
    playedAt: DateTime(2026, 12, 20 - days, hour),
  );
  test('mixes filter missing files and rank listens by period', () {
    final events = [
      play('a', 1, 9),
      play('a', 2, 9),
      play('b', 1, 19),
      play('c', 40, 14),
      play('gone', 1, 9),
    ];
    final mixes = personalMixes(tracks, events, now);
    expect(mixes.first.ids, ['a', 'b']);
    expect(mixes[1].ids, ['a']);
    expect(mixes[2].ids, ['c']);
    expect(mixes.map((m) => m.title), [
      'On Repeat',
      'Morning Mix',
      'Rediscover',
    ]);
    expect(personalMixes(tracks, events, DateTime(2026, 12, 20, 19))[1].ids, [
      'b',
    ]);
  });
  test('empty history and missing files never populate mixes', () {
    for (final events in [
      <PlayEvent>[],
      [play('deleted', 1, 9)],
    ]) {
      final mixes = personalMixes(tracks, events, now);
      expect(mixes.length, 3);
      expect(mixes.every((m) => m.ids.isEmpty), isTrue);
    }
    final partial = personalMixes(tracks, [play('a', 1, 19)], now);
    expect(partial.first.ids, ['a']);
    expect(partial[1].ids, isEmpty);
    expect(partial.last.ids, isEmpty);
  });
  testWidgets('history mixes are stable, bounded and render all covers', (
    tester,
  ) async {
    final library = List.generate(60, (i) => song('$i', 'Band'));
    for (final hour in [5, 12, 17, 22]) {
      final date = DateTime(2026, 12, 20, hour);
      final events = [
        for (final t in library)
          play(t.id, int.parse(t.id) < 30 ? 1 : 40, hour),
      ];
      final mixes = personalMixes(library, events, date);
      expect(mixes.length, 3);
      for (final m in mixes) {
        expect(m.ids.toSet().length, 30);
        expect(m.ids, personalMixes(library, events, date)[m.kind.index].ids);
        for (final side in [144.0, 300.0]) {
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(),
              child: Center(child: MixCover(m, side)),
            ),
          );
          expect(tester.getSize(find.byType(MixCover)), Size.square(side));
          expect(tester.binding.transientCallbackCount, 0);
        }
        expect(tester.takeException(), isNull);
      }
    }
  });
}
