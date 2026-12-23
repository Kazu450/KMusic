import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/listening_history.dart';
import 'package:kazu_music/models/playlist.dart';
import 'package:kazu_music/services/storage_service.dart';

void main() {
  group('ReplayStats & Backup', () {
    test('aggregates top tracks, artists, albums, genres, streak and peak hour',
        () {
      final now = DateTime(2026, 12, 19, 22, 0);
      final events = [
        PlayEvent(
          trackId: 't1',
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'After Hours',
          genre: 'Pop',
          durationMs: 200000,
          listenedMs: 180000,
          playedAt: DateTime(2026, 12, 17, 22, 15),
        ),
        PlayEvent(
          trackId: 't1',
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'After Hours',
          genre: 'Pop',
          durationMs: 200000,
          listenedMs: 200000,
          playedAt: DateTime(2026, 12, 18, 22, 30),
        ),
        PlayEvent(
          trackId: 't2',
          title: 'Espresso',
          artist: 'Sabrina Carpenter',
          album: "Short n' Sweet",
          genre: 'Pop',
          durationMs: 175000,
          listenedMs: 175000,
          playedAt: DateTime(2026, 12, 19, 14, 0),
        ),
        // Previous month event (should be excluded from thisMonth, included in thisYear)
        PlayEvent(
          trackId: 't3',
          title: 'Brave Shine',
          artist: 'Aimer',
          album: 'Dawn',
          genre: 'J-Pop',
          durationMs: 230000,
          listenedMs: 230000,
          playedAt: DateTime(2026, 11, 10, 9, 0),
        ),
      ];

      final monthStats = ReplayStats.compute(
        events,
        period: ReplayPeriod.thisMonth,
        now: now,
      );
      expect(monthStats.totalPlays, 3);
      expect(monthStats.uniqueSongs, 2);
      expect(monthStats.uniqueArtists, 2);
      expect(monthStats.longestStreakDays, 3);
      expect(monthStats.peakHour, 22);
      expect(monthStats.peakHourLabel, '10 PM');
      expect(monthStats.topTracks.first.title, 'Blinding Lights');
      expect(monthStats.topTracks.first.playCount, 2);
      expect(monthStats.topArtists.first.name, 'The Weeknd');
      expect(monthStats.topAlbums.first.name, 'After Hours');
      expect(monthStats.topGenres.first.name, 'Pop');

      final yearStats = ReplayStats.compute(
        events,
        period: ReplayPeriod.thisYear,
        now: now,
      );
      expect(yearStats.totalPlays, 4);
      expect(yearStats.uniqueArtists, 3);
    });

    test('round-trips backup JSON and merges duplicate events cleanly', () {
      final e1 = PlayEvent(
        trackId: 't1',
        title: 'After Hours',
        artist: 'The Weeknd',
        album: 'After Hours',
        genre: 'R&B',
        durationMs: 361000,
        listenedMs: 120000,
        playedAt: DateTime(2026, 12, 18, 20, 0),
      );
      final e1Longer = e1.copyWith(listenedMs: 361000);
      final e2 = PlayEvent(
        trackId: 't2',
        title: 'Save Your Tears',
        artist: 'The Weeknd',
        album: 'After Hours',
        durationMs: 215000,
        listenedMs: 215000,
        playedAt: DateTime(2026, 12, 19, 10, 0),
      );

      final pl = Playlist(
        id: 'pl1',
        name: 'Late Night',
        trackIds: const ['t1', 't2'],
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 18),
      );

      final raw = StorageService.encodeBackupPayload(
        history: [e1Longer, e2],
        playlists: [pl],
        favoriteIds: {'t1'},
      );
      final parsed = StorageService.parseBackupPayload(raw);
      expect(parsed, isNotNull);
      expect(parsed!.history.length, 2);
      expect(parsed.playlists.single.name, 'Late Night');
      expect(parsed.favoriteIds, {'t1'});

      final merged = ReplayStats.mergeEvents([e1], parsed.history);
      expect(merged.length, 2);
      expect(merged.first.listenedMs, 361000);
    });

    test('merges collab albums and credits featured artists in Rewind plays',
        () {
      final now = DateTime(2026, 12, 19, 20, 0);
      final events = [
        PlayEvent(
          trackId: 'ss1',
          title: 'Smokin Out The Window',
          artist: 'Bruno Mars, Anderson .Paak, Silk Sonic',
          album: 'An Evening With Silk Sonic',
          durationMs: 197000,
          listenedMs: 197000,
          playedAt: DateTime(2026, 12, 18, 18, 0),
        ),
        PlayEvent(
          trackId: 'ss2',
          title: 'After Last Night (feat. Thundercat & Bootsy Collins)',
          artist: 'Silk Sonic',
          album: 'An Evening With Silk Sonic',
          durationMs: 249000,
          listenedMs: 249000,
          playedAt: DateTime(2026, 12, 18, 18, 5),
        ),
        PlayEvent(
          trackId: 'other1',
          title: 'Luther',
          artist: 'Kendrick Lamar',
          album: 'GNX',
          durationMs: 178000,
          listenedMs: 178000,
          playedAt: DateTime(2026, 12, 19, 10, 0),
        ),
      ];

      final stats = ReplayStats.compute(
        events,
        period: ReplayPeriod.thisMonth,
        now: now,
        trackArtistsById: const {
          'other1': ['Kendrick Lamar', 'SZA'],
        },
      );

      // Both Silk Sonic tracks should merge into a single collab album.
      expect(stats.uniqueAlbums, 2);
      final silkAlbum = stats.topAlbums
          .firstWhere((a) => a.name == 'An Evening With Silk Sonic');
      expect(silkAlbum.playCount, 2);
      expect(silkAlbum.listenedMs, 197000 + 249000);

      // Every collaborating and featured artist should receive play credit.
      final byArtist = {for (final a in stats.topArtists) a.name: a};
      expect(byArtist['Silk Sonic']?.playCount, 2);
      expect(byArtist['Bruno Mars']?.playCount, 1);
      expect(byArtist['Anderson .Paak']?.playCount, 1);
      expect(byArtist['Thundercat']?.playCount, 1);
      expect(byArtist['Bootsy Collins']?.playCount, 1);
      expect(byArtist['Kendrick Lamar']?.playCount, 1);
      expect(byArtist['SZA']?.playCount, 1);

      // Top Songs should also display all credited & featured artists.
      final byTrack = {for (final t in stats.topTracks) t.trackId: t};
      expect(byTrack['other1']?.artist, 'Kendrick Lamar, SZA');
      expect(
        byTrack['ss2']?.artist,
        'Silk Sonic, Thundercat, Bootsy Collins',
      );
    });
  });
}
