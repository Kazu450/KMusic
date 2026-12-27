import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/listening_history.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cache budget removes paired downloads and protects user files',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('kmusic_cache');
      addTearDown(() => dir.delete(recursive: true));
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs, dir);
      expect(storage.cacheLimitMb, 1024);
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
      expect(trimMediaCache(dir.path, 1, {}), isTrue);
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
