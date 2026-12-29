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
}
