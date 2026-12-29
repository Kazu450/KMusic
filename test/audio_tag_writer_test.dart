import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/services/audio_tag_writer.dart';
import 'package:kazu_music/services/embedded_lyrics.dart';
import 'package:kazu_music/services/library_scanner.dart';
import 'package:kazu_music/services/lyrics_service.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('kazu-tags-test-');
  });

  tearDown(() => folder.delete(recursive: true));

  test('repeat scan skips unchanged files and detects additions and external edits', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      folder,
    );
    final scanner = LibraryScanner(storage);
    final first = await File.fromUri(folder.uri.resolve('first.mp3'))
        .writeAsBytes(_mpegFrames());
    final dirs = [folder.path];
    final tracks = await scanner.scanDirectories(dirs);
    await storage.saveTracks(tracks);
    final saved = await storage.loadTracks();
    final repeat = await scanner.scanChanges(dirs, saved);
    expect(repeat.changed, isEmpty);
    expect(repeat.unchanged, {first.path});
    await first.setLastModified(DateTime.utc(2020));
    final second = await File.fromUri(folder.uri.resolve('second.mp3'))
        .writeAsBytes(_mpegFrames());
    final delta = await scanner.scanChanges(dirs, saved);
    expect(
      delta.changed.map((t) => t.filePath),
      unorderedEquals([first.path, second.path]),
    );
    final time = await first.lastModified();
    await first.writeAsBytes([0], mode: FileMode.append);
    await first.setLastModified(time);
    final resized = await scanner.scanChanges(dirs, delta.changed);
    expect(resized.changed.single.filePath, first.path);
    expect(resized.unchanged, {second.path});
  });

  test('metadata defaults restore original file tags and remove a replacement cover', () async {
    final file = File('${folder.path}/defaults.mp3');
    final frames = [
      ..._id3Frame('TPE1', 'Original artist'),
      ..._id3Frame('TPE2', 'Album artist'),
      ..._id3Frame('TALB', 'Original album'),
    ];
    await file.writeAsBytes([
      ...ascii.encode('ID3'),
      4,
      0,
      0,
      ..._syncSafe(frames.length),
      ...frames,
      ..._mpegFrames(),
    ]);
    final dateAdded = DateTime.utc(2020);
    await file.setLastModified(dateAdded);
    final sameDate = File('${folder.path}/same-date.mp3');
    await sameDate.writeAsBytes(_mpegFrames());
    await sameDate.setLastModified(dateAdded);
    final newer = File('${folder.path}/newer.mp3');
    await newer.writeAsBytes(_mpegFrames());
    await newer.setLastModified(dateAdded.add(const Duration(days: 1)));

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      folder,
    );
    final scanner = LibraryScanner(storage);
    Future<List<String>> recentPaths() async {
      final tracks = await scanner.scanDirectories([folder.path]);
      tracks.sort(AudioTrack.compareRecentlyAdded);
      return tracks
          .map((track) => File(track.filePath).uri.pathSegments.last)
          .toList();
    }

    final originalOrder = await recentPaths();
    expect(originalOrder, ['newer.mp3', 'defaults.mp3', 'same-date.mp3']);
    final target = (path: file.path, dateAdded: dateAdded);
    final originalTags = (await readEditableTagDefaults(file.path))!;
    final write = await writeEditedAudioTags(
      [target],
      AudioTagChanges(
        title: 'Edited title',
        artist: 'Edited artist',
        album: 'Edited album',
        artwork: Picture(
          Uint8List.fromList([1, 2, 3, 4]),
          'image/png',
          PictureType.coverFront,
        ),
      ),
    );
    expect(write.single.error, isNull);
    expect(await recentPaths(), originalOrder);
    final restored = await writeAudioTagEdits([
      (
        file: target,
        changes: AudioTagChanges(
          originalTextTags: originalTags,
          clearArtwork: true,
        ),
      ),
    ]);
    expect(restored.single.error, isNull);
    expect(await recentPaths(), originalOrder);
    expect(await readEditableTagDefaults(file.path), originalTags);
    expect(readMetadata(file, getImage: true).pictures, isEmpty);
    final restoredBytes = await file.readAsBytes();
    final originalAudio = _mpegFrames();
    expect(
      restoredBytes.sublist(restoredBytes.length - originalAudio.length),
      originalAudio,
    );
    expect((await file.lastModified()).isAtSameMomentAs(dateAdded), isTrue);
  });

  test(
    'MP3 lyrics and existing artist IDs survive a fresh library scan',
    () async {
      const artistId = '12345678-1234-1234-1234-123456789abc';
      const pasted = '[00:03.00]<00:03.00>Café <00:04.00>東京';
      final frames = [
        ..._id3Frame('TIT1', 'Kazu Music release type: EP'),
        ..._id3Frame('TPE1', 'Echo'),
        ..._id3Frame('TXXX', 'MusicBrainz Artist Id\u0000$artistId'),
      ];
      final file = File('${folder.path}/embedded.mp3');
      await file.writeAsBytes([
        ...ascii.encode('ID3'),
        4,
        0,
        0,
        ..._syncSafe(frames.length),
        ...frames,
        ..._mpegFrames(),
      ]);
      final added = DateTime.utc(2020, 1, 1);
      await file.setLastModified(added);
      await writeEmbeddedLyrics(file, dateAdded: added, lyrics: pasted);
      await File('${folder.path}/embedded.lrc')
          .writeAsString('[00:01]Old sidecar');
      expect(readMetadata(file).lyrics, pasted);

      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        folder,
      );
      final track = (await LibraryScanner(
        storage,
      ).scanDirectories([folder.path])).single;
      expect(track.primaryArtistId, 'mbid:$artistId');
      expect(track.releaseType, 'EP');
      expect(track.dateAdded.isAtSameMomentAs(added), isTrue);
      final service = LyricsService(storage);
      expect(await service.hasCustomLyricsForTrack(track), isFalse);
      final doc = await service.loadLyricsForTrack(track, allowOnline: false);
      expect(doc?.lines.single.text, 'Café 東京');
      expect(doc?.hasExactWordTimings, isTrue);
      expect(await service.loadRawLyricsForEditing(track), pasted);
      await writeEmbeddedLyrics(file, dateAdded: added, lyrics: null);
      expect(readMetadata(file).lyrics, isNull);
    },
  );

  test('FLAC lyrics preserve other Vorbis comments and audio bytes', () async {
    final file = File('${folder.path}/embedded.flac');
    final streamInfo = ByteData(34)
      ..setUint64(10, (44100 << 44) | (1 << 41) | (15 << 36) | 44100);
    final comments = [
      'ARTIST=Echo',
      'MUSICBRAINZ_ARTISTID=12345678-1234-1234-1234-123456789abc',
      'LYRICS=Old line',
    ];
    final vorbis = [
      ..._littleEndianLength(0),
      ..._littleEndianLength(comments.length),
      for (final comment in comments) ...[
        ..._littleEndianLength(comment.length),
        ...ascii.encode(comment),
      ],
    ];
    final audio = List<int>.generate(256, (index) => index);
    await file.writeAsBytes([
      ...ascii.encode('fLaC'),
      0,
      0,
      0,
      34,
      ...streamInfo.buffer.asUint8List(),
      0x84,
      0,
      vorbis.length >> 8,
      vorbis.length & 255,
      ...vorbis,
      ...audio,
    ]);
    final metadataFixture = await file.copy('${folder.path}/metadata.flac');
    final result = await writeEditedAudioTags([
      (path: metadataFixture.path, dateAdded: DateTime.utc(2020)),
    ], const AudioTagChanges(title: 'New FLAC title'));
    expect(result.single.error, isNull);
    expect(readMetadata(metadataFixture).title, 'New FLAC title');
    final edited = await metadataFixture.readAsBytes();
    expect(edited.sublist(edited.length - audio.length), audio);

    const lyrics = '[00:03.00]New line café';
    final added = DateTime.utc(2020, 1, 1);
    await file.setLastModified(added);
    await writeEmbeddedLyrics(file, dateAdded: added, lyrics: lyrics);
    expect(readMetadata(file).lyrics, lyrics);
    final metadata = readAllMetadata(file) as VorbisMetadata;
    expect(metadata.artist, ['Echo']);
    expect(
      metadata.unknowns['MUSICBRAINZ_ARTISTID'],
      comments[1].split('=').last,
    );
    final bytes = await file.readAsBytes();
    expect(bytes.sublist(bytes.length - audio.length), audio);
    expect((await file.lastModified()).isAtSameMomentAs(added), isTrue);
  });

  test(
    'FLAC UNSYNCEDLYRICS and SYNCEDLYRICS tags load offline without online fetch',
    () async {
      final file = File('${folder.path}/vorbis_alt_lyrics.flac');
      final streamInfo = ByteData(34)
        ..setUint64(10, (44100 << 44) | (1 << 41) | (15 << 36) | 44100);
      final comments = [
        'ARTIST=Echo',
        'TITLE=Starlight',
        'UNSYNCEDLYRICS=eng||Plain fallback line',
        'SYNCEDLYRICS=[00:04.00]Embedded synced Vorbis line',
      ];
      final vorbis = [
        ..._littleEndianLength(0),
        ..._littleEndianLength(comments.length),
        for (final comment in comments) ...[
          ..._littleEndianLength(comment.length),
          ...ascii.encode(comment),
        ],
      ];
      final audio = List<int>.generate(128, (index) => index);
      await file.writeAsBytes([
        ...ascii.encode('fLaC'),
        0,
        0,
        0,
        34,
        ...streamInfo.buffer.asUint8List(),
        0x84,
        0,
        vorbis.length >> 8,
        vorbis.length & 255,
        ...vorbis,
        ...audio,
      ]);

      expect(
        await readEmbeddedLyrics(file),
        '[00:04.00]Embedded synced Vorbis line',
      );

      final track = AudioTrack(
        id: 'flac_synced_1',
        filePath: file.path,
        title: 'Starlight',
        artist: 'Echo',
        album: 'Night',
        durationMs: 180000,
        format: 'FLAC',
        fileSizeBytes: await file.length(),
        folderPath: folder.path,
        dateAdded: DateTime(2026),
      );
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        folder,
      );
      var onlineCalls = 0;
      final service = LyricsService(
        storage,
        client: MockClient((_) async {
          onlineCalls++;
          return http.Response('{}', 404);
        }),
      );
      final doc = await service.loadLyricsForTrack(track, allowOnline: true);
      expect(onlineCalls, 0);
      expect(doc?.isSynced, isTrue);
      expect(doc?.lines.single.text, 'Embedded synced Vorbis line');

      // Clearing lyrics removes alternate Vorbis lyric keys too.
      final added = DateTime.utc(2020, 1, 1);
      await writeEmbeddedLyrics(file, dateAdded: added, lyrics: null);
      expect(await readEmbeddedLyrics(file), isNull);
    },
  );

  test('ID3v2.3 lyrics keep non-ASCII text', () async {
    final file = File('${folder.path}/legacy.mp3');
    final frame = [
      ...ascii.encode('TPE1'),
      0,
      0,
      0,
      5,
      0,
      0,
      0,
      ...ascii.encode('Echo'),
    ];
    await file.writeAsBytes([
      ...ascii.encode('ID3'),
      3,
      0,
      0,
      ..._syncSafe(frame.length),
      ...frame,
      ..._mpegFrames(),
    ]);
    const lyrics = 'Café 東京';
    final added = DateTime.utc(2020, 1, 1);
    await writeEmbeddedLyrics(file, dateAdded: added, lyrics: lyrics);
    expect(readMetadata(file).lyrics, lyrics);
    expect(readMetadata(file).artist, 'Echo');
  });

  test(
    'the scanner reads distinct MusicBrainz IDs from same-name MP3 files',
    () async {
      const firstId = '12345678-1234-1234-1234-123456789abc';
      const secondId = '12345678-1234-1234-1234-123456789abd';
      for (final (name, id) in [('first', firstId), ('second', secondId)]) {
        final frames = [
          ..._id3Frame('TPE1', 'Echo'),
          ..._id3Frame('TALB', 'Debut'),
          ..._id3Frame('TXXX', 'MusicBrainz Artist Id\u0000$id'),
        ];
        await File('${folder.path}/$name.mp3').writeAsBytes([
          ...ascii.encode('ID3'),
          4,
          0,
          0,
          ..._syncSafe(frames.length),
          ...frames,
          ..._mpegFrames(),
        ]);
      }
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        folder,
      );
      final tracks = await LibraryScanner(storage)
          .scanDirectories([folder.path]);
      expect(tracks.map((track) => track.artist), ['Echo', 'Echo']);
      expect(tracks.map((track) => track.primaryArtistId).toSet(), {
        'mbid:$firstId',
        'mbid:$secondId',
      });
    },
  );

  test(
    'fresh scan recovers edited MP3 tags and original library date',
    () async {
      final track = File('${folder.path}/older.mp3');
      final newer = File('${folder.path}/newer.mp3');
      final added = DateTime.utc(2021, 3, 4, 10);
      await track.writeAsBytes(_mpegFrames());
      await newer.writeAsBytes(_mpegFrames());
      await track.setLastModified(added);
      await newer.setLastModified(added.add(const Duration(days: 1)));

      await writeAudioTags(
        track,
        dateAdded: added,
        update: (tags) {
          tags.setTitle('New title');
          tags.setArtist('New artist; Guest, Another & Final');
          if (tags is Mp3Metadata) tags.bandOrOrchestra = 'Album artist';
          tags.setAlbum('New album');
          tags.setTrackNumber(2);
          tags.setYear(DateTime(1998));
          tags.setGenres(['Jazz']);
          setEmbeddedReleaseType(tags, 'EP');
        },
        verify: (tags) =>
            tags.title == 'New title' && tags.album == 'New album',
        verifyExtra: (staged) =>
            embeddedReleaseType(readAllMetadata(staged, getImage: false)) ==
            'EP',
      );

      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        folder,
      );
      final tracks = await LibraryScanner(storage)
          .scanDirectories([folder.path]);
      tracks.sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
      expect(
        tracks.first.filePath,
        newer.path.replaceAll('/', Platform.pathSeparator),
      );
      final edited = tracks.last;
      expect(edited.title, 'New title');
      expect(edited.artist, 'Album artist');
      expect(
        edited.nowPlayingArtistCredit,
        'New artist; Guest, Another & Final',
      );
      final cached = AudioTrack.fromJson(edited.toJson());
      expect(cached.nowPlayingArtistCredit, edited.nowPlayingArtistCredit);
      expect(edited.album, 'New album');
      expect(edited.trackNumber, 2);
      expect(edited.year, 1998);
      expect(edited.genre, 'Jazz');
      expect(edited.releaseType, 'EP');
      expect(edited.dateAdded.isAtSameMomentAs(added), isTrue);
    },
  );

  test(
    'background album edit reports each file and preserves its date',
    () async {
      final first = File('${folder.path}/first.mp3');
      final last = File('${folder.path}/last.mp3');
      final added = DateTime.utc(2021, 3, 4);
      for (final file in [first, last]) {
        await file.writeAsBytes(_mpegFrames());
        await file.setLastModified(added);
      }

      final results = await writeEditedAudioTags(
        [
          (path: first.path, dateAdded: added),
          (path: '${folder.path}/missing.mp3', dateAdded: added),
          (path: last.path, dateAdded: added),
        ],
        const AudioTagChanges(
          album: 'Edited album',
          releaseType: (value: 'EP'),
        ),
      );

      expect(results.map((result) => result.bytes != null), [
        true,
        false,
        true,
      ]);
      expect(results[1].error, isNotEmpty);
      for (final file in [first, last]) {
        expect(readMetadata(file).album, 'Edited album');
        expect(
          embeddedReleaseType(readAllMetadata(file, getImage: false)),
          'EP',
        );
        expect((await file.lastModified()).isAtSameMomentAs(added), isTrue);
      }
    },
  );

  test(
    'failed tag verification keeps the original bytes and timestamp',
    () async {
      final track = File('${folder.path}/original.mp3');
      final before = _mpegFrames();
      final added = DateTime.utc(2021, 3, 4);
      await track.writeAsBytes(before);
      await track.setLastModified(added);

      await expectLater(
        writeAudioTags(
          track,
          dateAdded: added,
          update: (tags) => tags.setTitle('Edited'),
          verify: (_) => false,
        ),
        throwsFormatException,
      );

      expect(await track.readAsBytes(), before);
      expect((await track.lastModified()).isAtSameMomentAs(added), isTrue);
      expect(await folder.list().length, 1);
    },
  );

  test('editing MP3 metadata preserves embedded USLT lyrics and MusicBrainz TXXX tags', () async {
    const artistId = '12345678-1234-1234-1234-123456789abc';
    const embeddedLyrics = '[00:02.50]Keep these lyrics safe';
    final frames = [
      ..._id3Frame('TIT2', 'Old Title'),
      ..._id3Frame('TPE1', 'Echo'),
      ..._id3Frame('TALB', 'Old Album'),
      ..._id3Frame('TXXX', 'MusicBrainz Artist Id\u0000$artistId'),
    ];
    final file = File('${folder.path}/preserve_mp3.mp3');
    await file.writeAsBytes([
      ...ascii.encode('ID3'),
      4,
      0,
      0,
      ..._syncSafe(frames.length),
      ...frames,
      ..._mpegFrames(),
    ]);
    final added = DateTime.utc(2022, 5, 1);
    await file.setLastModified(added);

    await writeEmbeddedLyrics(file, dateAdded: added, lyrics: embeddedLyrics);
    expect(readMetadata(file).lyrics, embeddedLyrics);

    final write = await writeEditedAudioTags(
      [(path: file.path, dateAdded: added)],
      const AudioTagChanges(
        album: 'Edited Album',
        year: (value: 2019),
        genre: (value: 'Synthwave'),
        releaseType: (value: 'EP'),
      ),
    );
    expect(write.single.error, isNull);
    expect(readMetadata(file).lyrics, embeddedLyrics);

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      folder,
    );
    final rescanned = (await LibraryScanner(
      storage,
    ).scanDirectories([folder.path])).single;
    expect(rescanned.album, 'Edited Album');
    expect(rescanned.year, 2019);
    expect(rescanned.genre, 'Synthwave');
    expect(rescanned.releaseType, 'EP');
    expect(rescanned.primaryArtistId, 'mbid:$artistId');
    expect(rescanned.dateAdded.isAtSameMomentAs(added), isTrue);
    final lyricsDoc = await LyricsService(storage)
        .loadLyricsForTrack(rescanned, allowOnline: false);
    expect(lyricsDoc?.lines.single.text, 'Keep these lyrics safe');
  });

  test('editing FLAC metadata preserves embedded LYRICS, TRACKTOTAL, and MusicBrainz IDs', () async {
    const artistId = '12345678-1234-1234-1234-123456789abc';
    const embeddedLyrics = '[00:04.00]Preserved FLAC lyric';
    final file = File('${folder.path}/preserve_flac.flac');
    final streamInfo = ByteData(34)
      ..setUint64(10, (44100 << 44) | (1 << 41) | (15 << 36) | 44100);
    final comments = [
      'TITLE=Old Song',
      'ARTIST=Echo',
      'ALBUM=Old Album',
      'TRACKNUMBER=1',
      'TRACKTOTAL=12',
      'YEAR=2010',
      'MUSICBRAINZ_ARTISTID=$artistId',
    ];
    final vorbis = [
      ..._littleEndianLength(0),
      ..._littleEndianLength(comments.length),
      for (final comment in comments) ...[
        ..._littleEndianLength(comment.length),
        ...ascii.encode(comment),
      ],
    ];
    final audio = List<int>.generate(256, (index) => index);
    await file.writeAsBytes([
      ...ascii.encode('fLaC'),
      0,
      0,
      0,
      34,
      ...streamInfo.buffer.asUint8List(),
      0x84,
      0,
      vorbis.length >> 8,
      vorbis.length & 255,
      ...vorbis,
      ...audio,
    ]);
    final added = DateTime.utc(2022, 6, 1);
    await file.setLastModified(added);

    await writeEmbeddedLyrics(file, dateAdded: added, lyrics: embeddedLyrics);
    expect(readMetadata(file).lyrics, embeddedLyrics);

    final write = await writeEditedAudioTags(
      [(path: file.path, dateAdded: added)],
      const AudioTagChanges(
        album: 'New FLAC Album',
        year: (value: 2021),
        genre: (value: 'Dream Pop'),
        releaseType: (value: 'Album'),
      ),
    );
    expect(write.single.error, isNull);
    expect(readMetadata(file).lyrics, embeddedLyrics);
    expect(readMetadata(file).trackTotal, 12);
    expect(readMetadata(file).year?.year, 2021);
    final raw = readAllMetadata(file) as VorbisMetadata;
    expect(raw.unknowns['MUSICBRAINZ_ARTISTID'], artistId);
    expect(raw.unknowns.containsKey('YEAR'), isFalse);

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      folder,
    );
    final rescanned = (await LibraryScanner(
      storage,
    ).scanDirectories([folder.path])).single;
    expect(rescanned.album, 'New FLAC Album');
    expect(rescanned.year, 2021);
    expect(rescanned.trackTotal, 12);
    expect(rescanned.genre, 'Dream Pop');
    expect(rescanned.releaseType, 'Album');
    expect(rescanned.primaryArtistId, 'mbid:$artistId');
    final bytes = await file.readAsBytes();
    expect(bytes.sublist(bytes.length - audio.length), audio);
  });

  test('LibraryScanner extracts multi-value FLAC ALBUMARTIST and MP3 TPE2 without featured guests', () async {
    // FLAC with ALBUMARTIST=Future, ALBUMARTIST=Metro Boomin and featured The Weeknd in ARTIST.
    final flac = File('${folder.path}/collab.flac');
    final streamInfo = ByteData(34)
      ..setUint64(10, (44100 << 44) | (1 << 41) | (15 << 36) | 44100);
    final comments = [
      'TITLE=We Still Don\'t Trust You',
      'ALBUM=WE STILL DON\'T TRUST YOU',
      'ALBUMARTIST=Future',
      'ALBUMARTIST=Metro Boomin',
      'ARTIST=Future',
      'ARTIST=Metro Boomin',
      'ARTIST=The Weeknd',
    ];
    final vorbis = [
      ..._littleEndianLength(0),
      ..._littleEndianLength(comments.length),
      for (final comment in comments) ...[
        ..._littleEndianLength(comment.length),
        ...ascii.encode(comment),
      ],
    ];
    await flac.writeAsBytes([
      ...ascii.encode('fLaC'),
      0,
      0,
      0,
      34,
      ...streamInfo.buffer.asUint8List(),
      0x84,
      0,
      vorbis.length >> 8,
      vorbis.length & 255,
      ...vorbis,
      ...List<int>.filled(64, 0),
    ]);

    // MP3 with TPE2="Future & Metro Boomin" and TPE1="Future\0Metro Boomin\0The Weeknd".
    final mp3 = File('${folder.path}/collab.mp3');
    final frames = [
      ..._id3Frame('TIT2', 'All to Myself'),
      ..._id3Frame('TALB', "WE STILL DON'T TRUST YOU"),
      ..._id3Frame('TPE2', 'Future & Metro Boomin'),
      ..._id3Frame('TPE1', 'Future\u0000Metro Boomin\u0000The Weeknd'),
    ];
    await mp3.writeAsBytes([
      ...ascii.encode('ID3'),
      4,
      0,
      0,
      ..._syncSafe(frames.length),
      ...frames,
      ..._mpegFrames(),
    ]);

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      folder,
    );
    final scanned = await LibraryScanner(storage)
        .scanDirectories([folder.path]);
    expect(scanned.length, 2);

    for (final track in scanned) {
      expect(track.albumArtists, ['Future', 'Metro Boomin']);
      expect(
        track.allArtists,
        containsAll(['Future', 'Metro Boomin', 'The Weeknd']),
      );
    }
    final group = AlbumGroup(
      name: "WE STILL DON'T TRUST YOU",
      artist: 'Future',
      tracks: scanned,
    );
    expect(group.albumArtists, ['Future', 'Metro Boomin']);

    // FLAC with singular ALBUMARTIST=Future + multi-value plural ALBUMARTISTS.
    final pluralFlac = File('${folder.path}/plural_collab.flac');
    final pluralComments = [
      'TITLE=Always Be My Fault',
      'ALBUM=WE STILL DON\'T TRUST YOU',
      'ALBUMARTIST=Future',
      'ALBUMARTISTS=Future',
      'ALBUMARTISTS=Metro Boomin',
      'ARTIST=Future',
      'ARTIST=Metro Boomin',
      'ARTIST=The Weeknd',
    ];
    final pluralVorbis = [
      ..._littleEndianLength(0),
      ..._littleEndianLength(pluralComments.length),
      for (final comment in pluralComments) ...[
        ..._littleEndianLength(comment.length),
        ...ascii.encode(comment),
      ],
    ];
    await pluralFlac.writeAsBytes([
      ...ascii.encode('fLaC'),
      0,
      0,
      0,
      34,
      ...streamInfo.buffer.asUint8List(),
      0x84,
      0,
      pluralVorbis.length >> 8,
      pluralVorbis.length & 255,
      ...pluralVorbis,
      ...List<int>.filled(64, 0),
    ]);
    final pluralScanned = await LibraryScanner(storage)
        .scanDirectories([folder.path]);
    final pluralTrack = pluralScanned.firstWhere(
      (t) => t.filePath.endsWith('plural_collab.flac'),
    );
    expect(pluralTrack.albumArtists, ['Future', 'Metro Boomin']);
  });
}

List<int> _syncSafe(int length) => [
  (length >> 21) & 127,
  (length >> 14) & 127,
  (length >> 7) & 127,
  length & 127,
];

Uint8List _littleEndianLength(int length) =>
    (ByteData(4)..setUint32(0, length, Endian.little)).buffer.asUint8List();

List<int> _id3Frame(String id, String text) {
  final payload = [3, ...utf8.encode(text)];
  return [...ascii.encode(id), ..._syncSafe(payload.length), 0, 0, ...payload];
}

Uint8List _mpegFrames() {
  // MPEG-1 Layer III, 128 kbps at 44.1 kHz, without ID3 tags.
  const frameLength = 417;
  const header = [0xff, 0xfb, 0x90, 0x64];
  final bytes = Uint8List(frameLength * 3);
  for (var offset = 0; offset < bytes.length; offset += frameLength) {
    bytes.setRange(offset, offset + header.length, header);
  }
  return bytes;
}
