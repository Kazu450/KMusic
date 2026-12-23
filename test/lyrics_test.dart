import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/services/lyrics_service.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('LyricsService parsers', () {
    test('long start-only gaps are inferred conservatively', () {
      final doc = LyricsService.parseLrc('''
[00:01]One line
[00:03]Another line
[00:20]Vocals return
''')!;
      expect(
        doc.instrumentalGaps(),
        [(
          start: const Duration(seconds: 10),
          end: const Duration(seconds: 20),
          beforeLine: 2,
        )],
      );
      expect(
        LyricsService.parsePlainText('Pasted lyrics\nWithout timing')!
            .instrumentalGaps(),
        isEmpty,
      );
    });

    test('pasted timestamps never produce dots after the last vocal cue', () {
      final doc = LyricsService.parseAuto('''
[00:01]First line
[00:03]
[00:14]Final line
[00:17]
[00:23]...
''', source: 'Custom')!;
      expect(doc.instrumentalGaps(), [(
        start: const Duration(seconds: 3),
        end: const Duration(seconds: 14),
        beforeLine: 2,
      )]);
    });

    test('instrumental gaps require at least eight seconds', () {
      final doc = LyricsService.parseLrc('''
[00:01]First
[00:02]
[00:09.99]Second
[00:11]
[00:19]Third
''')!;
      expect(doc.instrumentalGaps(), [(
        start: const Duration(seconds: 11),
        end: const Duration(seconds: 19),
        beforeLine: 4,
      )]);
    });

    test('overlapping vocals close gaps even after the latest line ends', () {
      final doc = LyricsService.parseTtml('''
<tt><body><div>
  <p begin="1.000" end="11.000">Held vocal</p>
  <p begin="3.000" end="4.000">Overlapping vocal</p>
  <p begin="12.000" end="13.000">Next vocal</p>
</div></body></tt>
''')!;
      expect(doc.instrumentalGaps(), isEmpty);
    });

    test('parses standard LRC with interpolated word timings', () {
      const raw = '''
[00:10.00]First line here
[00:14.50]Second line follows
''';
      final doc = LyricsService.parseLrc(raw, source: 'Test LRC');
      expect(doc, isNotNull);
      expect(doc!.isSynced, isTrue);
      expect(doc.hasExactWordTimings, isFalse);
      expect(doc.lines.length, 2);
      expect(doc.lines[0].words.length, 3);
      expect(doc.lines[0].words.first.start, const Duration(seconds: 10));
      expect(doc.activeLineIndexAt(const Duration(seconds: 12)), 0);
      expect(doc.activeLineIndexAt(const Duration(seconds: 15)), 1);
    });

    test('parses enhanced word-synced LRC', () {
      const raw = '''
[00:05.00] <00:05.10>Hello <00:05.60>world <00:06.20>tonight
[00:08.00] <00:08.10>Next <00:08.50>line
''';
      final doc = LyricsService.parseLrc(raw, source: 'Enhanced');
      expect(doc, isNotNull);
      expect(doc!.isSynced, isTrue);
      expect(doc.hasExactWordTimings, isTrue);
      expect(doc.lines[0].words.length, 3);
      expect(doc.lines[0].words[1].text.trim(), 'world');
      expect(
        doc.lines[0].words[1].start,
        const Duration(seconds: 5, milliseconds: 600),
      );
      expect(
        doc.lines[0].words[1].progressAt(
          const Duration(seconds: 5, milliseconds: 900),
        ),
        closeTo(0.5, 0.01),
      );
    });

    test('enhanced LRC retains text before the first word timestamp', () {
      final doc = LyricsService.parseAuto(
        "[00:04.00]Don't <00:04.50>let <00:05.00>go [00:01]!",
        source: 'Custom',
      )!;
      expect(doc.lines.single.text, "Don't let go [00:01]!");
      expect(doc.lines.single.words.first.text, "Don't ");
      expect(
        doc.lines.single.words.first.end,
        const Duration(milliseconds: 4500),
      );
      final edited = LyricsService.formatDocumentForEditing(doc);
      expect(LyricsService.parseAuto(edited)!.lines.single.text, doc.lines.single.text);
    });

    test('TTML preserves text and punctuation outside timed spans', () {
      final doc = LyricsService.parseTtml('''
<tt><body><div>
  <p begin="1.000" end="8.000">Oh, <span begin="2.000" end="4.000">hear <span begin="2.500" end="3.000">me</span>, then</span> <span begin="4.000" end="6.000">go</span>!</p>
  <p begin="9.000" end="13.000">Regular untimed words</p>
</div></body></tt>
''')!;
      expect(doc.lines.first.text, 'Oh, hear me, then go!');
      expect(doc.lines.first.hasExactWordTimings, isTrue);
      expect(doc.lines.last.hasExactWordTimings, isFalse);
    });

    test('parses Apple Music / BetterLyrics TTML word timings', () {
      const ttml = '''
<tt xmlns="http://www.w3.org/ns/ttml">
  <body>
    <div>
      <p begin="00:01.000" end="00:04.000">
        <span begin="00:01.000" end="00:01.800">Shine</span>
        <span begin="00:01.800" end="00:03.000">bright</span>
      </p>
      <p begin="00:05.000" end="00:08.000">Steady chorus line</p>
    </div>
  </body>
</tt>
''';
      final doc = LyricsService.parseTtml(ttml, source: 'TTML');
      expect(doc, isNotNull);
      expect(doc!.isSynced, isTrue);
      expect(doc.hasExactWordTimings, isTrue);
      expect(doc.lines.length, 2);
      expect(doc.lines[0].text, 'Shine bright');
      expect(doc.lines[0].words.length, 2);
      expect(doc.lines[0].words[0].end, const Duration(milliseconds: 1800));
      expect(doc.activeLineIndexAt(const Duration(seconds: 2)), 0);
      expect(doc.activeLineIndexAt(const Duration(seconds: 6)), 1);
    });
    test('parses Apple style TTML with syllables, bg vocals and seconds', () {
      const ttml = '<tt xmlns="http://www.w3.org/ns/ttml" '
          'xmlns:ttm="http://www.w3.org/ns/ttml#metadata" '
          'xmlns:itunes="http://music.apple.com/lyric-ttml-internal">'
          '<body><div>'
          '<p begin="27.395" end="30.000">'
          '<span begin="27.395" end="27.549">I</span> '
          '<span begin="27.549" end="27.740">been</span> '
          '<span begin="27.740" end="28.077">try</span>'
          '<span begin="28.077" end="28.500">na</span> '
          '<span ttm:role="x-bg"><span begin="28.600" end="29.000">ooh</span></span>'
          '</p></div></body></tt>';
      final doc = LyricsService.parseTtml(ttml, source: 'BetterLyrics');
      expect(doc, isNotNull);
      expect(doc!.hasExactWordTimings, isTrue);
      final line = doc.lines.single;
      expect(line.start, const Duration(milliseconds: 27395));
      expect(line.words[1].start, const Duration(milliseconds: 27549));
      // "try" + "na" are syllables of one word (no whitespace between).
      expect(line.words[2].text.endsWith(' '), isFalse);
      expect(line.words[3].text.endsWith(' '), isTrue);
      expect(line.text, 'I been tryna');
      expect(line.bgText, 'ooh');
      expect(line.bgWords.length, 1);
      expect(line.isBackgroundOnly, isFalse);
    });

    test('strips parentheses on word-synced TTML x-bg and cleans LRC lines',
        () {
      const ttml = '<tt xmlns="http://www.w3.org/ns/ttml" '
          'xmlns:ttm="http://www.w3.org/ns/ttml#metadata">'
          '<body><div>'
          '<p begin="1.000" end="4.000">'
          '<span begin="1.000" end="2.000">Main</span> '
          '<span ttm:role="x-bg"><span begin="2.100" end="3.500">(echo)</span></span>'
          '</p></div></body></tt>';
      final ttmlDoc = LyricsService.parseTtml(ttml, source: 'BetterLyrics');
      expect(ttmlDoc!.lines.single.text, 'Main');
      expect(ttmlDoc.lines.single.bgText, 'echo');

      const lrc = '''
[00:02.00]Main vocal ((back vocal))
[00:06.00]((Solo background))
''';
      final lrcDoc = LyricsService.parseLrc(lrc, source: 'LRC');
      expect(lrcDoc!.lines[0].text, 'Main vocal');
      expect(lrcDoc.lines[0].bgText, '(back vocal)');
      expect(lrcDoc.lines[0].isBackgroundOnly, isFalse);
      expect(lrcDoc.lines[1].text, '(Solo background)');
      expect(lrcDoc.lines[1].isBackgroundOnly, isTrue);
    });
    test('duet agents alternate left and right and overlap stays active', () {
      const ttml = '<tt xmlns="http://www.w3.org/ns/ttml" '
          'xmlns:ttm="http://www.w3.org/ns/ttml#metadata">'
          '<head><metadata>'
          '<ttm:agent type="person" xml:id="v1"/>'
          '<ttm:agent type="person" xml:id="v2"/>'
          '</metadata></head>'
          '<body><div>'
          '<p begin="1.000" end="4.000" ttm:agent="v1">'
          '<span begin="1.000" end="2.000">Left</span> '
          '<span begin="2.000" end="4.000">side</span></p>'
          '<p begin="3.000" end="6.000" ttm:agent="v2">'
          '<span begin="3.000" end="4.500">Right</span> '
          '<span begin="4.500" end="6.000">side</span></p>'
          '</div></body></tt>';
      final doc = LyricsService.parseTtml(ttml, source: 'Duet');
      expect(doc, isNotNull);
      expect(doc!.lines[0].alignRight, isFalse);
      expect(doc.lines[1].alignRight, isTrue);
      // At 3.5s both singers are mid-line.
      expect(
        doc.activeLineIndicesAt(const Duration(milliseconds: 3500)),
        [0, 1],
      );
    });

    test('cleans titles and artists for online matching', () {
      expect(LyricsService.cleanTitle('Song Name (feat. Other) [Remastered]'),
          'Song Name');
      expect(LyricsService.cleanTitle('Song - Remastered 2011'), 'Song');
      expect(LyricsService.primaryArtist('Main Artist; Guest'), 'Main Artist');
      expect(LyricsService.primaryArtist('A & B'), 'A');
    });

    test('parses millisecond TTML timestamps and body duration', () {
      const ttml = '<tt xmlns="http://www.w3.org/ns/ttml">'
          '<body dur="03:30.000"><div>'
          '<p begin="1500ms" end="4500ms">'
          '<span begin="1500ms" end="2500ms">Hello</span>'
          '</p></div></body></tt>';
      final doc = LyricsService.parseTtml(ttml, source: 'TTML');
      expect(doc, isNotNull);
      expect(doc!.lines.single.start, const Duration(milliseconds: 1500));
      expect(
        LyricsService.extractTtmlDuration(ttml),
        const Duration(minutes: 3, seconds: 30),
      );
      expect(
        LyricsService.isTtmlDurationCompatible(ttml, doc, 210000),
        isTrue,
      );
      expect(
        LyricsService.isTtmlDurationCompatible(ttml, doc, 195000),
        isFalse,
      );
    });

    test('pickBestLrclibMatch prefers closest duration synced result', () {
      final results = [
        {
          'trackName': 'After Hours',
          'artistName': 'The Weeknd',
          'duration': 365.0,
          'syncedLyrics': '[00:05.00]Wrong offset edit',
        },
        {
          'trackName': 'After Hours',
          'artistName': 'The Weeknd',
          'duration': 361.0,
          'syncedLyrics': '[00:01.00]Exact match edit',
        },
      ];
      final picked = LyricsService.pickBestLrclibMatch(
        results,
        title: 'After Hours',
        artist: 'The Weeknd',
        targetDurationSec: 361,
      );
      expect(picked?['duration'], 361.0);
    });

    test('prefers exact-duration LRCLIB over duration-mismatched BetterLyrics TTML',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp('kazu_lyrics_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final client = MockClient((request) async {
        if (request.url.host == 'lyrics-api.boidu.dev') {
          // Return an extended-edit TTML (240s) for a 200s radio edit track.
          return http.Response(
            jsonEncode({
              'ttml': '<tt xmlns="http://www.w3.org/ns/ttml">'
                  '<body dur="04:00.000"><div>'
                  '<p begin="10.000" end="14.000">'
                  '<span begin="10.000" end="14.000">Extended intro</span>'
                  '</p></div></body></tt>',
            }),
            200,
          );
        }
        if (request.url.host == 'lrclib.net' && request.url.path == '/api/get') {
          return http.Response(
            jsonEncode({
              'trackName': 'Blinding Lights',
              'artistName': 'The Weeknd',
              'duration': 200.0,
              'syncedLyrics': '[00:02.00]Radio edit synced line\n',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = LyricsService(StorageService(prefs, dir), client: client);
      final track = AudioTrack(
        id: 't1',
        filePath: '${dir.path}/song.flac',
        title: 'Blinding Lights',
        artist: 'The Weeknd',
        album: 'After Hours',
        durationMs: 200000,
        format: 'FLAC',
        fileSizeBytes: 1024,
        folderPath: dir.path,
        dateAdded: DateTime(2026, 1, 1),
      );

      final doc = await service.loadLyricsForTrack(track);
      expect(doc, isNotNull);
      expect(doc!.source, 'LRCLIB');
      expect(doc.lines.first.text, 'Radio edit synced line');
    });
  });
}
