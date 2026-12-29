import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/models/eq_preset.dart';
import 'package:kazu_music/models/playlist.dart';
import 'package:kazu_music/services/artwork_palette_service.dart';
import 'package:kazu_music/state/music_controller.dart';

void main() {
  test('light animated covers keep a tinted gradient under controls', () {
    for (final blue in [255, 216]) {
      final palette = ArtworkPaletteService.edgeBlendPaletteFromRgba(
        [255, 248, blue, 255], 1, 1,
      );
      expect(palette.midColor.computeLuminance(), inInclusiveRange(0.22, 0.32));
      expect(palette.deepColor.computeLuminance(), inInclusiveRange(0.13, 0.21));
      expect(palette.bottomColor.computeLuminance(), inInclusiveRange(0.06, 0.12));
      if (blue == 216) {
        expect(palette.bottomColor.r, greaterThan(palette.bottomColor.b));
      }
    }
  });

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

    test('AlbumGroup prefers embedded file year over online auto-scan date', () {
      final trackWithYear = AudioTrack(
        id: 'y1',
        filePath: '/music/y1.flac',
        title: 'Song 1',
        artist: 'Artist',
        album: 'My Album',
        year: 2018,
        durationMs: 200000,
        format: 'FLAC',
        fileSizeBytes: 1000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 1, 1),
      );
      final group = AlbumGroup(
        name: 'My Album',
        artist: 'Artist',
        tracks: [trackWithYear],
        releaseDate: DateTime(2023, 5, 10),
      );
      expect(group.releaseYear, 2018);

      final manualOverride = AlbumGroup(
        name: 'My Album',
        artist: 'Artist',
        tracks: [trackWithYear],
        customReleaseYear: 2017,
        releaseDate: DateTime(2023, 5, 10),
      );
      expect(manualOverride.releaseYear, 2017);

      final fallbackOnline = AlbumGroup(
        name: 'My Album',
        artist: 'Artist',
        tracks: [trackWithYear.copyWith(clearYear: true)],
        releaseDate: DateTime(2023, 5, 10),
      );
      expect(fallbackOnline.releaseYear, 2023);
    });

    test(
      'AlbumGroup.albumArtists does not promote featured guests on partial collab albums',
      () {
        AudioTrack makeTrack({
          required String id,
          required String title,
          required List<String> albumArtists,
        }) => AudioTrack(
          id: id,
          filePath: '/music/$id.flac',
          title: title,
          artist: 'Future',
          performers: const ['Future', 'Metro Boomin', 'The Weeknd'],
          albumArtists: albumArtists,
          album: "WE STILL DON'T TRUST YOU",
          durationMs: 250000,
          format: 'FLAC',
          fileSizeBytes: 85000000,
          folderPath: '/music/wsdt',
          dateAdded: DateTime(2026, 1, 1),
        );

        // 1. Embedded ALBUMARTIST tags take priority and exclude featured guest.
        final embeddedTracks = [
          makeTrack(
            id: '1',
            title: "We Still Don't Trust You",
            albumArtists: const ['Future', 'Metro Boomin'],
          ),
          makeTrack(
            id: '2',
            title: 'All to Myself',
            albumArtists: const ['Future', 'Metro Boomin'],
          ),
          makeTrack(
            id: '3',
            title: 'Always Be My Fault',
            albumArtists: const ['Future', 'Metro Boomin'],
          ),
        ];
        final withEmbedded = AlbumGroup(
          name: "WE STILL DON'T TRUST YOU",
          artist: 'Future',
          tracks: embeddedTracks,
          detectedAlbumArtists: const ['Some Online Override'],
        );
        expect(withEmbedded.albumArtists, ['Future', 'Metro Boomin']);
        expect(withEmbedded.displayArtist, 'Future, Metro Boomin');
        expect(
          withEmbedded.artistIds,
          containsAll([
            AudioTrack.legacyArtistId('Future'),
            AudioTrack.legacyArtistId('Metro Boomin'),
          ]),
        );
        expect(
          withEmbedded.artistIds,
          isNot(contains(AudioTrack.legacyArtistId('The Weeknd'))),
        );

        // 2. When files lack ALBUMARTIST, verified catalog albumArtists apply.
        final untaggedTracks = [
          makeTrack(id: '1', title: "We Still Don't Trust You", albumArtists: const []),
          makeTrack(id: '2', title: 'All to Myself', albumArtists: const []),
          makeTrack(id: '3', title: 'Always Be My Fault', albumArtists: const []),
        ];
        final withCatalog = AlbumGroup(
          name: "WE STILL DON'T TRUST YOU",
          artist: 'Future',
          tracks: untaggedTracks,
          detectedAlbumArtists: const ['Future', 'Metro Boomin'],
        );
        expect(withCatalog.albumArtists, ['Future', 'Metro Boomin']);
        expect(
          withCatalog.artistIds,
          isNot(contains(AudioTrack.legacyArtistId('The Weeknd'))),
        );

        // 3. Offline with no ALBUMARTIST and no scan must NOT promote performers/guests.
        final offlineOnly = AlbumGroup(
          name: "WE STILL DON'T TRUST YOU",
          artist: 'Future',
          tracks: untaggedTracks,
        );
        expect(offlineOnly.albumArtists, ['Future']);
        expect(
          offlineOnly.albumArtists,
          isNot(contains('The Weeknd')),
        );

        // 4. Single-artist ALBUMARTIST ("Future") is enriched with verified
        // collab partner ("Metro Boomin") when that partner is also on the
        // local tracks, while still excluding featured guest ("The Weeknd").
        final singleTagTracks = [
          makeTrack(
            id: '1',
            title: "We Still Don't Trust You",
            albumArtists: const ['Future'],
          ),
          makeTrack(
            id: '2',
            title: 'All to Myself',
            albumArtists: const ['Future'],
          ),
          makeTrack(
            id: '3',
            title: 'Always Be My Fault',
            albumArtists: const ['Future'],
          ),
        ];
        final enrichedCollab = AlbumGroup(
          name: "WE STILL DON'T TRUST YOU",
          artist: 'Future',
          tracks: singleTagTracks,
          detectedAlbumArtists: const ['Future', 'Metro Boomin'],
        );
        expect(enrichedCollab.albumArtists, ['Future', 'Metro Boomin']);
        expect(
          enrichedCollab.artistIds,
          containsAll([
            AudioTrack.legacyArtistId('Future'),
            AudioTrack.legacyArtistId('Metro Boomin'),
          ]),
        );
        expect(
          enrichedCollab.artistIds,
          isNot(contains(AudioTrack.legacyArtistId('The Weeknd'))),
        );

        // User-edited custom ALBUMARTIST is NOT overridden by catalog scan.
        final customEdited = AlbumGroup(
          name: "WE STILL DON'T TRUST YOU",
          artist: 'Custom Name',
          tracks: [
            makeTrack(
              id: '1',
              title: "We Still Don't Trust You",
              albumArtists: const ['Custom Name'],
            ),
          ],
          detectedAlbumArtists: const ['Future', 'Metro Boomin'],
        );
        expect(customEdited.albumArtists, ['Custom Name']);

        // 5. AudioTrack JSON round-trips albumArtists cleanly.
        final restored = AudioTrack.fromJson(embeddedTracks.first.toJson());
        expect(restored.albumArtists, ['Future', 'Metro Boomin']);
      },
    );

    test(
      'buildRandomQueue puts seed first, shuffles remaining playable tracks, and scopes to pool',
      () {
        AudioTrack makeTrack(String id, String artist, {String path = '/m'}) =>
            AudioTrack(
              id: id,
              filePath: path.isEmpty ? '' : '$path/$id.flac',
              title: 'Song $id',
              artist: artist,
              album: 'Album $artist',
              durationMs: 180000,
              format: 'FLAC',
              fileSizeBytes: 10000000,
              folderPath: '/m',
              dateAdded: DateTime(2026, 12, 26),
            );

        final artistTracks = [
          makeTrack('a1', 'Artist A'),
          makeTrack('a2', 'Artist A'),
          makeTrack('a3', 'Artist A'),
          makeTrack('a4', 'Artist A'),
          makeTrack('a5', 'Artist A'),
          makeTrack('a6', 'Artist A'),
        ];
        final otherTracks = [
          makeTrack('b1', 'Artist B'),
          makeTrack('b2', 'Artist B'),
          makeTrack('empty', 'Artist A', path: ''),
        ];

        // Scoped to artist pool: excludes other artists, unplayable tracks, and duplicates.
        final q1 = MusicController.buildRandomQueue(
          artistTracks[2],
          [...artistTracks, artistTracks[1], otherTracks.last],
          random: Random(1),
        );
        final q2 = MusicController.buildRandomQueue(
          artistTracks[2],
          artistTracks,
          random: Random(42),
        );

        expect(q1.first.id, 'a3');
        expect(q2.first.id, 'a3');
        expect(q1.map((t) => t.id).toSet(), {'a1', 'a2', 'a3', 'a4', 'a5', 'a6'});
        expect(q1.length, 6);
        expect(q1.every((t) => t.artist == 'Artist A'), isTrue);
        expect(q1.map((t) => t.id).toList(), isNot(equals(q2.map((t) => t.id).toList())));

        // Full library pool includes all playable tracks from all artists.
        final full = MusicController.buildRandomQueue(
          artistTracks[0],
          [...artistTracks, ...otherTracks],
          random: Random(7),
        );
        expect(full.first.id, 'a1');
        expect(full.length, 8);
        expect(full.any((t) => t.id == 'b1'), isTrue);
        expect(full.any((t) => t.id == 'empty'), isFalse);

        // Large libraries are capped at max 75 songs (seed + 74 random tracks).
        final largeLibrary = List.generate(
          120,
          (i) => makeTrack('t$i', 'Artist ${i % 10}'),
        );
        final capped = MusicController.buildRandomQueue(
          largeLibrary[5],
          largeLibrary,
          random: Random(99),
        );
        expect(capped.first.id, 't5');
        expect(capped.length, MusicController.maxRandomQueueLength);
        expect(capped.length, 75);
        expect(capped.map((t) => t.id).toSet().length, 75);
      },
    );

    test(
      'ArtworkPaletteService preserves exact dark blue/black colors without violet shift and reads true bottom edge RGB',
      () {
        // Near-black #010001 must stay near-black (not explode to violet via HSL).
        expect(
          ArtworkPaletteService.ensureReadableDarkSingleColor(
            const Color(0xFF010001),
          ),
          const Color(0xFF010001),
        );
        // Dark blue #04081E stays byte-for-byte exact.
        expect(
          ArtworkPaletteService.ensureReadableDarkSingleColor(
            const Color(0xFF04081E),
          ),
          const Color(0xFF04081E),
        );
        // Pure white scales linearly to neutral gray readable behind white text.
        final whiteScaled = ArtworkPaletteService.ensureReadableDarkSingleColor(
          const Color(0xFFFFFFFF),
        );
        expect(whiteScaled.computeLuminance(), lessThanOrEqualTo(0.145));
        expect((whiteScaled.r - whiteScaled.g).abs(), lessThan(0.01));
        expect((whiteScaled.g - whiteScaled.b).abs(), lessThan(0.01));

        // 16x16 cover: bright violet in the upper center, dark blue (10, 24, 58)
        // along the bottom strip. Bottom edge sampler must return exact dark blue.
        const w = 16;
        const h = 16;
        final rgba = List<int>.filled(w * h * 4, 0);
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final i = (y * w + x) * 4;
            final isBottom = y >= 11;
            rgba[i] = isBottom ? 10 : 180; // R
            rgba[i + 1] = isBottom ? 24 : 40; // G
            rgba[i + 2] = isBottom ? 58 : 220; // B
            rgba[i + 3] = 255; // A
          }
        }
        final edge = ArtworkPaletteService.dominantBottomEdgeColorFromRgba(
          rgba,
          w,
          h,
        );
        expect((edge.r * 255).round(), 10);
        expect((edge.g * 255).round(), 24);
        expect((edge.b * 255).round(), 58);
      },
    );

    test(
      'edgeBlendPaletteFromRgba extracts distinct left/center/right bottom tones and deepens smoothly toward black',
      () {
        // 30x40 tall frame: bright sky blue across top 75%, distinct warm dark
        // left (26, 20, 18), warm brown center (92, 72, 62), and olive right
        // (64, 70, 54) along the bottom strip.
        const w = 30;
        const h = 40;
        final rgba = List<int>.filled(w * h * 4, 0);
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final i = (y * w + x) * 4;
            if (y < 30) {
              rgba[i] = 110;
              rgba[i + 1] = 180;
              rgba[i + 2] = 235;
            } else if (x < 10) {
              rgba[i] = 26;
              rgba[i + 1] = 20;
              rgba[i + 2] = 18;
            } else if (x < 20) {
              rgba[i] = 92;
              rgba[i + 1] = 72;
              rgba[i + 2] = 62;
            } else {
              rgba[i] = 64;
              rgba[i + 1] = 70;
              rgba[i + 2] = 54;
            }
            rgba[i + 3] = 255;
          }
        }

        final palette = ArtworkPaletteService.edgeBlendPaletteFromRgba(
          rgba,
          w,
          h,
        );
        // Must ignore the blue sky top and preserve left/center/right differences.
        expect(palette.centerEdge.b, lessThan(palette.centerEdge.r));
        expect(palette.leftEdge.computeLuminance(),
            lessThan(palette.centerEdge.computeLuminance()));
        expect(palette.rightEdge.g, greaterThan(palette.rightEdge.b));

        // Vertical cascade must smoothly darken from centerEdge -> mid -> deep -> bottom.
        expect(
          palette.midColor.computeLuminance(),
          lessThan(palette.centerEdge.computeLuminance()),
        );
        expect(
          palette.deepColor.computeLuminance(),
          lessThan(palette.midColor.computeLuminance()),
        );
        expect(
          palette.bottomColor.computeLuminance(),
          lessThan(palette.deepColor.computeLuminance()),
        );
        // Smooth interpolation works cleanly.
        final half = EdgeBlendPalette.lerp(
          palette,
          EdgeBlendPalette.fallback,
          0.5,
        );
        expect(half.midColor, isNot(palette.midColor));
      },
    );
  });
}
