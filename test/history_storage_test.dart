import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/listening_history.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:kazu_music/services/catalog_scan_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cache size tracks downloads only and clearing preserves catalog credits and genres', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('kmusic_metadata');
    addTearDown(() => dir.delete(recursive: true));
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs, dir);
    final key = CatalogScanService.albumKey('Together', 'First');
    await storage.saveCatalogScanCache({
      'albums': {
        key: AlbumScanResult(
          releaseType: 'EP',
          genre: 'Soul',
          albumArtists: ['First', 'Second'],
          source: 'test',
          scannedAt: DateTime.now(),
        ).toJson(),
      },
      'artists': {
        CatalogScanService.artistKey('First'): ArtistGenreResult(
          genres: ['Jazz'],
          source: 'test',
          scannedAt: DateTime.now(),
        ).toJson(),
      },
    });
    await storage.saveCustomAlbumReleaseType('manual', 'Single');
    await storage.saveCustomArtistGenre('manual', 'Pop');
    final lyrics = await storage.lyricsCacheDir;
    await File('${lyrics.path}/song.user.lrc').writeAsString('my edits');
    final file = File('${lyrics.path}/song.lrc');
    await file.writeAsString('song');
    await storage.saveCacheLimit(0);
    await storage.trimDownloads({});
    expect(storage.downloadBytes.value, 4);
    await storage.saveDownloadedLyrics(file, 'new');
    expect(storage.downloadBytes.value, 3);
    await storage.removeDownload(file);
    expect(storage.downloadBytes.value, 0);
    for (final limit in [0, 100, -1]) {
      await storage.saveDownloadedLyrics(file, 'song');
      await storage.saveCacheLimit(limit);
      await storage.trimDownloads({}, clear: limit == 0);
      expect(storage.downloadBytes.value, limit == 100 ? 4 : 0);
      final reopened = StorageService(prefs, dir);
      final catalog = CatalogScanService(reopened);
      await catalog.loadCache();
      final album = catalog.getCachedAlbum('Together', 'First')!;
      expect(album.releaseType, 'EP');
      expect(album.albumArtists, ['First', 'Second']);
      expect(album.genre, 'Soul');
      expect(catalog.getCachedArtist('First')!.genres, ['Jazz']);
      expect(reopened.loadCustomAlbumReleaseType('manual'), 'Single');
      expect(reopened.loadCustomArtistGenre('manual'), 'Pop');
    }
  });

  test(
    'full cache stops scans and lowering the limit reclaims space',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('kmusic_limit');
      addTearDown(() => dir.delete(recursive: true));
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        dir,
      );
      await storage.saveCacheLimit(100);
      final file = File('${(await storage.lyricsCacheDir).path}/test.txt');
      final handle = await file.open(mode: FileMode.write);
      await handle.truncate(100 * 1024 * 1024 - 1);
      await handle.close();
      await storage.trimDownloads({});
      expect(storage.canScan, isTrue);
      final extra = File('${file.parent.path}/extra.txt');
      await storage.runDownloadScan(() async {
        expect(
          await storage.saveDownload({
            extra: [1, 2],
          }),
          isFalse,
        );
        expect(storage.scanCancelled, isTrue);
      });
      expect(extra.existsSync(), isFalse);
      await storage.trimDownloads({});
      expect(
        await storage.saveDownload({
          extra: [1],
        }),
        isTrue,
      );
      expect(storage.cacheFull, isTrue);
      await storage.saveCacheLimit(0);
      expect(storage.canScan, isTrue);
      await storage.saveDownloadedLyrics(extra, 'longer');
      await storage.saveCacheLimit(100);
      expect(await storage.trimDownloads({}), isTrue);
      expect(storage.cacheFull, isFalse);
      await storage.saveCacheLimit(-1);
      expect(await storage.trimDownloads({}), isTrue);
      expect(storage.canScan, isFalse);
      expect(file.existsSync() || extra.existsSync(), isFalse);
    },
  );
  test(
    'cache budget removes paired downloads and protects user files',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('kmusic_cache');
      addTearDown(() => dir.delete(recursive: true));
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs, dir);
      expect(storage.cacheLimitMb, 5120);
      await storage.saveCacheLimit(100);
      await storage.saveCacheLimit(-1);
      expect(storage.canScan, isFalse);
      final downloaded = File('${dir.path}/example.lrc');
      await storage.saveDownloadedLyrics(downloaded, 'lyrics');
      expect(downloaded.existsSync(), isFalse);
      expect(await storage.trimDownloads({}), isFalse);
      final canvas = await storage.canvasCacheDir;
      final lyrics = await storage.lyricsCacheDir;
      final video = File('${canvas.path}/am_tall_123abc_720.mp4');
      final manifest = File('${canvas.path}/am_tall_123abc_720.m3u8');
      final custom = File('${canvas.path}/my_cover_123.mp4');
      final pasted = File('${lyrics.path}/song.user.lrc');
      for (final file in [video, manifest, custom, pasted]) {
        await file.writeAsString('data');
      }
      await storage.saveCacheLimit(0);
      expect(StorageService(prefs, dir).cacheLimitMb, 0);
      expect(await storage.trimDownloads({}), isFalse);
      expect(trimMediaCache(dir.path, 1, {manifest.path}), isFalse);
      await storage.runDownloadScan(() async {
        expect(await storage.trimDownloads({}, clear: true), isTrue);
        expect(storage.scanCancelled, isTrue);
        expect(
          await storage.saveDownload({
            video: [1],
          }),
          isFalse,
        );
      });
      expect(video.existsSync(), isFalse);
      expect(manifest.existsSync(), isFalse);
      expect(custom.existsSync(), isTrue);
      expect(pasted.existsSync(), isTrue);
    },
  );
  test('legacy listening history survives compressed updates', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('kmusic_history');
    addTearDown(() => directory.delete(recursive: true));
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      directory,
    );
    final events = List.generate(
      110,
      (index) => PlayEvent(
        trackId: 'track',
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        durationMs: 30000,
        listenedMs: 30000,
        playedAt: DateTime.utc(2026, 1, 1, 0, index),
      ),
    );
    final file = File('${directory.path}/kazu_listening_history.json');
    final legacy = jsonEncode(events.map((event) => event.toJson()).toList());
    await file.writeAsString(legacy);

    final loaded = await storage.loadPlayHistory();
    expect(
      loaded.map((event) => event.playedAt),
      events.map((event) => event.playedAt),
    );
    await Future.wait([
      storage.savePlayHistory(loaded.take(105).toList()),
      storage.savePlayHistory(loaded),
    ]);

    expect(await file.length(), lessThan(legacy.length));
    expect((await file.readAsBytes()).take(2), [0x1f, 0x8b]);
    expect(
      (await storage.loadPlayHistory()).map((event) => event.playedAt),
      events.map((event) => event.playedAt),
    );
  });

  test('recent searches persist only the newest entries', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final storage = StorageService(preferences, Directory.systemTemp);
    final items = List.generate(
      32,
      (index) => RecentSearchItem(
        type: RecentSearchType.track,
        id: '$index',
        title: 'Song $index',
      ),
    );

    await storage.saveRecentSearches(items);

    final key = preferences.getKeys().single;
    expect(jsonDecode(preferences.getString(key)!), hasLength(25));
    expect(
      storage.loadRecentSearches().map((item) => item.id),
      items.take(25).map((item) => item.id),
    );
  });

  test(
    'cacheBreakdown tracks animated covers, lyrics and artist photos separately and clears individually',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('kmusic_cat_cache');
      addTearDown(() => dir.delete(recursive: true));
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs, dir);
      await storage.saveCacheLimit(0);

      final canvasDir = await storage.canvasCacheDir;
      final lyricsDir = await storage.lyricsCacheDir;
      final artistDir = await storage.artistCacheDir;

      final motionMp4 = File('${canvasDir.path}/am_tall_abcdef12_1080.mp4');
      final motionM3u8 = File('${canvasDir.path}/am_tall_abcdef12_1080.m3u8');
      final customCanvas = File('${canvasDir.path}/custom_video.mp4');

      final cachedLrc = File('${lyricsDir.path}/track1.lrc');
      final cachedTtml = File('${lyricsDir.path}/track2.ttml');
      final userLyrics = File('${lyricsDir.path}/track1.user.lrc');

      final artistPhoto = File('${artistDir.path}/deadbeef_v2.jpg');
      final customArtistPhoto = File('${artistDir.path}/1234abcd_v2.jpg');
      await storage.saveCustomArtistPhoto('artist_key', customArtistPhoto.path);

      await motionMp4.writeAsBytes(List<int>.filled(4000, 1));
      await motionM3u8.writeAsBytes(List<int>.filled(200, 2));
      await customCanvas.writeAsBytes(List<int>.filled(900, 3));
      await cachedLrc.writeAsBytes(List<int>.filled(1500, 4));
      await cachedTtml.writeAsBytes(List<int>.filled(500, 5));
      await userLyrics.writeAsBytes(List<int>.filled(700, 6));
      await artistPhoto.writeAsBytes(List<int>.filled(3000, 7));
      await customArtistPhoto.writeAsBytes(List<int>.filled(800, 8));

      final measured = await storage.measureDownloads();
      expect(measured, isNotNull);
      expect(measured!.animatedCovers, 4200);
      expect(measured.lyrics, 2000);
      expect(measured.artistPhotos, 3000);
      expect(measured.total, 9200);
      expect(storage.downloadBytes.value, 9200);

      // Live saveDownload / removeDownload updates only the matching category.
      final extraLyrics = File('${lyricsDir.path}/track3.txt');
      await storage.saveDownloadedLyrics(extraLyrics, 'hello');
      expect(storage.cacheBreakdown.value!.lyrics, 2005);
      expect(storage.cacheBreakdown.value!.animatedCovers, 4200);
      expect(storage.cacheBreakdown.value!.artistPhotos, 3000);
      expect(storage.downloadBytes.value, 9205);

      await storage.removeDownload(extraLyrics);
      expect(storage.cacheBreakdown.value!.lyrics, 2000);
      expect(storage.downloadBytes.value, 9200);

      // Clear animated covers only.
      expect(
        await storage.trimDownloads(
          {},
          clear: true,
          category: MediaCacheCategory.animatedCovers,
        ),
        isTrue,
      );
      expect(motionMp4.existsSync(), isFalse);
      expect(motionM3u8.existsSync(), isFalse);
      expect(customCanvas.existsSync(), isTrue);
      expect(cachedLrc.existsSync(), isTrue);
      expect(cachedTtml.existsSync(), isTrue);
      expect(artistPhoto.existsSync(), isTrue);
      expect(storage.cacheBreakdown.value!.animatedCovers, 0);
      expect(storage.cacheBreakdown.value!.lyrics, 2000);
      expect(storage.cacheBreakdown.value!.artistPhotos, 3000);
      expect(storage.downloadBytes.value, 5000);

      // Clear lyrics only (must preserve .user.lrc and artist photos).
      expect(
        await storage.trimDownloads(
          {},
          clear: true,
          category: MediaCacheCategory.lyrics,
        ),
        isTrue,
      );
      expect(cachedLrc.existsSync(), isFalse);
      expect(cachedTtml.existsSync(), isFalse);
      expect(userLyrics.existsSync(), isTrue);
      expect(artistPhoto.existsSync(), isTrue);
      expect(storage.cacheBreakdown.value!.lyrics, 0);
      expect(storage.cacheBreakdown.value!.artistPhotos, 3000);
      expect(storage.downloadBytes.value, 3000);

      // Clear artist photos only (must preserve custom protected artist photo).
      expect(
        await storage.trimDownloads(
          {},
          clear: true,
          category: MediaCacheCategory.artistPhotos,
        ),
        isTrue,
      );
      expect(artistPhoto.existsSync(), isFalse);
      expect(customArtistPhoto.existsSync(), isTrue);
      expect(storage.cacheBreakdown.value!.artistPhotos, 0);
      expect(storage.downloadBytes.value, 0);
    },
  );

  test(
    'per-category cache limits enforce budgets independently and persist in portable settings',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('kmusic_cat_limits');
      addTearDown(() => dir.delete(recursive: true));
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs, dir);

      // Fresh per-category defaults.
      expect(storage.cacheLimitMbFor(MediaCacheCategory.animatedCovers), 5120);
      expect(storage.cacheLimitMbFor(MediaCacheCategory.lyrics), 100);
      expect(storage.cacheLimitMbFor(MediaCacheCategory.artistPhotos), 500);

      final canvasDir = await storage.canvasCacheDir;
      final lyricsDir = await storage.lyricsCacheDir;
      final artistDir = await storage.artistCacheDir;

      final motion = File('${canvasDir.path}/am_tall_deadbeef_1080.mp4');
      final lyrics = File('${lyricsDir.path}/song1.lrc');
      final userLyrics = File('${lyricsDir.path}/song1.user.lrc');
      final portrait = File('${artistDir.path}/1234abcd_v2.jpg');

      await motion.writeAsBytes(List<int>.filled(4096, 1));
      await lyrics.writeAsBytes(List<int>.filled(2048, 2));
      await userLyrics.writeAsBytes(List<int>.filled(512, 3));
      await portrait.writeAsBytes(List<int>.filled(3072, 4));
      await storage.measureDownloads();

      // Disabling Lyrics clears only downloaded lyrics and blocks new lyrics
      // downloads, while animated covers and artist photos remain enabled.
      await storage.saveCategoryCacheLimit(MediaCacheCategory.lyrics, -1);
      await storage.trimDownloads({}, category: MediaCacheCategory.lyrics);
      expect(lyrics.existsSync(), isFalse);
      expect(userLyrics.existsSync(), isTrue);
      expect(motion.existsSync(), isTrue);
      expect(portrait.existsSync(), isTrue);
      expect(storage.isCategoryDisabled(MediaCacheCategory.lyrics), isTrue);
      expect(storage.canScanCategory(MediaCacheCategory.animatedCovers), isTrue);
      expect(storage.canScanCategory(MediaCacheCategory.artistPhotos), isTrue);

      final blockedLyrics = File('${lyricsDir.path}/song2.lrc');
      await storage.saveDownloadedLyrics(blockedLyrics, '[00:01.00]test');
      expect(blockedLyrics.existsSync(), isFalse);

      final allowedPortrait = File('${artistDir.path}/abcdef99_v2.jpg');
      expect(
        await storage.saveDownload({allowedPortrait: List<int>.filled(1024, 9)}),
        isTrue,
      );
      expect(allowedPortrait.existsSync(), isTrue);

      // Update other category limits and verify backup/restore round-trip.
      await storage.saveCategoryCacheLimit(
        MediaCacheCategory.animatedCovers,
        250,
      );
      await storage.saveCategoryCacheLimit(
        MediaCacheCategory.artistPhotos,
        50,
      );
      final exported = storage.portableSettings();

      SharedPreferences.setMockInitialValues({});
      final restored = StorageService(
        await SharedPreferences.getInstance(),
        dir,
      );
      await restored.restoreSettings(exported);
      expect(restored.cacheLimitMbFor(MediaCacheCategory.animatedCovers), 250);
      expect(restored.cacheLimitMbFor(MediaCacheCategory.lyrics), -1);
      expect(restored.cacheLimitMbFor(MediaCacheCategory.artistPhotos), 50);
    },
  );

  test(
    'on-demand downloads automatically evict oldest unused files in that category while background scans stop cleanly',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('kmusic_lru_evict');
      addTearDown(() => dir.delete(recursive: true));
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        dir,
      );
      await storage.saveCategoryCacheLimit(MediaCacheCategory.lyrics, 10);
      await storage.saveCategoryCacheLimit(
        MediaCacheCategory.animatedCovers,
        100,
      );
      await storage.saveCategoryCacheLimit(MediaCacheCategory.artistPhotos, 50);

      final lyricsDir = await storage.lyricsCacheDir;
      final canvasDir = await storage.canvasCacheDir;
      final artistDir = await storage.artistCacheDir;

      const mb = 1024 * 1024;
      final oldestLrc = File('${lyricsDir.path}/oldest.lrc');
      final recentLrc = File('${lyricsDir.path}/recent.lrc');
      final userLrc = File('${lyricsDir.path}/custom.user.lrc');
      final motion = File('${canvasDir.path}/am_tall_aaaa1111_1080.mp4');
      final portrait = File('${artistDir.path}/bbbb2222_v2.jpg');

      Future<void> writeSized(File file, int bytes, DateTime modified) async {
        final handle = await file.open(mode: FileMode.write);
        await handle.truncate(bytes);
        await handle.close();
        await file.setLastModified(modified);
      }

      await writeSized(oldestLrc, 6 * mb, DateTime.utc(2025, 1, 1));
      await writeSized(recentLrc, 4 * mb, DateTime.utc(2026, 1, 1));
      await writeSized(userLrc, 1 * mb, DateTime.utc(2020, 1, 1));
      await writeSized(motion, 5 * mb, DateTime.utc(2024, 1, 1));
      await writeSized(portrait, 2 * mb, DateTime.utc(2024, 1, 1));
      await storage.measureDownloads();
      expect(storage.cacheBreakdown.value!.lyrics, 10 * mb);

      // 1. Background scan must NOT thrash/evict existing cached files.
      final bgTrack = File('${lyricsDir.path}/bg.lrc');
      await storage.runDownloadScan(() async {
        expect(
          await storage.saveDownload({bgTrack: List<int>.filled(2 * mb, 1)}),
          isFalse,
        );
      }, category: MediaCacheCategory.lyrics);
      expect(bgTrack.existsSync(), isFalse);
      expect(oldestLrc.existsSync(), isTrue);

      // 2. On-demand download automatically evicts oldest.lrc (ONLY inside
      //    Lyrics), preserving recent.lrc, custom.user.lrc, animated cover, and
      //    artist photo.
      final evictedCategories = <MediaCacheCategory>[];
      storage.onCategoryEvicted = evictedCategories.add;
      final freshLrc = File('${lyricsDir.path}/fresh.lrc');
      expect(
        await storage.saveDownload({freshLrc: List<int>.filled(3 * mb, 2)}),
        isTrue,
      );
      expect(evictedCategories, [MediaCacheCategory.lyrics]);
      expect(oldestLrc.existsSync(), isFalse);
      expect(recentLrc.existsSync(), isTrue);
      expect(userLrc.existsSync(), isTrue);
      expect(motion.existsSync(), isTrue);
      expect(portrait.existsSync(), isTrue);
      expect(freshLrc.existsSync(), isTrue);
      expect(storage.cacheBreakdown.value!.lyrics, 7 * mb);

      // 3. Single item larger than the entire category limit returns false
      //    without wiping existing cache.
      final giant = File('${lyricsDir.path}/giant.lrc');
      expect(
        await storage.saveDownload({giant: List<int>.filled(11 * mb, 3)}),
        isFalse,
      );
      expect(giant.existsSync(), isFalse);
      expect(recentLrc.existsSync(), isTrue);
      expect(freshLrc.existsSync(), isTrue);

      // 4. Touching an older animated cover keeps it as MRU so the untouched
      //    newer-downloaded cover is evicted instead, and active covers stay safe.
      final favMp4 = File('${canvasDir.path}/am_tall_cccc3333_1080.mp4');
      final favM3u8 = File('${canvasDir.path}/am_tall_cccc3333_1080.m3u8');
      final oldUnusedMp4 = File('${canvasDir.path}/am_tall_dddd4444_1080.mp4');
      final oldUnusedM3u8 = File(
        '${canvasDir.path}/am_tall_dddd4444_1080.m3u8',
      );
      await writeSized(favMp4, 55 * mb, DateTime.utc(2024, 6, 1));
      await writeSized(favM3u8, 100, DateTime.utc(2024, 6, 1));
      await writeSized(oldUnusedMp4, 39 * mb, DateTime.utc(2025, 6, 1));
      await writeSized(oldUnusedM3u8, 100, DateTime.utc(2025, 6, 1));
      await storage.measureDownloads();

      // Touching favM3u8 updates both favM3u8 and sibling favMp4 to now.
      storage.touchDownload(favM3u8.path);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final incomingMp4 = File('${canvasDir.path}/am_tall_eeee5555_1080.mp4');
      final incomingM3u8 = File('${canvasDir.path}/am_tall_eeee5555_1080.m3u8');
      expect(
        await storage.saveDownload({
          incomingMp4: List<int>.filled(20 * mb, 4),
          incomingM3u8: utf8.encode('#EXTM3U\n'),
        }),
        isTrue,
      );
      expect(favMp4.existsSync(), isTrue);
      expect(favM3u8.existsSync(), isTrue);
      expect(incomingMp4.existsSync(), isTrue);
      // Oldest untouched covers (motion 5MB + oldUnused 39MB) were evicted to make room.
      expect(motion.existsSync(), isFalse);
      expect(oldUnusedMp4.existsSync(), isFalse);
      expect(oldUnusedM3u8.existsSync(), isFalse);
    },
  );
}
