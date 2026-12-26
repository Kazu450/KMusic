import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/models/eq_preset.dart';
import 'package:kazu_music/models/playlist.dart';
import 'package:kazu_music/state/music_controller.dart';

void main() {
  group('AudioTrack', () {
    test('formats duration, spec line, and file size cleanly', () {
      final track = AudioTrack(
        id: 't1',
        filePath: '/music/Aimer/Brave Shine.flac',
        title: 'Brave Shine',
        artist: 'Aimer',
        album: 'Dawn',
        trackNumber: 1,
        durationMs: 234000,
        format: 'flac',
        bitrateKbps: 1024,
        sampleRateHz: 48000,
        fileSizeBytes: 31457280,
        folderPath: '/music/Aimer',
        dateAdded: DateTime(2026, 12, 18),
      );

      expect(track.formattedDuration, '3:54');
      expect(track.formattedSpecLine, 'FLAC · 48 kHz · 1024 kbps');
      expect(track.formattedFileSize, '30.0 MB');
      expect(track.folderName, 'Aimer');
    });

    test('round-trips JSON serialization', () {
      final track = AudioTrack(
        id: 't2',
        filePath: '/music/song.mp3',
        title: 'Night Drive',
        artist: 'Kazu',
        album: 'Singles',
        trackNumber: 1,
        trackTotal: 1,
        genre: '(13) Pop; Synthwave, Pop',
        durationMs: 185000,
        format: 'MP3',
        bitrateKbps: 320,
        sampleRateHz: 44100,
        fileSizeBytes: 7400000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );

      final restored = AudioTrack.fromJson(track.toJson());
      expect(restored.id, track.id);
      expect(restored.title, track.title);
      expect(restored.format, 'MP3');
      expect(restored.bitrateKbps, 320);
      expect(restored.sampleRateHz, 44100);
      expect(restored.trackTotal, 1);
      expect(restored.genre, '(13) Pop; Synthwave, Pop');
      expect(restored.parsedGenres, ['Pop', 'Synthwave']);
    });
  });

  group('Playlist', () {
    test('round-trips JSON serialization', () {
      final playlist = Playlist(
        id: 'p1',
        name: 'Lossless Favorites',
        trackIds: ['t1', 't2'],
        createdAt: DateTime(2026, 12, 18),
        updatedAt: DateTime(2026, 12, 18),
      );

      final restored = Playlist.fromJson(playlist.toJson());
      expect(restored.id, 'p1');
      expect(restored.name, 'Lossless Favorites');
      expect(restored.trackIds, ['t1', 't2']);
    });
  });

  group('EqPreset', () {
    test('all presets have 5 frequency bands matching bandLabels', () {
      expect(EqPreset.bandLabels.length, 5);
      for (final preset in EqPreset.presets) {
        expect(preset.gainsDb.length, 5);
      }
    });
  });

  group('AlbumGroup & Appears On', () {
    AudioTrack makeTrack({
      required String id,
      required String title,
      required String artist,
      required String album,
    }) {
      return AudioTrack(
        id: id,
        filePath: '/music/$id.flac',
        title: title,
        artist: artist,
        album: album,
        durationMs: 200000,
        format: 'FLAC',
        fileSizeBytes: 20000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );
    }

    test('distinguishes Single vs Album accurately', () {
      final t1 = makeTrack(
        id: '1',
        title: 'Starboy',
        artist: 'The Weeknd',
        album: 'Starboy',
      );
      final t2 = makeTrack(
        id: '2',
        title: 'Reminder',
        artist: 'The Weeknd',
        album: 'Starboy',
      );

      final single = AlbumGroup(
        name: 'Blinding Lights',
        artist: 'The Weeknd',
        tracks: [t1],
      );
      final album = AlbumGroup(
        name: 'Starboy',
        artist: 'The Weeknd',
        tracks: [t1, t2],
      );

      expect(single.isSingle, isTrue);
      expect(single.releaseType, 'Single');
      expect(single.trackCountLabel, '1 track');
      expect(album.isSingle, isFalse);
      expect(album.releaseType, 'Album');
      expect(album.trackCountLabel, '2 tracks');
    });

    test('finds Appears On albums with word-boundary feature matching', () {
      final ownTrack = makeTrack(
        id: '1',
        title: 'Last Stardust',
        artist: 'Aimer',
        album: 'Dawn',
      );
      final featInTitle = makeTrack(
        id: '2',
        title: 'Song (feat. Aimer)',
        artist: 'SawanoHiroyuki',
        album: 'o1',
      );
      final featInArtist = makeTrack(
        id: '3',
        title: 'Collab',
        artist: 'YOASOBI & Aimer',
        album: 'Collab EP',
      );
      final falsePositive = makeTrack(
        id: '4',
        title: 'Daydreamer',
        artist: 'Aimerian',
        album: 'Other',
      );

      final allTracks = [ownTrack, featInTitle, featInArtist, falsePositive];
      final allAlbums = [
        AlbumGroup(name: 'Dawn', artist: 'Aimer', tracks: [ownTrack]),
        AlbumGroup(name: 'o1', artist: 'SawanoHiroyuki', tracks: [featInTitle]),
        AlbumGroup(
            name: 'Collab EP',
            artist: 'YOASOBI & Aimer',
            tracks: [featInArtist]),
        AlbumGroup(
            name: 'Other', artist: 'Aimerian', tracks: [falsePositive]),
      ];

      final appears =
          MusicController.findAppearsOnAlbums(allTracks, allAlbums, 'Aimer');
      expect(appears.map((a) => a.name).toList(), ['o1', 'Collab EP']);
    });

    test('detects real Album / EP / Single from trackTotal, trackNumber, and override',
        () {
      final oneOfTwelve = AudioTrack(
        id: 'a1',
        filePath: '/music/a1.flac',
        title: 'Track 1',
        artist: 'Aimer',
        album: 'Dawn',
        trackNumber: 1,
        trackTotal: 12,
        genre: 'J-Pop',
        durationMs: 220000,
        format: 'FLAC',
        fileSizeBytes: 25000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );
      final singleTrackFive = AudioTrack(
        id: 'a2',
        filePath: '/music/a2.flac',
        title: 'Track 5',
        artist: 'Aimer',
        album: 'Daydream',
        trackNumber: 5,
        durationMs: 200000,
        format: 'FLAC',
        fileSizeBytes: 20000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );
      final epTrack = AudioTrack(
        id: 'a3',
        filePath: '/music/a3.flac',
        title: 'Intro',
        artist: 'The Weeknd',
        album: 'My Dear Melancholy,',
        trackNumber: 1,
        trackTotal: 5,
        durationMs: 200000,
        format: 'FLAC',
        fileSizeBytes: 20000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );

      final albumFromTotal = AlbumGroup(
        name: 'Dawn',
        artist: 'Aimer',
        tracks: [oneOfTwelve],
      );
      final albumFromTrackNumber = AlbumGroup(
        name: 'Daydream',
        artist: 'Aimer',
        tracks: [singleTrackFive],
      );
      final epGroup = AlbumGroup(
        name: 'My Dear Melancholy,',
        artist: 'The Weeknd',
        tracks: [epTrack],
      );
      final overriddenSingle = AlbumGroup(
        name: 'Dawn',
        artist: 'Aimer',
        tracks: [oneOfTwelve],
        detectedReleaseType: 'Single',
        genre: 'Pop',
      );

      expect(albumFromTotal.releaseType, 'Album');
      expect(albumFromTotal.isSingle, isFalse);
      expect(albumFromTotal.effectiveGenre, 'J-Pop');
      expect(albumFromTrackNumber.releaseType, 'Album');
      expect(epGroup.releaseType, 'EP');
      expect(overriddenSingle.releaseType, 'Single');
      expect(overriddenSingle.effectiveGenre, 'Pop');
    });

    test('artist IDs separate homonyms even with the same album and folder', () {
      final first = makeTrack(
        id: 'first',
        title: 'First song',
        artist: 'Echo',
        album: 'Debut',
      ).copyWith(embeddedArtistIds: {'Echo': 'mbid:one'});
      final second = makeTrack(
        id: 'second',
        title: 'Second song',
        artist: 'Echo',
        album: 'Debut',
      ).copyWith(embeddedArtistIds: {'Echo': 'mbid:two'});
      final alias = makeTrack(
        id: 'alias',
        title: 'Third song',
        artist: 'ECHO!',
        album: 'Another release',
      ).copyWith(embeddedArtistIds: {'ECHO!': 'mbid:one'});
      final tracks = [first, second, alias];
      final artists = MusicController.groupTracksByArtistId(tracks);
      expect(artists.values.map((group) => group.name), ['Echo', 'Echo']);
      expect(artists['mbid:one']!.tracks, [first, alias]);
      expect(artists['mbid:two']!.tracks, [second]);
      final albums = MusicController.groupTracksIntoAlbums(tracks);
      expect(albums.length, 3);
      final album = AlbumGroup(name: 'Debut', artist: 'Echo', tracks: [first]);
      expect(album.artistIds, {'mbid:one'});
      expect(album.identityKey, isNot(
        AlbumGroup(name: 'Debut', artist: 'Echo', tracks: [second]).identityKey,
      ));
    });

    test('locally separated artist IDs survive serialized library data', () {
      final track = makeTrack(
        id: 'separated',
        title: 'Song',
        artist: 'Echo',
        album: 'Album',
      );
      final separated = AudioTrack.fromJson(
        track.copyWith(localArtistId: 'local:example').toJson(),
      );
      expect(separated.primaryArtistId, 'local:example');
      expect(separated.artist, track.artist);
      expect(separated.id, track.id);
      expect(separated.dateAdded, track.dateAdded);
      expect(track.primaryArtistId, 'name:echo');
    });

    test('extracts featured artists cleanly from title and performers', () {
      final fromTitle = makeTrack(
        id: 'f1',
        title: 'Starboy (feat. Daft Punk)',
        artist: 'The Weeknd',
        album: 'Starboy',
      );
      final withMultiGuest = AudioTrack(
        id: 'f2',
        filePath: '/music/f2.flac',
        title: 'nZk (ft. Aimer & Mizuki)',
        artist: 'SawanoHiroyuki',
        album: 'o1',
        performers: ['LiSA'],
        durationMs: 210000,
        format: 'FLAC',
        fileSizeBytes: 22000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );
      final duplicateFeature = makeTrack(
        id: 'f3',
        title: 'Sidewalks (feat. Kendrick Lamar)',
        artist: 'The Weeknd, Kendrick Lamar',
        album: 'Starboy',
      );

      expect(fromTitle.featuredArtists, ['Daft Punk']);
      expect(fromTitle.allArtists, ['The Weeknd', 'Daft Punk']);
      expect(fromTitle.displayArtists, 'The Weeknd, Daft Punk');
      expect(fromTitle.nowPlayingArtistCredit, 'The Weeknd');

      expect(withMultiGuest.allArtists,
          ['SawanoHiroyuki', 'LiSA', 'Aimer', 'Mizuki']);
      expect(withMultiGuest.displayArtists,
          'SawanoHiroyuki, LiSA, Aimer, Mizuki');
      expect(withMultiGuest.nowPlayingArtistCredit, 'SawanoHiroyuki');

      expect(duplicateFeature.allArtists, ['The Weeknd', 'Kendrick Lamar']);
      expect(duplicateFeature.displayArtists, 'The Weeknd, Kendrick Lamar');
      expect(duplicateFeature.nowPlayingArtistCredit, 'The Weeknd, Kendrick Lamar');

      final tpe1Feature = AudioTrack(
        id: 'f4',
        filePath: '/music/f4.mp3',
        title: 'Like That',
        artist: 'Metro Boomin',
        album: 'WE DO NOT TRUST YOU',
        performers: ['Metro Boomin feat. Future, Kendrick Lamar'],
        durationMs: 267000,
        format: 'MP3',
        fileSizeBytes: 10000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );

      expect(tpe1Feature.featuredArtists, ['Future', 'Kendrick Lamar']);
      expect(
        tpe1Feature.displayArtists,
        'Metro Boomin, Future, Kendrick Lamar',
      );
      expect(
        tpe1Feature.nowPlayingArtistCredit,
        'Metro Boomin',
      );
      expect(
        fromTitle
            .copyWith(
              artist: 'The Weeknd; Daft Punk, Aimer & LiSA',
              title: 'Starboy [FEATURING Daft Punk]',
              performers: ['Daft Punk'],
            )
            .nowPlayingArtistCredit,
        'The Weeknd; Daft Punk, Aimer & LiSA',
      );
      final tpe1Appears = MusicController.findAppearsOnAlbums(
        [tpe1Feature],
        [
          AlbumGroup(
            name: 'WE DO NOT TRUST YOU',
            artist: 'Metro Boomin',
            tracks: [tpe1Feature],
          ),
        ],
        'Kendrick Lamar',
      );
      expect(tpe1Appears.map((a) => a.name).toList(), ['WE DO NOT TRUST YOU']);

      final restored = AudioTrack.fromJson(withMultiGuest.toJson());
      expect(restored.performers, ['LiSA']);
    });

    test('merges collab album tracks into one album while separating unrelated albums',
        () {
      final c1 = AudioTrack(
        id: 'c1',
        filePath: '/music/wdty/01.flac',
        title: 'Track 1',
        artist: 'Future',
        performers: const ['Future', 'Metro Boomin'],
        album: "WE DON'T TRUST YOU",
        durationMs: 200000,
        format: 'FLAC',
        fileSizeBytes: 20000000,
        folderPath: '/music/wdty',
        dateAdded: DateTime(2026, 12, 19),
      );
      final c2 = AudioTrack(
        id: 'c2',
        filePath: '/music/wdty/02.flac',
        title: 'Like That',
        artist: 'Future, Metro Boomin',
        performers: const ['Future', 'Metro Boomin', 'Kendrick Lamar'],
        album: "WE DON'T TRUST YOU",
        durationMs: 267000,
        format: 'FLAC',
        fileSizeBytes: 25000000,
        folderPath: '/music/wdty',
        dateAdded: DateTime(2026, 12, 19),
      );
      final c3 = AudioTrack(
        id: 'c3',
        filePath: '/music/other/03.flac',
        title: 'Track 3',
        artist: 'Metro Boomin',
        performers: const ['Metro Boomin', 'Travis Scott'],
        album: "WE DON'T TRUST YOU",
        durationMs: 210000,
        format: 'FLAC',
        fileSizeBytes: 21000000,
        folderPath: '/music/other',
        dateAdded: DateTime(2026, 12, 19),
      );
      // Unrelated album sharing a title in a separate folder with no shared artist.
      final unrelated = AudioTrack(
        id: 'u1',
        filePath: '/music/indie/01.mp3',
        title: 'Intro',
        artist: 'Indie Band',
        album: "WE DON'T TRUST YOU",
        durationMs: 180000,
        format: 'MP3',
        fileSizeBytes: 5000000,
        folderPath: '/music/indie',
        dateAdded: DateTime(2026, 12, 19),
      );

      final grouped = MusicController.groupTracksIntoAlbums([c1, c2, c3, unrelated]);
      expect(grouped.length, 2);
      final collabGroup = grouped.firstWhere((g) => g.length == 3);
      expect(collabGroup.map((t) => t.id).toSet(), {'c1', 'c2', 'c3'});
    });

    test('Smart Radio queue prioritizes same genre, family & related artists',
        () {
      AudioTrack make(
        String id, {
        required String artist,
        required String genre,
        List<String> performers = const [],
      }) =>
          AudioTrack(
            id: id,
            filePath: '/music/$id.flac',
            title: 'Track $id',
            artist: artist,
            performers: performers,
            album: 'Album $id',
            genre: genre,
            durationMs: 200000,
            format: 'FLAC',
            fileSizeBytes: 1000,
            folderPath: '/music',
            dateAdded: DateTime(2026, 12, 1),
          );

      final seed = make('seed', artist: 'Bruno Mars', genre: 'R&B');
      final sameGenreOther = make('rnb1', artist: 'Frank Ocean', genre: 'R&B');
      final sameGenreSameArtist =
          make('rnb2', artist: 'Bruno Mars', genre: 'R&B');
      final familyMatch = make('soul1', artist: "D'Angelo", genre: 'Neo-Soul');
      final featuredRelated = make(
        'feat1',
        artist: 'Anderson .Paak',
        genre: 'Pop',
        performers: const ['Bruno Mars'],
      );
      final unrelated = make('metal1', artist: 'Metallica', genre: 'Metal');

      final queue = MusicController.buildSmartRadioQueue(
        seed,
        [
          seed,
          unrelated,
          familyMatch,
          sameGenreSameArtist,
          sameGenreOther,
          featuredRelated,
        ],
        random: Random(42),
      );

      expect(queue.first.id, 'seed');
      expect(queue.length, 6);
      // Unrelated genre should be at the very end as fallback.
      expect(queue.last.id, 'metal1');
      // Artist spacing should avoid repeating Bruno Mars immediately after seed.
      expect(queue[1].artist, isNot('Bruno Mars'));

      final preferred = MusicController.buildSmartRadioQueue(
        seed,
        [seed, unrelated, sameGenreOther, sameGenreOther, familyMatch],
        playCounts: {'rnb1': 10, 'metal1': 100},
        favoriteIds: {'metal1'},
        random: Random(42),
      );
      expect(preferred.map((track) => track.id),
          ['seed', 'rnb1', 'soul1', 'metal1']);

      final lessRecent = make('rnb3', artist: 'SZA', genre: 'R&B');
      final spaced = MusicController.buildSmartRadioQueue(
        seed,
        [sameGenreOther, lessRecent, sameGenreSameArtist],
        playCounts: {'rnb1': 3, 'rnb3': 3, 'rnb2': 4},
        recentlyPlayedIds: {'rnb1'},
        random: Random(42),
      );
      expect(spaced[1].id, 'rnb3');
    });

    test('clearEmbeddedArtistCredit updates nowPlayingArtistCredit even when artist matches',
        () {
      final track = AudioTrack(
        id: 'credit-1',
        filePath: '/music/credit.flac',
        title: 'Rich Flex',
        artist: 'Drake',
        performers: const ['Drake', '21 Savage'],
        embeddedArtistCredit: 'Drake & 21 Savage',
        album: 'Her Loss',
        durationMs: 239000,
        format: 'FLAC',
        fileSizeBytes: 24000000,
        folderPath: '/music',
        dateAdded: DateTime(2026),
      );

      expect(track.nowPlayingArtistCredit, 'Drake & 21 Savage');

      final edited = track.copyWith(
        artist: 'Drake',
        performers: const [],
        clearEmbeddedArtistCredit: true,
      );
      expect(edited.nowPlayingArtistCredit, 'Drake');
      expect(edited.displayArtists, 'Drake');
    });
  });
}
