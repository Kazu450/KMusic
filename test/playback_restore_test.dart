import 'dart:async';

import 'package:kazu_music/screens/search_screen.dart';

import 'package:kazu_music/screens/home_screen.dart';
import 'package:kazu_music/screens/playlist_detail_screen.dart';

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/services/catalog_scan_service.dart';

import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:kazu_music/main.dart' show KMusicApp, kAudioServiceConfig;
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/models/listening_history.dart';
import 'package:kazu_music/screens/album_detail_screen.dart';
import 'package:kazu_music/screens/artist_detail_screen.dart';
import 'package:kazu_music/screens/collection_detail_screen.dart';
import 'package:kazu_music/screens/home_shell.dart';
import 'package:kazu_music/widgets/mini_player.dart';
import 'package:kazu_music/screens/library_screen.dart';
import 'package:kazu_music/screens/listening_history_screen.dart';
import 'package:kazu_music/screens/now_playing_screen.dart';
import 'package:kazu_music/widgets/animated_artwork_canvas.dart';
import 'package:kazu_music/widgets/synced_lyrics_view.dart';
import 'package:kazu_music/screens/onboarding_screen.dart';
import 'package:kazu_music/screens/settings_screen.dart';
import 'package:kazu_music/screens/replay_screen.dart';
import 'package:kazu_music/services/audio_handler.dart';
import 'package:kazu_music/services/library_scanner.dart';
import 'package:kazu_music/services/lyrics_service.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:kazu_music/state/music_controller.dart';
import 'package:kazu_music/theme/app_theme.dart';
import 'package:kazu_music/theme/app_tokens.dart';
import 'package:kazu_music/widgets/queue_sheet.dart';
import 'package:kazu_music/widgets/track_tile.dart';
import 'package:kazu_music/widgets/playback_buttons.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cache changes skip completed items and imports scan new files only',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('km_incremental');
      addTearDown(() => dir.delete(recursive: true));
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        dir,
      );
      await storage.saveTagSchemaVersion(
        StorageService.currentTagSchemaVersion,
      );
      await storage.saveCacheLimit(-1);
      final track = AudioTrack(
        id: 'old',
        filePath: (await File('${dir.path}/old.mp3').writeAsBytes([1])).path,
        title: 'Old',
        artist: 'Known',
        album: 'Existing',
        durationMs: 60000,
        format: 'MP3',
        fileSizeBytes: 1,
        folderPath: dir.path,
        dateAdded: DateTime(2026),
      );
      await storage.saveTracks([track]);
      final now = DateTime.now();
      await storage.saveCatalogScanCache({
        'albums': {
          'existing::known': AlbumScanResult(
            releaseType: 'Album',
            source: 'itunes',
            scannedAt: now,
            releaseTypeScanVersion:
                CatalogScanService.currentReleaseTypeScanVersion,
            animatedArtworkChecked: true,
            animatedArtworkQuality:
                StorageService.defaultAnimatedArtworkQuality,
            animatedArtworkVersion:
                CatalogScanService.currentAnimatedArtworkVersion,
          ).toJson(),
        },
        'artists': {
          'known': ArtistGenreResult(
            genres: ['Pop'],
            source: 'itunes',
            scannedAt: now,
            imageVersion: CatalogScanService.currentArtistImageVersion,
            videoProfileChecked: true,
            videoProfileVersion: CatalogScanService.currentArtistVideoVersion,
          ).toJson(),
        },
      });
      final urls = <Uri>[];
      final catalog = CatalogScanService(
        storage,
        client: MockClient((req) async {
          urls.add(req.url);
          return http.Response('{"results":[]}', 200);
        }),
      );
      final scanner = _RecordingFolderScanner(storage);
      final controller = _MetadataController(
        storage,
        catalog,
        scanner: scanner,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.firstScan.future.timeout(const Duration(seconds: 5));
      Future<void> finish() async {
        for (var i = 0; i < 250 && controller.isScanningCatalog; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(controller.isScanningCatalog, isFalse);
        await catalog.flushChanges();
      }

      await controller.setCacheLimit(100);
      await finish();
      expect(controller.scans.length, 2);
      expect(urls, isEmpty);
      final path = (await File('${dir.path}/fresh.mp3').writeAsBytes([1])).path;
      scanner.imported = [
        track,
        track.copyWith(
          id: 'new',
          filePath: path,
          title: 'Fresh',
          artist: 'New Artist',
          album: 'Fresh Album',
        ),
      ];
      expect(await controller.importAudioFiles(), 1);
      await finish();
      expect(controller.scans.last, {path});
      expect(
        urls.any(
          (uri) =>
              uri.queryParameters['term']?.contains('Fresh Album') ?? false,
        ),
        isTrue,
      );
      expect(await controller.importAudioFiles(), 0);
      expect(controller.scans.length, 3);
      final requests = urls.length;
      await controller.autoScanCatalog();
      expect(
        urls.length,
        requests,
        reason: 'Skip completed entries and recent misses',
      );
    },
  );
  for (final limit in [-1, 100]) {
    test(
      'metadata scans without media downloads when cache limit is $limit',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dir = await Directory.systemTemp.createTemp('km_meta_scan');
        addTearDown(() => dir.delete(recursive: true));
        final storage = StorageService(
          await SharedPreferences.getInstance(),
          dir,
        );
        await storage.saveCacheLimit(limit);
        await storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
        if (limit > 0) {
          final targets = [
            File('${(await storage.canvasCacheDir).path}/am_tall_deadbeef_1080.mp4'),
            File('${(await storage.artistCacheDir).path}/deadbeef_v2.jpg'),
            File('${(await storage.lyricsCacheDir).path}/full.txt'),
          ];
          for (final target in targets) {
            final file = await target.open(mode: FileMode.write);
            await file.truncate(limit * 1024 * 1024);
            await file.close();
          }
        }
        final song = await File('${dir.path}/song.mp3').writeAsBytes([1]);
        await storage.saveTracks([
          AudioTrack(
            id: 'test',
            filePath: song.path,
            title: 'Example',
            artist: 'Future',
            album: "WE STILL DON'T TRUST YOU",
            durationMs: 100000,
            format: 'MP3',
            fileSizeBytes: 1,
            folderPath: dir.path,
            dateAdded: DateTime.utc(2025),
          ),
        ]);
        final urls = <Uri>[];
        final client = MockClient((request) async {
          final uri = request.url;
          urls.add(uri);
          if (uri.host != 'itunes.apple.com') return http.Response('{}', 404);
          final artist = uri.queryParameters['entity'] == 'musicArtist';
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                if (artist)
                  {
                    'artistName': uri.queryParameters['term'],
                    'primaryGenreName': 'Rap',
                  }
                else
                  {
                    'collectionName': "WE STILL DON'T TRUST YOU",
                    'artistName': 'Future & Metro Boomin',
                    'trackCount': 25,
                    'primaryGenreName': 'Hip-Hop/Rap',
                    'releaseDate': '2024-04-12T07:00:00Z',
                  },
              ],
            }),
            200,
          );
        });
        final catalog = CatalogScanService(storage, client: client);
        final controller = _MetadataController(storage, catalog);
        addTearDown(controller.dispose);
        await controller.initialize();
        await controller.firstScan.future.timeout(const Duration(seconds: 5));
        expect(storage.canScan, isFalse);
        final album = catalog.getCachedAlbum(
          "WE STILL DON'T TRUST YOU",
          'Future',
        );
        expect(album?.releaseType, 'Album');
        expect(album?.genre, 'Hip-Hop/Rap');
        expect(album?.albumArtists, ['Future', 'Metro Boomin']);
        expect(catalog.getCachedArtist('Future')?.genres, ['Rap']);
        expect(catalog.getCachedArtist('Metro Boomin')?.genres, ['Rap']);
        final count = urls.length;
        await controller.autoScanCatalog();
        expect(urls.length, count);
        await controller.autoScanCatalog(forceRefresh: true);
        expect(urls.length, greaterThan(count));
        expect(
          urls.every(
            (url) => ['itunes.apple.com', 'musicbrainz.org'].contains(url.host),
          ),
          isTrue,
        );
        expect(
          urls
              .where((url) => url.queryParameters['entity'] == 'musicArtist')
              .every((url) => url.queryParameters['limit'] == '5'),
          isTrue,
        );
        expect(
          storage.downloadBytes.value,
          limit > 0 ? 3 * 100 * 1024 * 1024 : 0,
        );
      },
    );
  }

  test(
    'device scan uses only saved folders when folders are selected',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'kmusic-scan-scope',
      );
      addTearDown(() => directory.delete(recursive: true));
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        directory,
      );
      final selected = ['${directory.path}/chosen'];
      await storage.saveWatchedFolders(selected);
      final scanner = _RecordingFolderScanner(storage);
      final controller = _LocalMusicController(
        storage,
        _RestoringAudioHandler(),
        scanner: scanner,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(await controller.scanDeviceMusic(), 0);
      expect(scanner.scanned, selected);
      expect(scanner.defaultLookups, 0);
    },
  );

  test('audio specs default to on and an explicit opt-out persists', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs, Directory.systemTemp);
    expect(storage.loadShowPlayerAudioSpecs(), isTrue);
    await storage.saveShowPlayerAudioSpecs(false);
    expect(
      StorageService(prefs, Directory.systemTemp).loadShowPlayerAudioSpecs(),
      isFalse,
    );
  });

  test('album color for the mini player defaults on and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs, Directory.systemTemp);
    expect(storage.loadColorMiniPlayer(), isTrue);
    await storage.saveColorMiniPlayer(false);
    expect(
      StorageService(prefs, Directory.systemTemp).loadColorMiniPlayer(),
      isFalse,
    );
  });

  for (final failFirstPlay in [false, true]) {
    test(
      failFirstPlay
          ? 'reopening recovers a disconnected player without a second tap'
          : 'reopening during task removal reloads the same queue before Play',
      () async {
        const sessionChannel = MethodChannel('com.ryanheise.audio_session');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          sessionChannel,
          (call) async => call.method == 'setActive' ? true : null,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(sessionChannel, null),
        );

        final player = _LifecyclePlayer();
        final handler = KazuAudioHandler(player: player);
        addTearDown(handler.disposeHandler);
        final track = AudioTrack(
          id: 'local',
          filePath: '/music/local.mp3',
          title: 'Local song',
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
          format: 'MP3',
          fileSizeBytes: 1024,
          folderPath: '/music',
          dateAdded: DateTime.utc(2021),
        );
        const position = Duration(seconds: 12);
        await handler.playTrackList(
          [track],
          initialPosition: position,
          autoPlay: false,
        );
        expect(player.loadCalls, 1);

        final persistQueue = Completer<void>();
        handler.onBeforeTaskRemoved = () => persistQueue.future;
        player.failNextPlay = failFirstPlay;
        final removal = handler.onTaskRemoved();
        final reopenedPlay = handler.play();
        expect(player.playCalls, 0);

        persistQueue.complete();
        await removal;
        await reopenedPlay;
        if (failFirstPlay) {
          await player.recoveredPlay.future.timeout(const Duration(seconds: 5));
        }
        expect(player.stopCalls, failFirstPlay ? 2 : 1);
        expect(player.loadCalls, failFirstPlay ? 3 : 2);
        expect(player.playCalls, failFirstPlay ? 2 : 1);
        expect(player.position, position);
        expect(handler.currentTrack?.id, track.id);
        expect(handler.hasLoadedAudio, isTrue);
      },
    );
  }

  for (final stalledVolume in [false, true]) {
    test(
      stalledVolume
          ? 'a stalled startup volume command clears loading and permits retry'
          : 'a paused preload cannot stay buffering indefinitely',
      () async {
        const sessionChannel = MethodChannel('com.ryanheise.audio_session');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          sessionChannel,
          (call) async => call.method == 'setActive' ? true : null,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(sessionChannel, null),
        );

        final player = _LifecyclePlayer()
          ..stallAfterPreload = stalledVolume
          ..bufferAfterPreload = !stalledVolume;
        final handler = KazuAudioHandler(
          player: player,
          startupCommandTimeout: const Duration(milliseconds: 40),
        );
        addTearDown(handler.disposeHandler);
        AudioTrack track(String id) => AudioTrack(
          id: id,
          filePath: '/music/$id.mp3',
          title: id,
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
          format: 'MP3',
          fileSizeBytes: 1024,
          folderPath: '/music',
          dateAdded: DateTime.utc(2021),
        );
        const savedPosition = Duration(seconds: 12);
        await expectLater(
          handler.playTrackList(
            [track('first'), track('second')],
            initialIndex: 1,
            initialPosition: savedPosition,
            autoPlay: false,
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.idle,
        );
        expect(handler.isMutatingQueue, isFalse);
        expect(handler.currentTrack?.id, 'second');

        await handler.play();
        expect(player.loadCalls, 2);
        expect(player.playCalls, 1);
        expect(handler.currentTrack?.id, 'second');
        expect(handler.livePosition, savedPosition);
      },
    );
  }

  Future<({MusicController controller, _RestoringAudioHandler handler})>
  setupQueue({
    List<PlayEvent> history = const [],
    int durationMs = 180000,
    bool genres = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('kazu-restore-');
    addTearDown(() => directory.delete(recursive: true));
    final storage = StorageService(
      await SharedPreferences.getInstance(),
      directory,
    );
    final tracks = <AudioTrack>[];
    for (final id in ['older', 'active']) {
      final file = File('${directory.path}/$id.mp3');
      await file.writeAsBytes([0]);
      tracks.add(
        AudioTrack(
          id: id,
          filePath: file.path,
          title: genres && id == 'active' ? 'Rock in the title' : id,
          artist: 'Unknown Artist',
          album: genres ? id : 'Unknown Album',
          genre: genres ? (id == 'older' ? 'Rock' : 'Pop') : null,
          durationMs: durationMs,
          format: 'MP3',
          fileSizeBytes: 1,
          folderPath: directory.path,
          dateAdded: DateTime.utc(2021),
        ),
      );
    }
    await storage.saveTracks(tracks);
    await storage.savePlayHistory(history);
    await storage.saveAutoFetchLyrics(false);
    await storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion);
    await storage.saveQueueState(
      trackIds: tracks.map((track) => track.id).toList(),
      index: 1,
      positionMs: 12000,
    );
    final handler = _RestoringAudioHandler();
    final controller = _LocalMusicController(storage, handler);
    addTearDown(() async {
      controller.dispose();
      // Wait for the final checkpoint before deleting the test directory.
      await storage.loadPlayHistory();
    });
    return (controller: controller, handler: handler);
  }

  test('private plays do not count, and filters preserve the index', () async {
    final (:controller, :handler) = await setupQueue(durationMs: 45000);
    handler.finishLoad.complete();
    await controller.initialize();
    final count = controller.allTracks.length;
    expect(count, greaterThan(0));
    await controller.setOption('private', true);
    handler.playing.add(true);
    for (int i = 0; i <= 35; i++) {
      handler.positions.add(Duration(seconds: i));
    }
    expect(controller.playHistory, isEmpty);
    await controller.setOption('private', false);
    handler.positions.add(const Duration(seconds: 36));
    expect(controller.playHistory, isEmpty);
    await controller.setOption('minimum', 60);
    expect(controller.allTracks, isEmpty);
    await controller.setOption('minimum', 30);
    expect(controller.allTracks, hasLength(count));
  });

  test(
    'Rewind tracks live progress, checkpoints, pause and task removal',
    () async {
      final (:controller, :handler) = await setupQueue();
      handler.finishLoad.complete();
      await controller.initialize();
      final storage = (controller as _LocalMusicController).storage;
      handler.playing.add(true);
      void trace(int start, int end) {
        for (var i = start; i <= end; i++) {
          handler.positions.add(Duration(seconds: i));
        }
      }

      trace(0, 80);
      expect(
        controller.replayStatsFor(ReplayPeriod.allTime).totalListenedMs,
        80000,
      );
      expect((await storage.loadPlayHistory()).single.listenedMs, 60000);
      handler.playing.add(false);
      expect((await storage.loadPlayHistory()).single.listenedMs, 80000);
      handler.playing.add(true);
      trace(80, 91);
      await handler.onBeforeTaskRemoved!();
      expect((await storage.loadPlayHistory()).single.listenedMs, 91000);
    },
  );

  test('Rewind keeps seeks in one play and excludes skipped time', () async {
    final (:controller, :handler) = await setupQueue();
    handler.finishLoad.complete();
    await controller.initialize();
    final storage = (controller as _LocalMusicController).storage;
    handler.playing.add(true);
    void trace(int start, int end) {
      for (var i = start; i <= end; i++) {
        handler.positions.add(Duration(seconds: i));
      }
    }

    trace(12, 41);
    await handler.seek(const Duration(seconds: 44));
    expect(controller.playHistory, isEmpty);
    trace(44, 55);
    await controller.seekTo(const Duration(seconds: 12));
    trace(12, 47);
    handler.playing.add(false);
    expect((await storage.loadPlayHistory()).single.listenedMs, 75000);
  });

  test('turning private listening on saves only the public part', () async {
    final (:controller, :handler) = await setupQueue();
    handler.finishLoad.complete();
    await controller.initialize();
    handler.playing.add(true);
    for (var i = 0; i <= 40; i++) {
      handler.positions.add(Duration(seconds: i));
    }
    await controller.setOption('private', true);
    for (var i = 41; i <= 90; i++) {
      handler.positions.add(Duration(seconds: i));
    }
    await controller.setOption('private', false);
    for (var i = 90; i <= 119; i++) {
      handler.positions.add(Duration(seconds: i));
    }
    handler.playing.add(false);
    final storage = (controller as _LocalMusicController).storage;
    expect((await storage.loadPlayHistory()).single.listenedMs, 40000);
  });

  test('natural completions count exact 30 second loops separately', () async {
    final (:controller, :handler) = await setupQueue(durationMs: 30000);
    handler.finishLoad.complete();
    await controller.initialize();
    handler.playing.add(true);
    for (var loop = 0; loop < 2; loop++) {
      for (var i = 0; i < 30; i++) {
        handler.positions.add(Duration(seconds: i));
      }
      handler.positions.add(const Duration(milliseconds: 29980));
      expect(controller.playHistory.length, loop);
      handler.onNaturalEnd!(
        handler.currentTrack!.id,
        const Duration(seconds: 30),
      );
    }
    final storage = (controller as _LocalMusicController).storage;
    expect((await storage.loadPlayHistory()).map((e) => e.listenedMs), [
      30000,
      30000,
    ]);
  });

  test(
    'delayed position updates count elapsed playback but ignore jumps',
    () async {
      final (:controller, :handler) = await setupQueue();
      handler.finishLoad.complete();
      await controller.initialize();
      handler.playing.add(true);
      for (var i = 0; i <= 26; i++) {
        handler.positions.add(Duration(seconds: i));
      }
      handler.positions.add(const Duration(seconds: 76));
      expect(controller.playHistory, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 4100));
      handler.positions.add(const Duration(milliseconds: 80100));
      handler.playing.add(false);
      final storage = (controller as _LocalMusicController).storage;
      expect((await storage.loadPlayHistory()).single.listenedMs, 30100);
    },
  );

  for (final duration in [20000, 45000]) {
    test('play history requires 30 seconds for a $duration ms track', () async {
      final (:controller, :handler) = await setupQueue(durationMs: duration);
      handler.finishLoad.complete();
      await controller.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      handler.playing.add(true);
      void sample(int seconds) =>
          handler.positions.add(Duration(seconds: seconds));
      sample(0);
      for (var i = 1; i <= 29; i++) {
        sample(i % (duration ~/ 1000));
      }
      expect(controller.playHistory, isEmpty);
      sample(30 % (duration ~/ 1000));
      expect(controller.playHistory, hasLength(duration < 30000 ? 0 : 1));
      if (duration >= 30000) {
        final storage = (controller as _LocalMusicController).storage;
        for (
          var retry = 0;
          retry < 100 && (await storage.loadPlayHistory()).isEmpty;
          retry++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect((await storage.loadPlayHistory()).single.listenedMs, 30000);
      }
      sample(31 % (duration ~/ 1000));
      expect(controller.playHistory, hasLength(duration < 30000 ? 0 : 1));
    });
  }

  test(
    'custom genre colors ignore spacing, capitalization and other genres',
    () {
      final custom = SearchScreenState.genreColor('Midnight Jazz');
      for (final name in [
        'Rock',
        'Pop',
        'Jazz',
        '自作曲',
        'My Favorites',
        'Ambient',
        'Électro',
      ]) {
        expect(
          SearchScreenState.genreColor(name).computeLuminance(),
          lessThanOrEqualTo(.18),
        );
      }
      expect(SearchScreenState.genreColor('  MIDNIGHT   jazz '), custom);
    },
  );
  testWidgets('genre tiles have distinct colors that survive opening a genre', (
    tester,
  ) async {
    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue(genres: true);
      handler.finishLoad.complete();
      await controller.initialize();
      return controller;
    }))!;
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const Scaffold(body: SearchScreen()),
        ),
      ),
    );
    Color shade(String label) {
      final tile = tester.widget<Container>(
        find
            .ancestor(of: find.text(label), matching: find.byType(Container))
            .first,
      );
      return (tile.decoration! as BoxDecoration).color!;
    }

    final rock = shade('Rock');
    expect(rock, isNot(shade('Pop')));
    await tester.tap(find.text('Rock'));
    await tester.pumpAndSettle();
    expect(find.byType(TrackTile), findsOneWidget);
    expect(tester.widget<TrackTile>(find.byType(TrackTile)).track.id, 'older');
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Back to genres'));
    await tester.pumpAndSettle();
    expect(shade('Rock'), rock);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const Scaffold(body: SearchScreen()),
        ),
      ),
    );
    expect(shade('Rock'), rock);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('submitted search filters and resets when the query changes', (
    tester,
  ) async {
    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue();
      handler.finishLoad.complete();
      await controller.initialize();
      await controller.createPlaylist(
        'Active playlist',
        initialTrackIds: ['active'],
      );
      return controller;
    }))!;
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const Scaffold(body: SearchScreen()),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'active');
    await tester.pump();
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(5));
    Finder chip(String name) => find.widgetWithText(ChoiceChip, name);
    await tester.tap(chip('Playlists'));
    await tester.pumpAndSettle();
    expect(find.text('Active playlist'), findsOneWidget);
    expect(find.byType(TrackTile), findsNothing);
    await tester.tap(chip('Artists'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No results'), findsOneWidget);
    await tester.tap(chip('Songs'));
    await tester.pumpAndSettle();
    expect(find.byType(TrackTile), findsOneWidget);
    expect(find.text('Active playlist'), findsNothing);
    await tester.enterText(find.byType(TextField), 'older');
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home opens a generated mix without creating a saved playlist', (
    tester,
  ) async {
    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue();
      handler.finishLoad.complete();
      await controller.initialize();
      return controller;
    }))!;
    final before = controller.playlists.length;
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const Scaffold(body: HomeScreen()),
        ),
      ),
    );
    await tester.ensureVisible(find.text('On Repeat'));
    await tester.pump();
    final subtitle = controller.madeForYou.first.subtitle;
    expect(find.text(subtitle), findsNothing);
    await tester.tap(find.text('On Repeat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text(subtitle), findsOneWidget);
    expect(find.byType(PlaylistDetailScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.text('active'),
      ),
      findsNothing,
    );
    expect(find.textContaining('Play a song to get started'), findsOneWidget);
    expect(find.text('Browse library'), findsNothing);
    expect(controller.playlists.length, before);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Settings categories open, return to the list and hide disabled cache size',
    (tester) async {
      final controller = (await tester.runAsync(() async {
        final setup = await setupQueue();
        await setup.controller.setCacheLimit(-1);
        return setup.controller;
      }))!;
      controller.cacheUsage.value = 5242880;
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );
      expect(find.text('Cache limit'), findsNothing);
      await tester.ensureVisible(find.text('Downloads & storage'));
      await tester.tap(find.text('Downloads & storage'));
      await tester.pumpAndSettle();
      expect(find.text('Cache limit'), findsNothing);
      expect(find.text('Animated covers'), findsOneWidget);
      expect(find.text('Lyrics'), findsOneWidget);
      expect(find.text('Artist photos'), findsOneWidget);
      expect(find.text('Disabled'), findsNWidgets(3));
      expect(find.textContaining('5.0 MB'), findsNothing);
      expect(find.textContaining('Calculating size'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Downloads & storage'), findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      for (final entry in {
        'Playback': 'Crossfade',
        'Appearance': 'Animated Artwork Canvas',
        'Lyrics': 'Lyrics font size',
        'Music library': 'Scan device music',
        'Rewind & backup': 'Listening History',
      }.entries) {
        await tester.ensureVisible(find.text(entry.key));
        await tester.tap(find.text(entry.key));
        await tester.pumpAndSettle();
        expect(find.text(entry.value), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'Downloads & storage puts per-category cache limits and clear actions on animated covers, lyrics and artist photos',
    (tester) async {
      late Directory dir;
      late File motionFile;
      late File lyricsFile;
      late File userLyricsFile;
      late File artistFile;
      final controller = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('km_separate_cache_ui');
        final storage = StorageService(
          await SharedPreferences.getInstance(),
          dir,
        );
        final canvasDir = await storage.canvasCacheDir;
        final lyricsDir = await storage.lyricsCacheDir;
        final artistDir = await storage.artistCacheDir;

        motionFile = File('${canvasDir.path}/am_tall_01234567_1080.mp4');
        lyricsFile = File('${lyricsDir.path}/song1.lrc');
        userLyricsFile = File('${lyricsDir.path}/song1.user.lrc');
        artistFile = File('${artistDir.path}/abcdef12_v2.jpg');

        await motionFile.writeAsBytes(List<int>.filled(2048 * 1024, 1));
        await lyricsFile.writeAsBytes(List<int>.filled(2048, 2));
        await userLyricsFile.writeAsBytes(List<int>.filled(1024, 3));
        await artistFile.writeAsBytes(List<int>.filled(3072, 4));

        final ctrl = _LocalMusicController(storage, _RestoringAudioHandler());
        await ctrl.refreshCacheUsage();
        return ctrl;
      }))!;
      addTearDown(() async {
        controller.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );

      await tester.ensureVisible(find.text('Downloads & storage'));
      await tester.tap(find.text('Downloads & storage'));
      await tester.pumpAndSettle();

      // Old global Cache limit and Clear cache buttons must be gone, while
      // Scan & download all lives under Downloads.
      expect(find.text('Cache limit'), findsNothing);
      expect(find.text('Clear cache'), findsNothing);
      expect(find.text('Scan & download all'), findsOneWidget);

      // Each category displays its current usage and its own limit.
      expect(find.text('Animated covers'), findsOneWidget);
      expect(find.text('2.0 MB used of 5 GB'), findsOneWidget);
      expect(find.text('Lyrics'), findsOneWidget);
      expect(find.text('2.0 KB used of 100 MB'), findsOneWidget);
      expect(find.text('Artist photos'), findsOneWidget);
      expect(find.text('3.0 KB used of 500 MB'), findsOneWidget);

      // Tapping Lyrics opens its options sheet (Download missing lyrics + Cache limit).
      await tester.tap(find.text('Lyrics'));
      await tester.pumpAndSettle();
      expect(find.text('Download missing lyrics'), findsOneWidget);
      expect(find.text('Cache limit'), findsOneWidget);
      await tester.tap(find.text('Cache limit'));
      await tester.pumpAndSettle();
      expect(find.text('Lyrics cache limit'), findsOneWidget);
      await tester.tap(find.text('50 MB'));
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while ((controller.cleaningCache ||
                controller.cacheLimitFor(MediaCacheCategory.lyrics) != 50) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(controller.cacheLimitFor(MediaCacheCategory.lyrics), 50);
      expect(controller.cacheLimitFor(MediaCacheCategory.animatedCovers), 5120);
      expect(controller.cacheLimitFor(MediaCacheCategory.artistPhotos), 500);
      expect(find.text('2.0 KB used of 50 MB'), findsOneWidget);
      expect(find.text('2.0 MB used of 5 GB'), findsOneWidget);

      // Clear Lyrics only via its 1-tap Clear button.
      await tester.tap(find.text('Clear').at(1));
      await tester.pumpAndSettle();
      expect(find.text('Clear lyrics cache?'), findsOneWidget);
      await tester.tap(find.text('Clear').last);
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while ((controller.cleaningCache || lyricsFile.existsSync()) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(lyricsFile.existsSync(), isFalse);
      expect(userLyricsFile.existsSync(), isTrue);
      expect(motionFile.existsSync(), isTrue);
      expect(artistFile.existsSync(), isTrue);
      expect(find.text('0 B used of 50 MB'), findsOneWidget);
      expect(find.text('2.0 MB used of 5 GB'), findsOneWidget);
      expect(find.text('3.0 KB used of 500 MB'), findsOneWidget);

      // Disable Animated covers cache limit via its sheet (clears only animated covers).
      await tester.tap(find.text('Animated covers'));
      await tester.pumpAndSettle();
      expect(find.text('Download missing animated covers'), findsOneWidget);
      await tester.tap(find.text('Cache limit'));
      await tester.pumpAndSettle();
      expect(find.text('Animated covers cache limit'), findsOneWidget);
      await tester.tap(find.text('Disabled'));
      await tester.pumpAndSettle();
      expect(find.text('Clear cached animated covers?'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while ((controller.cleaningCache || motionFile.existsSync()) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(motionFile.existsSync(), isFalse);
      expect(artistFile.existsSync(), isTrue);
      expect(find.text('Disabled'), findsOneWidget);
      expect(find.text('3.0 KB used of 500 MB'), findsOneWidget);

      // Clear Artist photos only via its Clear button.
      await tester.tap(find.text('Clear').at(2));
      await tester.pumpAndSettle();
      expect(find.text('Clear artist photos?'), findsOneWidget);
      await tester.tap(find.text('Clear').last);
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while ((controller.cleaningCache || artistFile.existsSync()) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(artistFile.existsSync(), isFalse);
      expect(userLyricsFile.existsSync(), isTrue);
      expect(find.text('0 B used of 500 MB'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );

  test('device deletion removes only the confirmed file', () async {
    final (:controller, :handler) = await setupQueue();
    final initialization = controller.initialize();
    await handler.loadStarted.future.timeout(const Duration(seconds: 5));
    handler.finishLoad.complete();
    await initialization;
    final older = controller.allTracks.firstWhere(
      (track) => track.id == 'older',
    );
    final active = controller.allTracks.firstWhere(
      (track) => track.id == 'active',
    );
    await controller.toggleFavorite(older.id);
    await controller.createPlaylist(
      'Test',
      initialTrackIds: [older.id, active.id],
    );

    final stale = await controller.deleteTrackFromDevice(
      older.copyWith(filePath: active.filePath),
    );
    expect(stale.deleted, isFalse);
    expect(File(older.filePath).existsSync(), isTrue);
    expect(File(active.filePath).existsSync(), isTrue);

    final result = await controller.deleteTrackFromDevice(older);
    expect(result.error, isNull);
    expect(result.deleted, isTrue);
    expect(File(older.filePath).existsSync(), isFalse);
    expect(File(active.filePath).existsSync(), isTrue);
    expect(controller.allTracks.map((track) => track.id), [active.id]);
    expect(controller.isFavorite(older.id), isFalse);
    expect(controller.playlists.single.trackIds, [active.id]);
    expect(handler.currentTracks.map((track) => track.id), [active.id]);
  });

  testWidgets('Rewind month and year pickers show the selected history', (
    tester,
  ) async {
    final currentYear = DateTime.now().year;
    final previousYear = currentYear - 1;
    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue(
        history: [
          PlayEvent(
            trackId: 'active',
            title: 'January song',
            artist: 'Test Artist',
            album: 'Test Album',
            genre: 'Jazz',
            durationMs: 180000,
            listenedMs: 90000,
            playedAt: DateTime(previousYear, 1, 8),
          ),
        ],
      );
      final initialization = controller.initialize();
      await handler.loadStarted.future.timeout(const Duration(seconds: 3));
      handler.finishLoad.complete();
      await initialization;
      return controller;
    }))!;

    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const ReplayScreen(),
        ),
      ),
    );
    await tester.tap(find.text('$currentYear'));
    await tester.pumpAndSettle();
    expect(find.text('Choose year'), findsOneWidget);
    await tester.tap(find.text('$previousYear'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(ReplayStats.monthName(DateTime.now().month)));
    await tester.pumpAndSettle();
    expect(find.text('Choose month'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('January'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('January $previousYear Rewind'), findsOneWidget);
    expect(find.text('Plays'), findsOneWidget);
    expect(find.text('1 play'), findsOneWidget);
    expect(find.textContaining('1 play'), findsOneWidget);
    expect(find.text('Play Rewind Story'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(ClipOval), findsWidgets);

    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    expect(find.text('$previousYear Rewind'), findsOneWidget);
    expect(find.text('January'), findsNothing);
    expect(find.byTooltip('Backup & restore'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(400, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pump();
    await tester.tap(find.text('Play Rewind Story'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    Future<void> showSlide(int index) async {
      pages.jumpToPage(index);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
    }

    await showSlide(1);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('slide_top_artist')),
        matching: find.byType(ClipOval),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('1 play'), findsNothing);
    await showSlide(2);
    expect(find.textContaining('1 play'), findsOneWidget);
    await showSlide(3);
    expect(find.textContaining('1 play'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('listening history shows saved plays newest first', (
    tester,
  ) async {
    PlayEvent play(String id, String title, int day) => PlayEvent(
      trackId: id,
      title: title,
      artist: 'Test Artist',
      album: 'Test Album',
      durationMs: 60000,
      listenedMs: 30000,
      playedAt: DateTime(2026, 12, day, 12),
    );

    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue(
        history: [
          play('missing', 'Removed song', 19),
          play('active', 'Latest song', 20),
        ],
      );
      final initialization = controller.initialize();
      await handler.loadStarted.future.timeout(const Duration(seconds: 3));
      handler.finishLoad.complete();
      await initialization;
      return controller;
    }))!;
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: const MaterialApp(home: ListeningHistoryScreen()),
      ),
    );
    final latest = find.text('Latest song');
    final removed = find.text('Removed song');
    expect(
      tester.getTopLeft(latest).dy,
      lessThan(tester.getTopLeft(removed).dy),
    );
    final removedTile = find.ancestor(
      of: removed,
      matching: find.byType(ListTile),
    );
    expect(tester.widget<ListTile>(removedTile).onTap, isNull);
    expect(find.text('Test Artist · Unavailable'), findsOneWidget);
  });

  testWidgets('queue hides played rows and edits absolute upcoming positions', (
    tester,
  ) async {
    final setup = await tester.runAsync(() async {
      final setup = await setupQueue();
      final initialization = setup.controller.initialize();
      await setup.handler.loadStarted.future;
      setup.handler.finishLoad.complete();
      await initialization;
      return setup;
    });
    final (:controller, :handler) = setup!;
    final older = handler.currentTracks.first;
    final active = handler.currentTracks.last;
    final next = older.copyWith(id: 'next', title: 'next');
    handler.currentTracks = [older, active, next, active];
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showQueueSheet(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('older'), findsNothing);
    expect(find.text('active'), findsNWidgets(2));
    expect(find.text('2 up next'), findsOneWidget);
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(0, 1);
    await tester.pumpAndSettle();
    expect(handler.currentTracks.map((t) => t.id), [
      'older',
      'active',
      'active',
      'next',
    ]);
    await tester.tap(find.byTooltip('Remove from queue').at(1));
    await tester.pumpAndSettle();
    expect(handler.currentTracks.map((t) => t.id), ['older', 'active', 'next']);
    expect(find.text('1 up next'), findsOneWidget);
    await tester.tap(find.text('next'));
    await tester.pumpAndSettle();
    expect(find.text('active'), findsNothing);
    expect(find.text('0 up next'), findsOneWidget);
  });

  testWidgets(
    'Android system bars stay transparent through Profile and Rewind',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 820);
      tester.view.viewPadding = const FakeViewPadding(top: 30, bottom: 48);
      tester.view.padding = tester.view.viewPadding;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      final controller = (await tester.runAsync(() async {
        final (:controller, :handler) = await setupQueue();
        handler.finishLoad.complete();
        await controller.initialize();
        return controller;
      }))!;
      void checkBars() {
        final style = SystemChrome.latestStyle!;
        expect(style.statusBarColor, Colors.transparent);
        expect(style.statusBarIconBrightness, Brightness.light);
        expect(style.systemStatusBarContrastEnforced, isFalse);
        expect(style.systemNavigationBarColor, Colors.transparent);
        expect(style.systemNavigationBarDividerColor, Colors.transparent);
        expect(style.systemNavigationBarContrastEnforced, isFalse);
      }

      await tester.pumpWidget(KMusicApp(controller: controller));
      await tester.pumpAndSettle();
      checkBars();
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      checkBars();
      await tester.tap(find.text('Open Rewind'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      checkBars();
      await tester.pumpAndSettle();
      expect(find.byType(ReplayScreen), findsOneWidget);
      checkBars();
      await tester.pageBack();
      await tester.pumpAndSettle();
      checkBars();
    },
  );

  testWidgets('Clearing recent searches requires explicit confirmation', (
    tester,
  ) async {
    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue();
      handler.finishLoad.complete();
      await controller.initialize();
      for (final term in ['First query', 'Second query']) {
        await controller.addRecentSearch(
          RecentSearchItem(type: RecentSearchType.query, id: term, title: term),
        );
      }
      return controller;
    }))!;
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const Scaffold(body: SearchScreen()),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    Future<void> openDialog() async {
      await tester.tap(find.text('Clear recent searches'));
      await tester.pumpAndSettle();
      expect(find.text('Clear recent searches?'), findsOneWidget);
      expect(find.textContaining('2 recent searches'), findsOneWidget);
      expect(controller.recentSearches, hasLength(2));
    }

    await openDialog();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await openDialog();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openDialog();
    await tester.tap(find.widgetWithText(TextButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(controller.recentSearches, isEmpty);
    expect(find.text('Clear recent searches'), findsNothing);
  });

  testWidgets('Search pill and mini-player move smoothly with the keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final controller = (await tester.runAsync(() async {
      final (:controller, :handler) = await setupQueue();
      handler.finishLoad.complete();
      await controller.initialize();
      return controller;
    }))!;
    await tester.pumpWidget(
      ChangeNotifierProvider<MusicController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildKazuTheme(KazuPalette.amoledDark),
          home: const HomeShell(),
        ),
      ),
    );
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    final player = find.byType(MiniPlayer);
    double bottom() => tester.getBottomLeft(player).dy;
    final start = bottom();
    final left = tester.getTopLeft(field).dx;
    final borders = tester.widget<TextField>(field).decoration!;
    for (final border in [borders.enabledBorder, borders.focusedBorder]) {
      expect(
        (border as OutlineInputBorder).borderRadius.topLeft.x,
        greaterThanOrEqualTo(tester.getSize(field).height / 2),
      );
    }
    await tester.tap(field);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(bottom(), inExclusiveRange(500, start));
    final midway = tester.getTopLeft(field).dx;
    expect(midway, greaterThan(left));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(field).dx, greaterThan(midway));
    expect(bottom(), closeTo(500, 1));
    await tester.enterText(field, 'active');
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.pump();
    expect(bottom(), closeTo(530, 1));
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(bottom(), inExclusiveRange(530, start));
    await tester.pumpAndSettle();
    expect(bottom(), start);
    expect(tester.widget<TextField>(field).controller!.text, 'active');
    await tester.tap(find.byTooltip('Back to browse'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(field).dx, left);
  });

  testWidgets(
    'Library Songs follows the displayed order from the tapped track',
    (tester) async {
      final setup = await tester.runAsync(() async {
        final setup = await setupQueue();
        final initialization = setup.controller.initialize();
        await setup.handler.loadStarted.future;
        setup.handler.finishLoad.complete();
        await initialization;
        return setup;
      });
      final (:controller, :handler) = setup!;
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const HomeShell(),
          ),
        ),
      );
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      final tracks = controller.filteredSortedTracks;
      await tester.tap(
        find.descendant(
          of: find.byType(TrackTile),
          matching: find.text(tracks.last.title),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(handler.currentTracks.map((t) => t.id), tracks.map((t) => t.id));
      expect(controller.currentQueueIndex, 1);
      expect(controller.shuffleEnabled, isFalse);
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets('rapid track taps keep the latest choice during a slow switch', (
    tester,
  ) async {
    final setup = await tester.runAsync(() async {
      final setup = await setupQueue();
      final initialization = setup.controller.initialize();
      await setup.handler.loadStarted.future;
      setup.handler.finishLoad.complete();
      await initialization;
      return setup;
    });
    final (:controller, :handler) = setup!;
    final tracks = handler.currentTracks;
    final firstSwitch = Completer<void>();
    handler.blockNextSwitch = firstSwitch;

    await controller.playTracks(tracks);
    await tester.pump(const Duration(milliseconds: 100));
    expect(handler.loadCalls, 2);
    await controller.playTracks(tracks.reversed.toList(), initialIndex: 1);
    await controller.playTracks(tracks, initialIndex: 1);
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.currentTrack?.id, 'active');
    expect(handler.currentTrack?.id, 'older');
    expect(handler.loadCalls, 2);

    firstSwitch.complete();
    await tester.pump();
    expect(handler.loadCalls, 3);
    expect(handler.currentTrack?.id, 'active');
    expect(controller.currentTrack?.id, 'active');
    await tester.pump(const Duration(milliseconds: 250));
  });

  testWidgets(
    'Library Songs keeps scroll position when long-pressing to select a track',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final controller = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final directory = await Directory.systemTemp.createTemp(
          'kmusic-library-scroll',
        );
        addTearDown(() async {
          try {
            if (directory.existsSync()) {
              await directory.delete(recursive: true);
            }
          } catch (_) {}
        });
        final storage = StorageService(
          await SharedPreferences.getInstance(),
          directory,
        );
        final tracks = <AudioTrack>[];
        for (var i = 1; i <= 40; i++) {
          final file = File('${directory.path}/track_$i.mp3');
          await file.writeAsBytes(const [0, 1, 2]);
          tracks.add(
            AudioTrack(
              id: 't-$i',
              filePath: file.path,
              title: 'Track ${i.toString().padLeft(2, '0')}',
              artist: 'Artist',
              album: 'Album',
              durationMs: 180000,
              format: 'MP3',
              fileSizeBytes: 3,
              folderPath: directory.path,
              dateAdded: DateTime(2026, 1, 1).add(Duration(minutes: i)),
            ),
          );
        }
        await storage.saveTracks(tracks);
        final handler = _RestoringAudioHandler();
        final ctrl = _LocalMusicController(storage, handler);
        addTearDown(ctrl.dispose);
        await ctrl.initialize();
        return ctrl;
      }))!;

      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const Scaffold(body: LibraryScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        Theme.of(tester.element(find.text('Songs'))).splashFactory,
        same(NoSplash.splashFactory),
      );
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Songs'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ShuffleButton>(find.byType(ShuffleButton)).borderless,
        isTrue,
      );
      expect(
        tester
            .widgetList<TrackTile>(find.byType(TrackTile))
            .every((tile) => tile.borderless),
        isTrue,
      );
      final listFinder = find.byKey(
        const PageStorageKey<String>('library_songs_list'),
      );
      await tester.scrollUntilVisible(
        find.text('Track 30'),
        300,
        scrollable: find.descendant(
          of: listFinder,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      final scrollBefore = tester
          .state<ScrollableState>(
            find.descendant(of: listFinder, matching: find.byType(Scrollable)),
          )
          .position
          .pixels;
      expect(scrollBefore, greaterThan(500));

      await tester.longPress(find.text('Track 30'));
      await tester.pumpAndSettle();

      expect(find.text('1 selected'), findsOneWidget);
      final scrollDuringSelect = tester
          .state<ScrollableState>(
            find.descendant(of: listFinder, matching: find.byType(Scrollable)),
          )
          .position
          .pixels;
      expect(scrollDuringSelect, greaterThan(500));
    },
  );

  testWidgets(
    'system Back handles selection and local navigation before leaving',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = (await tester.runAsync(() async {
        final (:controller, :handler) = await setupQueue();
        final initialization = controller.initialize();
        await handler.loadStarted.future.timeout(const Duration(seconds: 3));
        handler.finishLoad.complete();
        await initialization;
        return controller;
      }))!;
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const HomeShell(),
          ),
        ),
      );

      expect(find.bySemanticsLabel('KMusic'), findsOneWidget);

      Future<void> systemBack() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      Finder song(String title) => find.descendant(
        of: find.byType(TrackTile),
        matching: find.text(title),
      );

      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sort descending'));
      await tester.pumpAndSettle();
      expect(controller.sortAscending, isFalse);
      expect(find.byTooltip('Sort ascending'), findsOneWidget);
      await tester.tap(find.text('Title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      final reorderable = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      reorderable.onReorderItem!(0, 1);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.filteredSortedTracks.map((track) => track.id), [
        'active',
        'older',
      ]);
      final prefs = await SharedPreferences.getInstance();
      final savedOrder = StorageService(
        prefs,
        Directory.systemTemp,
      ).loadCustomLibraryOrder('songs');
      expect(savedOrder, ['active', 'older']);
      await tester.longPress(song('older'));
      await tester.pumpAndSettle();
      await tester.tap(song('active'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await systemBack();
      expect(find.text('2 selected'), findsNothing);
      expect(find.text('Your Library'), findsOneWidget);

      // Edit a different track from the currently selected playback item.
      final olderTile = find.ancestor(
        of: song('older'),
        matching: find.byType(TrackTile),
      );
      await tester.tap(
        find.descendant(
          of: olderTile,
          matching: find.byTooltip('Track options'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit lyrics'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Lyrics'), findsOneWidget);
      expect(find.text('older · Unknown Artist'), findsOneWidget);
      expect(controller.currentTrack?.id, 'active');
      expect(controller.isPlaying, isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => CollectionDetailScreen(
              title: 'Test folder',
              subtitle: '2 tracks',
              tracks: controller.allTracks,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(song('older'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await systemBack();
      expect(find.byType(CollectionDetailScreen), findsOneWidget);
      await systemBack();
      expect(find.text('Your Library'), findsOneWidget);

      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sort ascending'));
      await tester.pumpAndSettle();
      expect(controller.collectionSortAscending('albums'), isTrue);
      expect(find.byTooltip('Sort descending'), findsOneWidget);
      await systemBack();
      expect(song('older'), findsOneWidget);
      await systemBack();
      expect(find.text('Your Library'), findsNothing);

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'older');
      await tester.pumpAndSettle();
      expect(song('older'), findsOneWidget);
      expect(song('active'), findsNothing);
      await tester.enterText(find.byType(TextField), 'active');
      await tester.pumpAndSettle();
      expect(song('active'), findsOneWidget);
      expect(song('older'), findsNothing);
      await systemBack();
      expect(find.byTooltip('Back to browse'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await systemBack();
      expect(find.byType(TextField), findsNothing);

      await controller.setShowPlayerAudioSpecs(true);
      unawaited(navigator.push<void>(NowPlayingScreen.route()));
      await tester.pumpAndSettle();
      final audioSpecs = find.text(controller.currentTrack!.formattedSpecLine);
      expect(audioSpecs, findsOneWidget);
      expect(
        tester.getTopLeft(audioSpecs).dy,
        greaterThan(tester.getBottomRight(find.byType(Slider)).dy),
      );
      await tester.tap(find.text('Lyrics'));
      await tester.pumpAndSettle();
      expect(find.byType(SyncedLyricsView), findsOneWidget);
      expect(audioSpecs, findsNothing);
      await systemBack();
      expect(find.byType(SyncedLyricsView), findsNothing);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await systemBack();
      expect(find.byType(NowPlayingScreen), findsNothing);
    },
  );

  test('Play waits for startup restore and resumes the saved queue', () async {
    final (:controller, :handler) = await setupQueue();
    final initialization = controller.initialize();
    await handler.loadStarted.future.timeout(const Duration(seconds: 3));

    await Future<void>.delayed(Duration.zero);
    expect(controller.currentEdgeBlendPalette, isNotNull);

    final play = controller.togglePlayPause();
    await controller.togglePlayPause();
    expect(handler.playCalls, 0);
    expect(handler.loadCalls, 1);

    handler.finishLoad.complete();
    await initialization;
    await play;
    expect(handler.playCalls, 1);
    expect(handler.loadCalls, 1);
    expect(handler.currentTracks.map((track) => track.id), ['older', 'active']);
    expect(handler.currentTrack?.id, 'active');
    expect(handler.initialPosition, const Duration(seconds: 12));
  });

  test(
    'manual artist split keeps same-name tracks and metadata separate',
    () async {
      final (:controller, :handler) = await setupQueue();
      final initialization = controller.initialize();
      await handler.loadStarted.future.timeout(const Duration(seconds: 3));
      handler.finishLoad.complete();
      await initialization;

      final source = controller.artists.single;
      final newId = await controller.assignArtistIdentity(
        source: source,
        trackIds: {'active'},
      );
      expect(newId, isNotNull);
      expect(controller.artists.map((artist) => artist.name), [
        source.name,
        source.name,
      ]);
      expect(controller.uniqueArtistNamed(source.name), isNull);
      expect(controller.artistById(source.id)!.tracks.single.id, 'older');
      final separated = controller.artistById(newId!)!;
      expect(separated.tracks.single.id, 'active');
      await controller.updateArtistMetadata(
        artistId: separated.id,
        oldArtist: separated.name,
        newArtist: separated.name,
        newGenre: 'Jazz',
      );
      expect(controller.artistById(separated.id)!.genres, ['Jazz']);
      expect(controller.artistById(source.id)!.genres, isEmpty);
    },
  );

  test('Play retries a failed pre-load with the full saved queue', () async {
    final (:controller, :handler) = await setupQueue();
    final initialization = controller.initialize();
    await handler.loadStarted.future.timeout(const Duration(seconds: 3));

    final play = controller.togglePlayPause();
    handler.finishLoad.completeError(StateError('Initial preload failed'));
    await initialization;
    await play;

    expect(handler.loadCalls, 2);
    expect(handler.currentTracks.map((track) => track.id), ['older', 'active']);
    expect(handler.currentTrack?.id, 'active');
    expect(handler.initialPosition, const Duration(seconds: 12));
    expect(handler.playCalls, 1);
  });

  testWidgets(
    'OnboardingScreen is unboxed and navigates all 3 steps cleanly',
    (tester) async {
      final controller = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final directory = await Directory.systemTemp.createTemp(
          'kmusic-onboarding',
        );
        addTearDown(() async {
          try {
            if (directory.existsSync()) {
              await directory.delete(recursive: true);
            }
          } catch (_) {}
        });
        final storage = StorageService(
          await SharedPreferences.getInstance(),
          directory,
        );
        final handler = _RestoringAudioHandler();
        final ctrl = _LocalMusicController(storage, handler);
        addTearDown(ctrl.dispose);
        return ctrl;
      }))!;

      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: const OnboardingScreen(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Welcome (unboxed, zero ElevatedButton or rounded ClipRRect cards).
      expect(find.text('WELCOME TO'), findsOneWidget);
      expect(find.text('Get Started'), findsOneWidget);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.byType(ClipRRect), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);

      // Step 2: Permissions (Standard/Immersive chooser removed).
      await tester.tap(find.text('Get Started'));
      await tester.pumpAndSettle();
      expect(find.text('NOW PLAYING'), findsNothing);
      expect(find.text('PERMISSIONS'), findsOneWidget);
      expect(find.text('Music & Audio'), findsOneWidget);
      expect(find.text('All Files Access'), findsOneWidget);

      // Step 3: Library setup.
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('YOUR LIBRARY'), findsOneWidget);
      expect(find.text('Start Listening'), findsOneWidget);

      // Back returns to Permissions step cleanly.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('PERMISSIONS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'core screens render without overflow or clamp errors across compact, landscape, and tablet sizes',
    (tester) async {
      final controller = (await tester.runAsync(() async {
        final (:controller, :handler) = await setupQueue();
        final initialization = controller.initialize();
        await handler.loadStarted.future.timeout(const Duration(seconds: 3));
        handler.finishLoad.complete();
        await initialization;
        return controller;
      }))!;

      final viewports = <(String, Size, double)>[
        ('tiny-320x568-scaled', const Size(320, 568), 1.35),
        ('compact-360x640-scaled', const Size(360, 640), 1.3),
        ('landscape-740x360', const Size(740, 360), 1.0),
        ('tablet-1024x768', const Size(1024, 768), 1.15),
      ];

      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final (label, size, textScale) in viewports) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;

        Widget wrap(Widget child) =>
            ChangeNotifierProvider<MusicController>.value(
              value: controller,
              child: MaterialApp(
                theme: buildKazuTheme(KazuPalette.amoledDark),
                home: Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(textScale),
                      disableAnimations: true,
                    ),
                    child: child,
                  ),
                ),
              ),
            );

        final captured = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = captured.add;
        try {
          // HomeShell (Home + MiniPlayer)
          await tester.pumpWidget(wrap(const HomeShell()));
          await tester.pumpAndSettle();
          expect(
            captured,
            isEmpty,
            reason: 'HomeShell on $label:\n${captured.join('\n')}',
          );

          // Immersive Now Playing
          await tester.pumpWidget(wrap(const NowPlayingScreen()));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            captured,
            isEmpty,
            reason: 'NowPlaying Immersive on $label:\n${captured.join('\n')}',
          );

          // Album Detail Screen
          final album = controller.albums.first;
          await tester.pumpWidget(wrap(AlbumDetailScreen(album: album)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            captured,
            isEmpty,
            reason: 'AlbumDetailScreen on $label:\n${captured.join('\n')}',
          );
        } finally {
          FlutterError.onError = prevOnError;
        }
      }
    },
  );

  test(
    'addTrackToQueue inserts songs in Spotify-style FIFO Up Next order',
    () async {
      const sessionChannel = MethodChannel('com.ryanheise.audio_session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        sessionChannel,
        (call) async => call.method == 'setActive' ? true : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(sessionChannel, null),
      );

      final player = _LifecyclePlayer();
      final handler = KazuAudioHandler(player: player);
      addTearDown(handler.disposeHandler);

      AudioTrack mk(String id) => AudioTrack(
        id: id,
        filePath: '/music/$id.mp3',
        title: id,
        artist: 'Artist',
        album: 'Album',
        durationMs: 180000,
        format: 'MP3',
        fileSizeBytes: 1024,
        folderPath: '/music',
        dateAdded: DateTime(2026),
      );

      await handler.playTrackList(
        [mk('t1'), mk('t2'), mk('t3')],
        initialIndex: 0,
        autoPlay: false,
      );
      await handler.addTrackToQueue(mk('qA'));
      await handler.addTrackToQueue(mk('qB'));
      await handler.insertNextInQueue(mk('nextFirst'));

      expect(handler.currentTracks.map((t) => t.id).toList(), [
        't1',
        'nextFirst',
        'qA',
        'qB',
        't2',
        't3',
      ]);
    },
  );

  test(
    'notifications keep playing even with an old pause preference',
    () async {
      const sessionChannel = MethodChannel('com.ryanheise.audio_session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        sessionChannel,
        (call) async => call.method == 'setActive' ? true : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(sessionChannel, null),
      );

      final player = _LifecyclePlayer();
      final handler = KazuAudioHandler(player: player);
      addTearDown(handler.disposeHandler);

      final track = AudioTrack(
        id: 'notif-1',
        filePath: '/music/notif.mp3',
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        durationMs: 180000,
        format: 'MP3',
        fileSizeBytes: 1024,
        folderPath: '/music',
        dateAdded: DateTime(2026),
      );

      await handler.playTrackList([track], initialIndex: 0, autoPlay: true);
      expect(player.playing, isTrue);

      // Notification arrives (lossTransientCanDuck) -> must NOT pause or duck.
      handler.handleAndroidAudioFocus(AndroidAudioFocus.lossTransientCanDuck);
      await Future<void>.delayed(Duration.zero);
      expect(player.playing, isTrue);
      expect(player.volume, 1.0);

      SharedPreferences.setMockInitialValues({'opt_notification': 2});
      handler.configureOutput(
        StorageService(
          await SharedPreferences.getInstance(),
          Directory.systemTemp,
        ).options,
      );
      handler.handleAndroidAudioFocus(AndroidAudioFocus.lossTransientCanDuck);
      await Future<void>.delayed(Duration.zero);
      expect(player.playing, true);
      expect(player.volume, 1.0);

      // Permanent focus loss (another media player) -> pauses cleanly.
      handler.handleAndroidAudioFocus(AndroidAudioFocus.loss);
      await Future<void>.delayed(Duration.zero);
      expect(player.playing, isFalse);
    },
  );

  test(
    'focus denial leaves ready audio paused until a fresh Play succeeds',
    () async {
      const sessionChannel = MethodChannel('com.ryanheise.audio_session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        sessionChannel,
        (call) async => call.method == 'setActive' ? false : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(sessionChannel, null),
      );

      final player = _LifecyclePlayer();
      var requests = 0;
      final handler = KazuAudioHandler(
        player: player,
        focusRequester: () async => ++requests > 1,
      );
      addTearDown(handler.disposeHandler);

      await handler.playTrackList([
        AudioTrack(
          id: 't1',
          filePath: '/music/song1.flac',
          title: 'Song 1',
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
          format: 'FLAC',
          fileSizeBytes: 1024,
          folderPath: '/music',
          dateAdded: DateTime(2026),
        ),
      ]);

      expect(requests, 1);
      expect(player.playCalls, 0);
      expect(handler.lastPlaybackError, contains('focus'));
      expect(handler.playbackState.value.playing, false);
      await handler.play();
      expect(requests, 2);
      expect(player.playing, isTrue);
      expect(player.playCalls, 1);
    },
  );

  test('audio service keeps foreground service alive on pause for reliable resumption', () {
    expect(kAudioServiceConfig.androidStopForegroundOnPause, isFalse);
    expect(kAudioServiceConfig.androidNotificationOngoing, isFalse);
  });

  test('play resumes the last track and position after unexpected native idle reset', () async {
    const sessionChannel = MethodChannel('com.ryanheise.audio_session');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      sessionChannel,
      (call) async => call.method == 'setActive' ? true : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(sessionChannel, null));

    final player = _LifecyclePlayer();
    final handler = KazuAudioHandler(
      player: player,
      focusRequester: () async => true,
    );
    addTearDown(handler.disposeHandler);

    AudioTrack mk(String id) => AudioTrack(
      id: id,
      filePath: '/music/$id.flac',
      title: id,
      artist: 'Artist',
      album: 'Album',
      durationMs: 180000,
      format: 'FLAC',
      fileSizeBytes: 1024,
      folderPath: '/music',
      dateAdded: DateTime(2026),
    );

    await handler.playTrackList(
      [mk('first'), mk('second')],
      initialIndex: 1,
      autoPlay: true,
    );
    player.emitPosition(const Duration(seconds: 42));
    await Future<void>.delayed(Duration.zero);

    // Simulate Android resetting ExoPlayer to idle after a long lock/background period,
    // including emitting null index and 0:00 position over the player streams.
    player.simulateBackgroundIdleReset();
    await Future<void>.delayed(Duration.zero);

    expect(handler.hasLoadedAudio, isFalse);
    expect(handler.currentIndex, 1);
    expect(handler.currentTrack?.id, 'second');
    expect(handler.livePosition, const Duration(seconds: 42));

    await handler.play();
    expect(player.loadCalls, 2);
    expect(player.currentIndex, 1);
    expect(player.position, const Duration(seconds: 42));
    expect(player.playing, isTrue);
  });

  test('MusicController Play stays responsive and resumes second song at 42s after native background reset', () async {
    const sessionChannel = MethodChannel('com.ryanheise.audio_session');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      sessionChannel,
      (call) async => call.method == 'setActive' ? true : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(sessionChannel, null));

    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('km_native_reset');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(await SharedPreferences.getInstance(), dir);
    await storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion);
    await storage.saveAutoFetchLyrics(false);
    final f1 = await File('${dir.path}/first.mp3').writeAsBytes([1]);
    final f2 = await File('${dir.path}/second.mp3').writeAsBytes([2]);
    final t1 = AudioTrack(
      id: 'first',
      filePath: f1.path,
      title: 'First',
      artist: 'Artist',
      album: 'Album',
      durationMs: 180000,
      format: 'MP3',
      fileSizeBytes: 1,
      folderPath: dir.path,
      dateAdded: DateTime(2026),
    );
    final t2 = AudioTrack(
      id: 'second',
      filePath: f2.path,
      title: 'Second',
      artist: 'Artist',
      album: 'Album',
      durationMs: 180000,
      format: 'MP3',
      fileSizeBytes: 1,
      folderPath: dir.path,
      dateAdded: DateTime(2026),
    );
    await storage.saveTracks([t1, t2]);

    final player = _LifecyclePlayer();
    final handler = KazuAudioHandler(
      player: player,
      focusRequester: () async => true,
    );
    final controller = _LocalMusicController(storage, handler);
    addTearDown(() async {
      controller.dispose();
      await handler.disposeHandler();
      await storage.loadPlayHistory();
    });

    await controller.initialize();
    await controller.playTracks([t1, t2], initialIndex: 1);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(controller.currentTrack?.id, 'second');
    expect(player.playing, isTrue);

    player.emitPosition(const Duration(seconds: 42));
    await Future<void>.delayed(Duration.zero);
    expect(controller.positionNotifier.value, const Duration(seconds: 42));

    // Background app and simulate Android resetting ExoPlayer with null index & 0:00.
    controller.onAppBackgrounded();
    player.simulateBackgroundIdleReset();
    await Future<void>.delayed(Duration.zero);

    expect(handler.hasLoadedAudio, isFalse);
    expect(controller.currentTrack?.id, 'second');
    expect(controller.positionNotifier.value, const Duration(seconds: 42));
    expect(controller.isPlaying, isFalse);

    // Reopen app and tap Play via MusicController -> resumes second song at 42s.
    await controller.onAppResumed();
    await controller.togglePlayPause();
    expect(player.loadCalls, 2);
    expect(player.currentIndex, 1);
    expect(player.position, const Duration(seconds: 42));
    expect(player.playing, isTrue);
    expect(controller.currentTrack?.id, 'second');
  });

  test('transient focus interruption pauses and auto-resumes on gain without stuck loading', () async {
    const sessionChannel = MethodChannel('com.ryanheise.audio_session');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      sessionChannel,
      (call) async => call.method == 'setActive' ? true : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(sessionChannel, null));

    final player = _LifecyclePlayer();
    final handler = KazuAudioHandler(
      player: player,
      focusRequester: () async => true,
    );
    addTearDown(handler.disposeHandler);

    await handler.playTrackList([
      AudioTrack(
        id: 'call-1',
        filePath: '/music/call.flac',
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        durationMs: 180000,
        format: 'FLAC',
        fileSizeBytes: 1024,
        folderPath: '/music',
        dateAdded: DateTime(2026),
      ),
    ]);
    expect(player.playing, isTrue);

    handler.handleAndroidAudioFocus(AndroidAudioFocus.lossTransient);
    await Future<void>.delayed(Duration.zero);
    expect(player.playing, isFalse);

    handler.handleAndroidAudioFocus(AndroidAudioFocus.gain);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.playing, isTrue);
    expect(player.volume, 1.0);
  });

  test(
    'Bluetooth disconnect pauses and A2DP reconnect resumes playback reliably',
    () async {
      const sessionChannel = MethodChannel('com.ryanheise.audio_session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        sessionChannel,
        (call) async => call.method == 'setActive' ? true : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(sessionChannel, null),
      );

      SharedPreferences.setMockInitialValues({
        'opt_disconnect': true,
        'opt_resume': true,
      });
      final storage = StorageService(
        await SharedPreferences.getInstance(),
        Directory.systemTemp,
      );
      final player = _LifecyclePlayer();
      final handler = KazuAudioHandler(
        player: player,
        focusRequester: () async => true,
      );
      addTearDown(handler.disposeHandler);
      handler.configureOutput(storage.options);

      await handler.playTrackList([
        AudioTrack(
          id: 'bt-1',
          filePath: '/music/bt.flac',
          title: 'Song',
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
          format: 'FLAC',
          fileSizeBytes: 1024,
          folderPath: '/music',
          dateAdded: DateTime(2026),
        ),
      ]);
      expect(player.playing, isTrue);

      handler.handleBecomingNoisy();
      await Future<void>.delayed(Duration.zero);
      expect(player.playing, isFalse);

      handler.handleDevicesChanged(
        AudioDevicesChangedEvent(
          devicesAdded: {
            AudioDevice(
              id: 'bt-a2dp',
              name: 'Headphones',
              isInput: false,
              isOutput: true,
              // ignore: experimental_member_use
              type: AudioDeviceType.bluetoothA2dp,
            ),
          },
          devicesRemoved: const {},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(player.playing, isTrue);
    },
  );

  test('pausing during buffering clears loading and stalled playback recovers or exits loading', () async {
    const sessionChannel = MethodChannel('com.ryanheise.audio_session');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      sessionChannel,
      (call) async => call.method == 'setActive' ? true : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(sessionChannel, null));

    final player = _LifecyclePlayer();
    final handler = KazuAudioHandler(
      player: player,
      focusRequester: () async => true,
      startupCommandTimeout: const Duration(milliseconds: 40),
      stallRecoveryTimeout: const Duration(milliseconds: 60),
    );
    addTearDown(handler.disposeHandler);

    await handler.playTrackList([
      AudioTrack(
        id: 'stall-1',
        filePath: '/music/stall.flac',
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        durationMs: 180000,
        format: 'FLAC',
        fileSizeBytes: 1024,
        folderPath: '/music',
        dateAdded: DateTime(2026),
      ),
    ]);
    expect(player.playing, isTrue);

    // Simulate stalling in buffering while playing -> auto-recovers once.
    player.emitState(ProcessingState.buffering);
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(player.stopCalls, 1);
    expect(player.loadCalls, 2);
    expect(player.playing, isTrue);

    // Pausing while buffering must immediately exit loading state (no infinite spinner).
    player.processingState = ProcessingState.buffering;
    player.emitEvent();
    await handler.pause();
    expect(handler.playbackState.value.playing, isFalse);
    expect(
      handler.playbackState.value.processingState,
      isNot(AudioProcessingState.buffering),
    );
    expect(
      handler.playbackState.value.processingState,
      isNot(AudioProcessingState.loading),
    );
  });

  for (final mode in ['enabled', 'disabled', 'full']) {
    test(
      'background track change defers visual/network prep while keeping Rewind accurate ($mode cache)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dir = await Directory.systemTemp.createTemp('km_bg_$mode');
        addTearDown(() => dir.delete(recursive: true));
        final storage = StorageService(
          await SharedPreferences.getInstance(),
          dir,
        );
        await storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
        await storage.saveAutoFetchLyrics(true);
        final limit = mode == 'disabled' ? -1 : 100;
        await storage.saveCacheLimit(limit);
        if (mode == 'full') {
          final cache = await storage.lyricsCacheDir;
          final filler = await File('${cache.path}/filler.bin')
              .open(mode: FileMode.write);
          await filler.truncate(100 * 1024 * 1024);
          await filler.close();
          await storage.trimDownloads({});
        }

        final f1 = await File('${dir.path}/s1.mp3').writeAsBytes([1]);
        final f2 = await File('${dir.path}/s2.mp3').writeAsBytes([2]);
        final t1 = AudioTrack(
          id: 't1',
          filePath: f1.path,
          title: 'Song One',
          artist: 'Artist One',
          album: 'Album One',
          durationMs: 180000,
          format: 'MP3',
          fileSizeBytes: 1,
          folderPath: dir.path,
          dateAdded: DateTime(2026),
        );
        final t2 = AudioTrack(
          id: 't2',
          filePath: f2.path,
          title: 'Song Two',
          artist: 'Artist Two',
          album: 'Album Two',
          durationMs: 180000,
          format: 'MP3',
          fileSizeBytes: 1,
          folderPath: dir.path,
          dateAdded: DateTime(2026),
        );
        await storage.saveTracks([t1, t2]);
        await storage.saveQueueState(
          trackIds: [t1.id, t2.id],
          index: 0,
          positionMs: 0,
        );

        final now = DateTime.now();
        await storage.saveCatalogScanCache({
          'albums': {
            'album two::artist two': AlbumScanResult(
              releaseType: 'Album',
              source: 'itunes',
              scannedAt: now,
              releaseTypeScanVersion:
                  CatalogScanService.currentReleaseTypeScanVersion,
              animatedArtworkChecked: true,
              animatedArtworkQuality:
                  StorageService.defaultAnimatedArtworkQuality,
              animatedArtworkVersion:
                  CatalogScanService.currentAnimatedArtworkVersion,
              tallAnimatedArtworkStreamUrl:
                  'https://example.org/album_two_tall.m3u8',
            ).toJson(),
          },
          'artists': <String, dynamic>{},
        });

        final requests = <Uri>[];
        final catalog = CatalogScanService(
          storage,
          client: MockClient((req) async {
            requests.add(req.url);
            return http.Response('{"results":[]}', 200);
          }),
        );
        final originalVideo = VideoPlayerPlatform.instance;
        final fakeVideo = _FakeCanvasVideoPlatform();
        VideoPlayerPlatform.instance = fakeVideo;
        final binding = TestWidgetsFlutterBinding.instance;
        addTearDown(() async {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          AnimatedCanvasCache.setNowPlayingOpen(false);
          AnimatedCanvasCache.clearAll();
          VideoPlayerPlatform.instance = originalVideo;
          await fakeVideo.events.close();
        });

        final handler = _RestoringAudioHandler();
        final controller = _BackgroundTestController(storage, handler, catalog);
        addTearDown(() async {
          controller.dispose();
          await storage.loadPlayHistory();
          await catalog.flushChanges();
        });

        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        handler.finishLoad.complete();
        await controller.initialize();
        await Future<void>.delayed(const Duration(milliseconds: 260));
        requests.clear();
        fakeVideo.creates = 0;

        // Background the app and play 31s of t1 in background: Rewind must record!
        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        controller.onAppBackgrounded();
        handler.playing.add(true);
        for (var s = 0; s <= 31; s++) {
          handler.positions.add(Duration(seconds: s));
        }
        expect(controller.playHistory, hasLength(1));
        expect(controller.playHistory.single.trackId, 't1');

        // Auto-advance to t2 while backgrounded -> zero video decoders and zero network lookups!
        handler.currentTrack = t2;
        handler.indices.add(1);
        await Future<void>.delayed(const Duration(milliseconds: 320));
        expect(fakeVideo.creates, 0);
        expect(requests, isEmpty);

        // Return to foreground -> deferred prep and animated artwork prewarm resume immediately!
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await controller.onAppResumed();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(fakeVideo.creates, 1);
        expect(requests, isNotEmpty);
      },
    );
  }

  test('rapid closed-player skips only prewarm the final track and intentional scans run in background', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('km_rapid_skip');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(await SharedPreferences.getInstance(), dir);
    await storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion);
    await storage.saveAutoFetchLyrics(false);

    final tracks = <AudioTrack>[];
    final albumCache = <String, dynamic>{};
    final now = DateTime.now();
    for (var i = 1; i <= 4; i++) {
      final audio = await File('${dir.path}/s$i.mp3').writeAsBytes([i]);
      final video = await File('${dir.path}/v$i.mp4').writeAsBytes([i]);
      tracks.add(
        AudioTrack(
          id: 't$i',
          filePath: audio.path,
          title: 'Song $i',
          artist: 'Artist $i',
          album: 'Album $i',
          durationMs: 180000,
          format: 'MP3',
          fileSizeBytes: 1,
          folderPath: dir.path,
          dateAdded: DateTime(2026),
        ),
      );
      albumCache['album $i::artist $i'] = AlbumScanResult(
        releaseType: 'Album',
        source: 'itunes',
        scannedAt: now,
        releaseTypeScanVersion:
            CatalogScanService.currentReleaseTypeScanVersion,
        animatedArtworkChecked: true,
        animatedArtworkQuality: StorageService.defaultAnimatedArtworkQuality,
        animatedArtworkVersion:
            CatalogScanService.currentAnimatedArtworkVersion,
        tallAnimatedArtworkPath: video.path,
      ).toJson();
    }
    await storage.saveTracks(tracks);
    await storage.saveCatalogScanCache({
      'albums': albumCache,
      'artists': <String, dynamic>{},
    });

    final scanRequests = <Uri>[];
    final catalog = CatalogScanService(
      storage,
      client: MockClient((req) async {
        scanRequests.add(req.url);
        return http.Response('{"results":[]}', 200);
      }),
    );
    final originalVideo = VideoPlayerPlatform.instance;
    final fakeVideo = _FakeCanvasVideoPlatform();
    VideoPlayerPlatform.instance = fakeVideo;
    final binding = TestWidgetsFlutterBinding.instance;
    addTearDown(() async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      AnimatedCanvasCache.setNowPlayingOpen(false);
      AnimatedCanvasCache.clearAll();
      VideoPlayerPlatform.instance = originalVideo;
      await fakeVideo.events.close();
    });

    final handler = _RestoringAudioHandler();
    final controller = _BackgroundTestController(storage, handler, catalog);
    addTearDown(() async {
      controller.dispose();
      await storage.loadPlayHistory();
      await catalog.flushChanges();
    });

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    handler.finishLoad.complete();
    await controller.initialize();
    await controller.playTracks(tracks, initialIndex: 0);
    await Future<void>.delayed(Duration.zero);
    expect(fakeVideo.creates, 1, reason: 'Start before audio dispatch');
    controller.prepareNowPlayingOpen();
    await Future<void>.delayed(const Duration(milliseconds: 280));
    expect(
      fakeVideo.creates,
      1,
      reason: 'Opening must share the pending decoder',
    );
    fakeVideo.creates = 0;

    // Spam skipNext 3 times faster than the settle window -> only the final track prewarms!
    await controller.skipNext();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await controller.skipNext();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await controller.skipNext();
    expect(fakeVideo.creates, 0);

    await Future<void>.delayed(const Duration(milliseconds: 320));
    expect(controller.currentTrack?.id, 't4');
    expect(fakeVideo.creates, 1);

    // Intentional catalog scan still works even when app is backgrounded.
    scanRequests.clear();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    controller.onAppBackgrounded();
    await controller.runIntentionalCatalogScan(
      importedPaths: {tracks.first.filePath},
    );
    expect(scanRequests, isNotEmpty);
  });

  test(
    'closing the app and resuming the same song keeps 1 play and exact minutes',
    () async {
      final (:controller, :handler) = await setupQueue();
      final storage = (controller as _LocalMusicController).storage;
      handler.finishLoad.complete();
      await controller.initialize();

      // Listen from 0:00 to 1:00 (60s -> 1 play, 60000ms).
      handler.playing.add(true);
      for (var s = 0; s <= 60; s++) {
        handler.positions.add(Duration(seconds: s));
      }
      expect(controller.playHistory, hasLength(1));
      expect(controller.playHistory.single.listenedMs, 60000);

      // Close the app cleanly (task removed + controller disposed).
      await handler.onBeforeTaskRemoved!();
      controller.dispose();

      // Reopen app with a fresh MusicController on the same storage & resume 1:00 -> 2:00.
      final handler2 = _RestoringAudioHandler()..finishLoad.complete();
      final controller2 = _LocalMusicController(storage, handler2);
      addTearDown(() async {
        controller2.dispose();
        await storage.loadPlayHistory();
      });
      await controller2.initialize();

      handler2.playing.add(true);
      for (var s = 60; s <= 120; s++) {
        handler2.positions.add(Duration(seconds: s));
      }
      handler2.playing.add(false);

      expect(controller2.playHistory, hasLength(1));
      expect(controller2.playHistory.single.listenedMs, 120000);
      expect(controller2.replayStatsFor(ReplayPeriod.allTime).totalPlays, 1);
      expect(
        controller2.replayStatsFor(ReplayPeriod.allTime).totalListenedMs,
        120000,
      );

      // Finishing the song naturally and replaying it counts as a legitimate 2nd play.
      handler2.onNaturalEnd!(
        controller2.currentTrack!.id,
        const Duration(seconds: 180),
      );
      handler2.playing.add(true);
      for (var s = 0; s <= 35; s++) {
        handler2.positions.add(Duration(seconds: s));
      }
      handler2.playing.add(false);
      expect(controller2.playHistory, hasLength(2));
    },
  );

  test('abrupt close with stale queue position does not double-count minutes on resume', () async {
    final (:controller, :handler) = await setupQueue();
    final storage = (controller as _LocalMusicController).storage;
    handler.finishLoad.complete();
    await controller.initialize();

    // Listen 0:00 -> 1:00 (60s), then background and simulate stale queue at 0:00.
    handler.playing.add(true);
    for (var s = 0; s <= 60; s++) {
      handler.positions.add(Duration(seconds: s));
    }
    controller.onAppBackgrounded();
    await Future<void>.delayed(Duration.zero);
    await storage.saveQueueState(
      trackIds: ['older', 'active'],
      index: 1,
      positionMs: 0,
    );
    controller.dispose();

    // Reopen app (restarts at 0:00) and play through 0:00 -> 2:00.
    final handler2 = _RestoringAudioHandler()..finishLoad.complete();
    final controller2 = _LocalMusicController(storage, handler2);
    addTearDown(() async {
      controller2.dispose();
      await storage.loadPlayHistory();
    });
    await controller2.initialize();

    handler2.playing.add(true);
    for (var s = 0; s <= 120; s++) {
      handler2.positions.add(Duration(seconds: s));
    }
    handler2.playing.add(false);

    expect(controller2.playHistory, hasLength(1));
    expect(controller2.playHistory.single.listenedMs, 120000);
  });

  testWidgets(
    'landscape Now Playing lyrics use side-by-side full-height view in Immersive and Classic',
    (tester) async {
      final controller = (await tester.runAsync(() async {
        final (:controller, :handler) = await setupQueue();
        final initialization = controller.initialize();
        await handler.loadStarted.future.timeout(const Duration(seconds: 3));
        handler.finishLoad.complete();
        await initialization;
        await controller.saveCustomLyrics(
          controller.currentTrack!,
          '[00:00.00]First landscape lyric line\n'
          '[00:05.00]Second landscape lyric line\n'
          '[00:10.00]Third landscape lyric line\n'
          '[00:15.00]Fourth landscape lyric line',
        );
        return controller;
      }))!;

      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(740, 360);

      final captured = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = captured.add;
      try {
        await tester.pumpWidget(
          ChangeNotifierProvider<MusicController>.value(
            value: controller,
            child: MaterialApp(
              theme: buildKazuTheme(KazuPalette.amoledDark),
              home: const NowPlayingScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.text('Lyrics').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          captured,
          isEmpty,
          reason: 'Landscape lyrics overflow:\n${captured.join('\n')}',
        );
        final lyricsFinder = find.byType(SyncedLyricsView);
        expect(lyricsFinder, findsOneWidget);
        final lyricsSize = tester.getSize(lyricsFinder);
        expect(
          lyricsSize.height,
          greaterThanOrEqualTo(260),
          reason: 'Expected tall landscape lyrics pane, got $lyricsSize',
        );
        expect(
          find.textContaining('First landscape lyric line'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Second landscape lyric line'),
          findsOneWidget,
        );
      } finally {
        FlutterError.onError = prevOnError;
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Artist video profiles setting toggles in Appearance, persists, and restores from backup',
    (tester) async {
      final setup = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final dir = await Directory.systemTemp.createTemp('artist_vid_opt_');
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
        final storage = StorageService(prefs, dir);
        final handler = _RestoringAudioHandler();
        handler.finishLoad.complete();
        final controller = _LocalMusicController(storage, handler);
        await controller.initialize();
        return (controller: controller, storage: storage, dir: dir);
      }))!;

      expect(setup.controller.artistVideoProfileEnabled, isTrue);

      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: setup.controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Appearance'));
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      expect(find.text('Artist video profiles'), findsOneWidget);

      await tester.ensureVisible(find.text('Artist video profiles'));
      final toggleSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Artist video profiles'),
          matching: find.byType(Row),
        ),
        matching: find.byType(Switch),
      );
      await tester.tap(toggleSwitch);
      await tester.pumpAndSettle();

      expect(setup.controller.artistVideoProfileEnabled, isFalse);
      expect(setup.storage.loadArtistVideoProfileEnabled(), isFalse);

      // Export portable preferences while disabled, turn back on, then restore
      // preferences and confirm `initialize()` loads the restored `false` value.
      final exported = setup.storage.portableSettings();
      expect(exported['kazu_artist_video_profile'], isFalse);
      await tester.runAsync(() async {
        await setup.controller.setArtistVideoProfileEnabled(true);
        expect(setup.controller.artistVideoProfileEnabled, isTrue);
        await setup.storage.restoreSettings(exported);
        await setup.controller.initialize();
      });
      expect(setup.controller.artistVideoProfileEnabled, isFalse);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ArtistDetailScreen streams Apple Music artist video without downloading and falls back to static portrait',
    (tester) async {
      final originalVideo = VideoPlayerPlatform.instance;
      final fakeVideo = _FakeCanvasVideoPlatform();
      VideoPlayerPlatform.instance = fakeVideo;
      addTearDown(() async {
        AnimatedCanvasCache.clearAll();
        VideoPlayerPlatform.instance = originalVideo;
        await fakeVideo.events.close();
      });

      final billieHtml =
          '''<html><script id="serialized-server-data">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'artists_1065981054_default.marker.ArtistDetailHeader-ArtistDetailHeader',
                      'itemKind': 'artistDetailHeader',
                      'items': [
                        {
                          'title': 'Billie Eilish',
                          'videoArtwork': {
                            'dictionary': {
                              'motionArtistSquare1x1': {'video': 'https://mvod.itunes.apple.com/artist/billie_master.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';
      final staticOnlyHtml =
          '''<html><script id="serialized-server-data">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'artists_999_default.marker.ArtistDetailHeader-ArtistDetailHeader',
                      'itemKind': 'artistDetailHeader',
                      'items': [
                        {'title': 'Static Artist', 'videoArtwork': null, 'wideVideoArtwork': null},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final mockClient = MockClient((request) async {
        final u = request.url.toString();
        if (u.endsWith('.mp4')) {
          fail('ArtistDetailScreen must stream only and never fetch .mp4: $u');
        }
        if (request.url.host == 'itunes.apple.com') {
          final term = (request.url.queryParameters['term'] ?? '')
              .toLowerCase();
          if (term.contains('billie')) {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'artistName': 'Billie Eilish',
                    'primaryGenreName': 'Alternative',
                    'artistLinkUrl': 'https://music.apple.com/us/artist/billie-eilish/1065981054',
                  },
                ],
              }),
              200,
            );
          }
          if (term.contains('static')) {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'artistName': 'Static Artist',
                    'primaryGenreName': 'Indie',
                    'artistLinkUrl':
                        'https://music.apple.com/us/artist/static-artist/999',
                  },
                ],
              }),
              200,
            );
          }
        }
        if (u.contains('/1065981054')) {
          return http.Response.bytes(utf8.encode(billieHtml), 200);
        }
        if (u.contains('/999')) {
          return http.Response.bytes(utf8.encode(staticOnlyHtml), 200);
        }
        if (u == 'https://mvod.itunes.apple.com/artist/billie_master.m3u8') {
          return http.Response('''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=3900000,VIDEO-RANGE=SDR,CODECS="avc1.640020",RESOLUTION=1080x1080
billie_1080.m3u8
''', 200);
        }
        if (u == 'https://mvod.itunes.apple.com/artist/billie_1080.m3u8') {
          return http.Response('''#EXTM3U
#EXT-X-MAP:URI="billie.mp4",BYTERANGE="512@0"
#EXTINF:3.5,
billie.mp4
#EXT-X-ENDLIST
''', 200);
        }
        return http.Response('{}', 404);
      });

      final env = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final dir = await Directory.systemTemp.createTemp('artist_detail_vid_');
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
        final f1 = File('${dir.path}/b1.mp3')..writeAsStringSync('a');
        final f2 = File('${dir.path}/s1.mp3')..writeAsStringSync('b');
        final storage = StorageService(prefs, dir);
        await storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
        await storage.saveTracks([
          AudioTrack(
            id: 't1',
            title: 'Birds of a Feather',
            artist: 'Billie Eilish',
            album: 'HIT ME HARD AND SOFT',
            filePath: f1.path,
            folderPath: dir.path,
            fileSizeBytes: 1024,
            dateAdded: DateTime(2026),
            durationMs: 210000,
            format: 'MP3',
          ),
          AudioTrack(
            id: 't2',
            title: 'Quiet Song',
            artist: 'Static Artist',
            album: 'Stillness',
            filePath: f2.path,
            folderPath: dir.path,
            fileSizeBytes: 1024,
            dateAdded: DateTime(2026),
            durationMs: 190000,
            format: 'MP3',
          ),
        ]);
        final catalog = CatalogScanService(storage, client: mockClient);
        final handler = _RestoringAudioHandler();
        handler.finishLoad.complete();
        final controller = _BackgroundTestController(storage, handler, catalog);
        addTearDown(controller.dispose);
        await controller.initialize();
        // Discover artist video profiles via the real stream-only controller
        // path inside runAsync so disk JSON cache Isolate.run completes cleanly.
        await controller.ensureArtistVideoProfile('Billie Eilish');
        await controller.ensureArtistVideoProfile('Static Artist');
        return (controller: controller, dir: dir);
      }))!;

      final billie = env.controller.artists.firstWhere(
        (a) => a.name == 'Billie Eilish',
      );
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: env.controller,
          child: MaterialApp(
            navigatorKey: navKey,
            navigatorObservers: [appRouteObserver],
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: ArtistDetailScreen(artist: billie),
          ),
        ),
      );
      await tester.pump();
      fakeVideo.events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 10),
          size: const Size(1080, 1080),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fakeVideo.creates, 1);
      expect(
        fakeVideo.createdUris.single,
        'https://mvod.itunes.apple.com/artist/billie_1080.m3u8',
      );
      expect(find.byType(FullBleedAnimatedCanvas), findsOneWidget);

      // Zero video files saved to app storage.
      final mediaFiles = env.dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.mp4') || f.path.endsWith('.m3u8'))
          .toList();
      expect(mediaFiles, isEmpty);

      // Covering ArtistDetailScreen briefly with a static route pauses & parks
      // the decoder so returning within 15s resumes in 0ms without re-creating
      // a new player.
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      );
      await tester.pumpAndSettle();
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(fakeVideo.creates, 1);

      // Staying covered past the 15s non-player cap automatically disposes the
      // parked artist decoder so memory & codec slots are freed cleanly.
      final disposalsBeforeExpiry = fakeVideo.disposals;
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 15));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(fakeVideo.disposals, greaterThan(disposalsBeforeExpiry));

      // Popping back starts a fresh stream; turning the setting OFF while it
      // is still initializing cancels and disposes it immediately.
      final disposalsBeforePop = fakeVideo.disposals;
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(fakeVideo.creates, 2);

      // Turning Artist video profiles OFF immediately cancels/disposes even
      // an in-flight initializing decoder and falls back to static portrait.
      await env.controller.setArtistVideoProfileEnabled(false);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.byType(FullBleedAnimatedCanvas), findsNothing);
      expect(fakeVideo.disposals, greaterThan(disposalsBeforePop));

      // Turning back ON with Wi-Fi-only while off Wi-Fi blocks streaming cleanly.
      await env.controller.setArtistVideoProfileEnabled(true);
      env.controller.options.wifi = false;
      await env.controller.setOption('wifi', true);
      await tester.pump();
      expect(find.byType(FullBleedAnimatedCanvas), findsNothing);
      await tester.pumpWidget(const SizedBox());
      env.controller.options.wifi = true;
      await env.controller.setOption('wifi', false);

      // Artist without Apple Music video falls back cleanly to static profile
      // without creating any video player.
      final createsBeforeStatic = fakeVideo.creates;
      final staticArtist = env.controller.artists.firstWhere(
        (a) => a.name == 'Static Artist',
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: env.controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: ArtistDetailScreen(
              key: ValueKey(staticArtist.id),
              artist: staticArtist,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(fakeVideo.creates, createsBeforeStatic);
      expect(find.byType(FullBleedAnimatedCanvas), findsNothing);
      expect(find.text('Static Artist'), findsWidgets);

      await tester.pumpWidget(const SizedBox());
    },
  );

  test('autoScanCatalog pre-discovers artist video stream URLs without downloading media files', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('km_artist_predisc_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final storage = StorageService(await SharedPreferences.getInstance(), dir);
    await storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion);
    final song = await File('${dir.path}/b.mp3').writeAsBytes([1]);
    final portrait = await File('${dir.path}/billie.jpg').writeAsBytes([2]);
    await storage.saveTracks([
      AudioTrack(
        id: 'b1',
        filePath: song.path,
        title: 'Lunch',
        artist: 'Billie Eilish',
        album: 'HIT ME HARD AND SOFT',
        durationMs: 180000,
        format: 'MP3',
        fileSizeBytes: 1,
        folderPath: dir.path,
        dateAdded: DateTime(2026),
      ),
    ]);
    final now = DateTime.now();
    // Pre-existing library artist who already has a cached static portrait
    // and genre, but hasn't had videoProfileChecked yet.
    await storage.saveCatalogScanCache({
      'symbolAlbumsV1': true,
      'albums': {
        'hit me hard and soft::billie eilish': AlbumScanResult(
          releaseType: 'Album',
          source: 'itunes',
          scannedAt: now,
          releaseTypeScanVersion:
              CatalogScanService.currentReleaseTypeScanVersion,
          animatedArtworkChecked: true,
          animatedArtworkQuality: StorageService.defaultAnimatedArtworkQuality,
          animatedArtworkVersion:
              CatalogScanService.currentAnimatedArtworkVersion,
        ).toJson(),
      },
      'artists': {
        'billie eilish': ArtistGenreResult(
          genres: ['Alternative'],
          source: 'itunes',
          scannedAt: now,
          imagePath: portrait.path,
          imageSource: 'apple_music',
          imageVersion: CatalogScanService.currentArtistImageVersion,
        ).toJson(),
      },
    });

    final html =
        '''<html><script id="serialized-server-data">${jsonEncode({
          'data': [
            {
              'data': {
                'sections': [
                  {
                    'id': 'artists_1065981054_default.marker.ArtistDetailHeader-ArtistDetailHeader',
                    'itemKind': 'artistDetailHeader',
                    'items': [
                      {
                        'title': 'Billie Eilish',
                        'videoArtwork': {
                          'dictionary': {
                            'motionArtistSquare1x1': {'video': 'https://mvod.itunes.apple.com/a/master.m3u8'},
                          },
                        },
                      },
                    ],
                  },
                ],
              },
            },
          ],
        })}</script></html>''';

    final catalog = CatalogScanService(
      storage,
      client: MockClient((req) async {
        final u = req.url.toString();
        if (u.endsWith('.mp4')) {
          fail('Pre-discovery must never download .mp4 video bytes: $u');
        }
        if (req.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'artistName': 'Billie Eilish',
                  'primaryGenreName': 'Alternative',
                  'artistLinkUrl': 'https://music.apple.com/us/artist/billie-eilish/1065981054',
                },
              ],
            }),
            200,
          );
        }
        if (u.contains('/1065981054')) {
          return http.Response.bytes(utf8.encode(html), 200);
        }
        if (u == 'https://mvod.itunes.apple.com/a/master.m3u8') {
          return http.Response('''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=3900000,VIDEO-RANGE=SDR,CODECS="avc1.640020",RESOLUTION=1080x1080
sq_1080.m3u8
''', 200);
        }
        if (u == 'https://mvod.itunes.apple.com/a/sq_1080.m3u8') {
          return http.Response(
            '#EXTM3U\n#EXTINF:3.5,\nsq.mp4\n#EXT-X-ENDLIST\n',
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );

    final controller = _MetadataController(storage, catalog);
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.firstScan.future.timeout(const Duration(seconds: 5));

    expect(
      controller.artistVideoStreamUrlFor('Billie Eilish'),
      'https://mvod.itunes.apple.com/a/sq_1080.m3u8',
    );
    final mediaFiles = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp4') || f.path.endsWith('.m3u8'))
        .toList();
    expect(mediaFiles, isEmpty);
  });

  testWidgets(
    'ArtistDetailScreen only shuffles queue when Shuffle button is active, and playSmartRadio caps queues at 75 tracks',
    (tester) async {
      final env = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final dir = await Directory.systemTemp.createTemp('artist_queue_cap_');
        final storage = StorageService(prefs, dir);
        addTearDown(() async {
          await storage.waitForCleanup();
          await storage.loadPlayHistory();
          try {
            if (await dir.exists()) await dir.delete(recursive: true);
          } catch (_) {}
        });
        await storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
        await storage.saveArtistVideoProfileEnabled(false);
        final tracks = <AudioTrack>[];
        for (var i = 0; i < 90; i++) {
          final f = File('${dir.path}/song_$i.mp3')..writeAsStringSync('x');
          tracks.add(
            AudioTrack(
              id: 'tr_$i',
              title: i < 4 ? 'Artist Track $i' : 'Library Track $i',
              artist: i < 4 ? 'Solo Artist' : 'Other ${i % 5}',
              album: 'Album ${i % 6}',
              filePath: f.path,
              folderPath: dir.path,
              fileSizeBytes: 1024,
              dateAdded: DateTime(2026),
              durationMs: 180000,
              format: 'MP3',
            ),
          );
        }
        await storage.saveTracks(tracks);
        final handler = _RestoringAudioHandler();
        handler.finishLoad.complete();
        final controller = _LocalMusicController(storage, handler);
        addTearDown(controller.dispose);
        await controller.initialize();
        return (controller: controller, handler: handler, tracks: tracks);
      }))!;

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 960);

      final artist = env.controller.artists.firstWhere(
        (a) => a.name == 'Solo Artist',
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: env.controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: ArtistDetailScreen(artist: artist),
          ),
        ),
      );
      await tester.pump();

      // Tapping a song on the Artist page when Shuffle is OFF does NOT shuffle.
      await tester.tap(find.text('Artist Track 1'));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(env.controller.shuffleEnabled, isFalse);
      expect(env.handler.currentTracks.length, 4);
      expect(env.handler.currentTrack?.title, 'Artist Track 1');

      // Enabling the Shuffle button on Artist page shuffles on next tap.
      final shuffleIcon = find.byIcon(Icons.shuffle_rounded).first;
      await tester.tap(shuffleIcon);
      await tester.pump();
      await tester.tap(find.text('Artist Track 2'));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(env.controller.shuffleEnabled, isTrue);
      expect(env.handler.currentTracks.length, 4);
      expect(env.handler.currentTrack?.title, 'Artist Track 2');

      // Randomized radio queues cap at max 75 tracks even with 90 tracks in library.
      await env.controller.playSmartRadio(
        env.tracks[10],
        source: const PlaybackSource(label: 'PLAYING FROM', title: 'Quick Play'),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(env.handler.currentTracks.length, 75);
      expect(env.handler.currentTracks.first.id, 'tr_10');

      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'autoDownloadLyrics caches uncached tracks, skips cached/sidecar/missed tracks, respects backgrounding, and Now Playing refresh replaces cached lyrics',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp('km_auto_lyrics_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final storage = StorageService(prefs, dir);
      await storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion);
      final cacheDir = await storage.lyricsCacheDir;

      AudioTrack makeTrack(String id, String title, DateTime added) {
        final f = File('${dir.path}/$id.mp3')..writeAsStringSync('audio');
        return AudioTrack(
          id: id,
          title: title,
          artist: 'Artist',
          album: 'Album',
          filePath: f.path,
          folderPath: dir.path,
          fileSizeBytes: 1024,
          dateAdded: added,
          durationMs: 200000,
          format: 'MP3',
        );
      }

      final tCached = makeTrack('t_cached', 'Already Cached', DateTime(2026, 1, 1));
      final tSidecar = makeTrack('t_sidecar', 'Has Sidecar', DateTime(2026, 1, 2));
      final tNew = makeTrack('t_new', 'Fresh Track', DateTime(2026, 1, 3));
      final tMiss = makeTrack('t_miss', 'Instrumental Track', DateTime(2026, 1, 4));

      await File('${cacheDir.path}/t_cached.lrc')
          .writeAsString('[00:01.00]Old cached lyrics\n');
      await File('${dir.path}/t_sidecar.lrc')
          .writeAsString('[00:01.00]Sidecar lyrics\n');

      await storage.saveTracks([tCached, tSidecar, tNew, tMiss]);
      await storage.measureDownloads();

      final requestedTitles = <String>[];
      var refreshPhase = false;
      final client = MockClient((request) async {
        final title =
            request.url.queryParameters['s'] ??
            request.url.queryParameters['track_name'] ??
            request.url.queryParameters['q'] ??
            '';
        requestedTitles.add(title);
        if (title.contains('Fresh Track') &&
            request.url.host == 'lrclib.net' &&
            request.url.path == '/api/get') {
          return http.Response(
            jsonEncode({
              'trackName': 'Fresh Track',
              'artistName': 'Artist',
              'duration': 200.0,
              'syncedLyrics': '[00:02.00]Auto-downloaded line\n',
            }),
            200,
          );
        }
        if (refreshPhase &&
            title.contains('Already Cached') &&
            request.url.host == 'lyrics-api.boidu.dev') {
          return http.Response(
            jsonEncode({
              'ttml': '<tt xmlns="http://www.w3.org/ns/ttml">'
                  '<body dur="03:20.000"><div>'
                  '<p begin="3.000" end="6.000">'
                  '<span begin="3.000" end="6.000">Refreshed TTML line</span>'
                  '</p></div></body></tt>',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final handler = _RestoringAudioHandler();
      handler.finishLoad.complete();
      final controller = _AutoLyricsTestController(
        storage,
        handler,
        LyricsService(storage, client: client),
      );
      addTearDown(controller.dispose);

      // Backgrounded app must NOT run autoDownloadLyrics.
      controller.onAppBackgrounded();
      await controller.initialize();
      await controller.autoDownloadLyrics();
      expect(requestedTitles, isEmpty);

      // Returning to foreground auto-downloads ONLY uncached tracks (skips
      // already cached and local sidecar tracks).
      await controller.onAppResumed();
      await controller.autoDownloadLyrics();
      expect(
        requestedTitles.any((q) => q.contains('Already Cached')),
        isFalse,
      );
      expect(requestedTitles.any((q) => q.contains('Has Sidecar')), isFalse);
      expect(File('${cacheDir.path}/t_new.lrc').existsSync(), isTrue);
      expect(
        storage.cacheBreakdown.value!.lyrics,
        File('${cacheDir.path}/t_cached.lrc').lengthSync() +
            File('${cacheDir.path}/t_new.lrc').lengthSync(),
      );

      // Second autoDownloadLyrics run must make ZERO requests (t_new is cached,
      // t_miss is in the 7-day miss cache).
      requestedTitles.clear();
      await controller.autoDownloadLyrics();
      expect(requestedTitles, isEmpty);

      // Play t_cached, then tap Now Playing Refresh (fetchLyricsOnline):
      // old .lrc must be deleted from cache and replaced with new .ttml.
      refreshPhase = true;
      await controller.playTracks([tCached, tNew]);
      final lyricsDeadline = DateTime.now().add(const Duration(seconds: 2));
      while (controller.currentLyrics == null &&
          DateTime.now().isBefore(lyricsDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(controller.currentLyrics?.lines.single.text, 'Old cached lyrics');

      await controller.fetchLyricsOnline();
      expect(File('${cacheDir.path}/t_cached.lrc').existsSync(), isFalse);
      expect(File('${cacheDir.path}/t_cached.ttml').existsSync(), isTrue);
      expect(
        controller.currentLyrics?.lines.single.text,
        'Refreshed TTML line',
      );
      expect(
        storage.cacheBreakdown.value!.lyrics,
        File('${cacheDir.path}/t_cached.ttml').lengthSync() +
            File('${cacheDir.path}/t_new.lrc').lengthSync(),
      );
    },
  );

  testWidgets(
    'Scan library metadata downloads lyrics with live progress so tracks play offline without Fetch online',
    (tester) async {
      late Directory dir;
      late Directory cacheDir;
      late StorageService storage;
      late _AutoLyricsTestController controller;
      late AudioTrack trackA;
      late AudioTrack trackB;
      var offline = false;
      var offlineRequests = 0;

      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('km_meta_lyrics_scan_');
        storage = StorageService(await SharedPreferences.getInstance(), dir);
        await storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
        cacheDir = await storage.lyricsCacheDir;

        AudioTrack makeTrack(String id, String title) {
          final f = File('${dir.path}/$id.mp3')..writeAsStringSync('audio');
          return AudioTrack(
            id: id,
            title: title,
            artist: 'Artist',
            album: 'Album',
            filePath: f.path,
            folderPath: dir.path,
            fileSizeBytes: 1024,
            dateAdded: DateTime(2026, 1, 1),
            durationMs: 200000,
            format: 'MP3',
          );
        }

        trackA = makeTrack('meta_a', 'Offline Song A');
        trackB = makeTrack('meta_b', 'Offline Song B');
        await storage.saveTracks([trackA, trackB]);
        // Pretend trackB was previously missed so we verify Scan library
        // metadata retries misses too.
        await storage.saveLyricsMissCache({
          trackB.id: DateTime.now().millisecondsSinceEpoch,
        });

        final client = MockClient((request) async {
          if (offline) {
            offlineRequests++;
            throw const SocketException('Offline');
          }
          final title =
              request.url.queryParameters['track_name'] ??
              request.url.queryParameters['s'] ??
              '';
          if (request.url.host == 'lrclib.net' &&
              request.url.path == '/api/get') {
            return http.Response(
              jsonEncode({
                'trackName': title,
                'artistName': 'Artist',
                'duration': 200.0,
                'syncedLyrics': '[00:02.00]Cached for $title\n',
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final handler = _RestoringAudioHandler();
        handler.finishLoad.complete();
        controller = _AutoLyricsTestController(
          storage,
          handler,
          LyricsService(storage, client: client),
        );
        // Start backgrounded so startup initialize() doesn't pre-download yet.
        controller.onAppBackgrounded();
        await controller.initialize();
        await storage.waitForCleanup();
        controller.onAppBackgrounded();
        // Flip back to foreground manually without triggering onAppResumed scan
        // by pausing auto-fetch during resume, then re-enabling before tap.
        await controller.setAutoFetchLyrics(false);
        await controller.onAppResumed();
        await controller.setAutoFetchLyrics(true);
        // Wait for any auto-download triggered by enabling auto-fetch (which
        // skips trackB because it's in the miss cache).
        await controller.autoDownloadLyrics();
      });

      addTearDown(() async {
        controller.dispose();
        await storage.waitForCleanup();
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      expect(File('${cacheDir.path}/meta_a.lrc').existsSync(), isTrue);
      expect(File('${cacheDir.path}/meta_b.lrc').existsSync(), isFalse);

      await tester.pumpWidget(
        ChangeNotifierProvider<MusicController>.value(
          value: controller,
          child: MaterialApp(
            theme: buildKazuTheme(KazuPalette.amoledDark),
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );

      // Music library no longer hosts online metadata scanning.
      await tester.ensureVisible(find.text('Music library'));
      await tester.tap(find.text('Music library'));
      await tester.pumpAndSettle();
      expect(find.text('Scan library metadata'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Downloads & storage hosts Scan & download all plus per-category Download missing.
      await tester.ensureVisible(find.text('Downloads & storage'));
      await tester.tap(find.text('Downloads & storage'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Scan & download all'));
      await tester.tap(find.text('Scan & download all'));
      await tester.pump();
      for (var i = 0;
          i < 80 &&
              (controller.isDownloadingLyrics ||
                  !File('${cacheDir.path}/meta_b.lrc').existsSync());
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(File('${cacheDir.path}/meta_b.lrc').existsSync(), isTrue);
      expect(controller.isDownloadingLyrics, isFalse);

      // Clearing Lyrics via its Clear button and tapping Lyrics -> Download missing lyrics re-downloads only Lyrics.
      await tester.tap(find.text('Clear').at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear').last);
      await tester.pump();
      for (var i = 0;
          i < 80 &&
              (controller.cleaningCache ||
                  File('${cacheDir.path}/meta_b.lrc').existsSync());
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(File('${cacheDir.path}/meta_b.lrc').existsSync(), isFalse);
      await tester.tap(find.text('Lyrics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download missing lyrics'));
      await tester.pump();
      for (var i = 0;
          i < 80 &&
              (controller.isDownloadingLyrics ||
                  !File('${cacheDir.path}/meta_b.lrc').existsSync());
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(File('${cacheDir.path}/meta_b.lrc').existsSync(), isTrue);

      // Now turn Wi-Fi completely offline and play trackB: cached lyrics must
      // load immediately with zero online requests.
      offline = true;
      await tester.runAsync(() async {
        await controller.playTracks([trackB, trackA]);
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (controller.currentLyrics == null &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();
      expect(
        controller.currentLyrics?.lines.single.text,
        'Cached for Offline Song B',
      );
      expect(offlineRequests, 0);

      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'Scan on startup is enabled by default, runs silently off-thread without permission popups, preserves edits, defers while backgrounded, and skips UI churn when unchanged',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('km_startup_autoscan_');
      final musicDir = Directory('${dir.path}/music')..createSync();
      final excludedDir = Directory('${musicDir.path}/ringtones')..createSync();
      final oldFile = File('${musicDir.path}/existing_song.mp3')
        ..writeAsStringSync('audio-old');
      final newFile = File('${musicDir.path}/fresh_song.mp3')
        ..writeAsStringSync('audio-new');
      File('${excludedDir.path}/alarm.mp3').writeAsStringSync('audio-excl');

      final storage = StorageService(
        await SharedPreferences.getInstance(),
        dir,
      );
      await storage.saveOnboardingCompleted(true);
      await storage.saveWatchedFolders([musicDir.path]);
      await storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion);
      await storage.options.set('excluded', [excludedDir.path]);
      storage.options.wifi = false;

      // Default must be enabled.
      expect(storage.options.flag('startup'), isTrue);

      final editedExisting = AudioTrack(
        id: 'existing_1',
        title: 'My Custom Edited Title',
        artist: 'Custom Artist',
        album: 'Custom Album',
        filePath: oldFile.path,
        folderPath: musicDir.path,
        fileSizeBytes: oldFile.lengthSync(),
        dateAdded: DateTime(2026, 1, 1),
        durationMs: 210000,
        format: 'MP3',
      );
      await storage.saveTracks([editedExisting]);

      // 1. Without granted permission, silent startup scan must NOT pop up a
      //    permission prompt or show an error state.
      final deniedScanner = _TrackingStartupScanner(storage)
        ..hasPermission = false;
      final deniedHandler = _RestoringAudioHandler()..finishLoad.complete();
      final deniedCtrl = _StartupScanTestController(
        storage,
        deniedScanner,
        deniedHandler,
      );
      await deniedCtrl.initialize();
      await deniedCtrl.waitForStartupScan();
      expect(deniedScanner.hasPermissionCalls, 1);
      expect(deniedScanner.ensurePermissionCalls, 0);
      expect(deniedScanner.presenceScanCalls, 0);
      expect(deniedCtrl.errorMessage, isNull);
      expect(deniedCtrl.viewState, LibraryViewState.data);
      expect(deniedCtrl.allTracks.length, 1);
      deniedCtrl.dispose();

      // 2. When backgrounded at cold start, startup scan waits until foreground
      //    resume, then discovers ONLY fresh_song.mp3, skips excluded folders,
      //    preserves My Custom Edited Title, and never sets isScanning/loading.
      final scanner = _TrackingStartupScanner(storage)..hasPermission = true;
      final handler = _RestoringAudioHandler()..finishLoad.complete();
      final ctrl = _StartupScanTestController(
        storage,
        scanner,
        handler,
        startupScanDelay: Duration.zero,
      );
      var initialized = false;
      var sawScanningFlag = false;
      var sawLoadingAfterInit = false;
      var notifyCount = 0;
      ctrl.addListener(() {
        notifyCount++;
        if (ctrl.isScanning) sawScanningFlag = true;
        if (initialized && ctrl.viewState == LibraryViewState.loading) {
          sawLoadingAfterInit = true;
        }
      });

      ctrl.onAppBackgrounded();
      await ctrl.initialize();
      initialized = true;
      await ctrl.waitForStartupScan();
      expect(scanner.presenceScanCalls, 0);
      expect(ctrl.allTracks.length, 1);

      await ctrl.onAppResumed();
      await ctrl.waitForStartupScan();
      expect(scanner.hasPermissionCalls, 1);
      expect(scanner.ensurePermissionCalls, 0);
      expect(scanner.presenceScanCalls, 1);
      expect(sawScanningFlag, isFalse);
      expect(sawLoadingAfterInit, isFalse);
      expect(ctrl.allTracks.length, 2);
      expect(
        ctrl.allTracks
            .firstWhere((t) => p.equals(t.filePath, oldFile.path))
            .title,
        'My Custom Edited Title',
      );
      expect(
        ctrl.allTracks.any((t) => p.equals(t.filePath, newFile.path)),
        isTrue,
      );
      expect(
        ctrl.allTracks.any((t) => t.filePath.contains('ringtones')),
        isFalse,
      );

      // 3. Re-running silent startup scan with zero changes emits zero UI notifications.
      notifyCount = 0;
      final secondAdded = await ctrl.scanDeviceMusic(onlyNew: true, silent: true);
      expect(secondAdded, 0);
      expect(notifyCount, 0);

      ctrl.dispose();

      // 4. Turning Scan on startup OFF prevents scanning on initialize().
      await storage.options.set('startup', false);
      final offScanner = _TrackingStartupScanner(storage)..hasPermission = true;
      final offHandler = _RestoringAudioHandler()..finishLoad.complete();
      final offCtrl = _StartupScanTestController(
        storage,
        offScanner,
        offHandler,
      );
      await offCtrl.initialize();
      await offCtrl.waitForStartupScan();
      expect(offScanner.hasPermissionCalls, 0);
      expect(offScanner.presenceScanCalls, 0);
      offCtrl.dispose();

      await storage.waitForCleanup();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    },
  );

  test(
    'restarting app does not re-scan cached metadata, clean misses, or rate-limited lookups, and metadata cache stays unlimited across media cache clears/limits',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('km_meta_restart_');
      addTearDown(() {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final prefs = await SharedPreferences.getInstance();
      final storage1 = StorageService(prefs, dir);
      await storage1.saveTagSchemaVersion(
        StorageService.currentTagSchemaVersion,
      );
      await storage1.saveAutoFetchLyrics(false);
      await storage1.options.set('startup', false);

      final track1 = AudioTrack(
        id: 'mr1',
        filePath: (await File('${dir.path}/hit.mp3').writeAsBytes([1])).path,
        title: 'Big Hit',
        artist: 'Pop Star',
        album: 'Chart Album',
        durationMs: 200000,
        format: 'MP3',
        fileSizeBytes: 1,
        folderPath: dir.path,
        dateAdded: DateTime(2026),
      );
      final track2 = AudioTrack(
        id: 'mr2',
        filePath: (await File('${dir.path}/rare.mp3').writeAsBytes([2])).path,
        title: 'Rare Demo',
        artist: 'Local Producer',
        album: 'Unreleased Bootleg',
        durationMs: 180000,
        format: 'MP3',
        fileSizeBytes: 1,
        folderPath: dir.path,
        dateAdded: DateTime(2026),
      );
      await storage1.saveTracks([track1, track2]);

      // Launch 1:
      // - Chart Album: iTunes succeeds, MusicBrainz returns 503 (rate limit).
      // - Unreleased Bootleg / Local Producer: clean 200 empty misses (no match,
      //   no genre, no portrait, no video).
      var mbCalls = 0;
      var allowMb200 = false;
      final launch1Urls = <Uri>[];
      http.Client makeClient(List<Uri> log) => MockClient((request) async {
        final uri = request.url;
        log.add(uri);
        if (uri.host == 'musicbrainz.org') {
          mbCalls++;
          if (!allowMb200) return http.Response('Rate limited', 503);
          return http.Response(
            jsonEncode({
              'release-groups': [
                {
                  'title': 'Chart Album',
                  'primary-type': 'Album',
                  'first-release-date': '2024-05-01',
                  'artist-credit': [
                    {'name': 'Pop Star'},
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (uri.host == 'itunes.apple.com') {
          final term = (uri.queryParameters['term'] ?? '').toLowerCase();
          if (term.contains('chart album')) {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'collectionName': 'Chart Album',
                    'artistName': 'Pop Star',
                    'trackCount': 12,
                    'primaryGenreName': 'Pop',
                    'releaseDate': '2024-05-01T07:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          if (uri.queryParameters['entity'] == 'musicArtist' &&
              term.contains('pop star')) {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'artistName': 'Pop Star',
                    'primaryGenreName': 'Pop',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'resultCount': 0, 'results': []}),
            200,
          );
        }
        if (uri.host == 'api.deezer.com') {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('{}', 404);
      });

      final catalog1 = CatalogScanService(storage1, client: makeClient(launch1Urls));
      final ctrl1 = _MetadataController(storage1, catalog1);
      await ctrl1.initialize();
      await ctrl1.firstScan.future.timeout(const Duration(seconds: 5));
      await catalog1.flushChanges();
      await storage1.waitForCleanup();

      // MusicBrainz 503 on Chart Album backed off so Unreleased Bootleg didn't
      // hammer MusicBrainz again in the same scan.
      expect(mbCalls, 1);
      expect(
        catalog1.getCachedAlbum('Chart Album', 'Pop Star')?.genre,
        'Pop',
      );
      expect(
        catalog1.getCachedArtist('Local Producer')?.genreChecked,
        isTrue,
      );
      expect(
        catalog1.getCachedArtist('Local Producer')?.imageVersion,
        CatalogScanService.currentArtistImageVersion,
      );
      ctrl1.dispose();

      // Simulate full app restart (brand-new StorageService, CatalogScanService,
      // and MusicController reading from the same disk cache), even with all
      // media caches set to Disabled (-1) and cleared:
      // 1. Metadata cache remains intact (unlimited, never cleared by media limits).
      // 2. Startup autoScanCatalog makes ZERO network requests and NEVER flips
      //    isScanningCatalog to true!
      final storage2 = StorageService(prefs, dir);
      await storage2.saveCacheLimit(-1);
      await storage2.trimDownloads({}, clear: true);
      final launch2Urls = <Uri>[];
      final catalog2 = CatalogScanService(storage2, client: makeClient(launch2Urls));
      final ctrl2 = _MetadataController(storage2, catalog2);
      var sawScanningOnRestart = false;
      ctrl2.addListener(() {
        if (ctrl2.isScanningCatalog) sawScanningOnRestart = true;
      });
      await ctrl2.initialize();
      await ctrl2.firstScan.future.timeout(const Duration(seconds: 5));
      await storage2.waitForCleanup();

      expect(launch2Urls, isEmpty);
      expect(sawScanningOnRestart, isFalse);
      expect(
        catalog2.getCachedAlbum('Chart Album', 'Pop Star')?.genre,
        'Pop',
      );
      expect(
        catalog2.getCachedArtist('Pop Star')?.genres,
        ['Pop'],
      );

      // Explicit user action ("Scan & download all" clears cooldowns) retries
      // previously rate-limited Chart Album and completes its MusicBrainz version.
      allowMb200 = true;
      ctrl2.clearCatalogCooldowns();
      await ctrl2.autoScanCatalog();
      await catalog2.flushChanges();
      expect(launch2Urls, isNotEmpty);
      expect(
        catalog2
            .getCachedAlbum('Chart Album', 'Pop Star')
            ?.releaseTypeScanVersion,
        CatalogScanService.currentReleaseTypeScanVersion,
      );

      ctrl2.dispose();
    },
  );
}

class _TrackingStartupScanner extends LibraryScanner {
  _TrackingStartupScanner(super.storage);

  bool hasPermission = true;
  int hasPermissionCalls = 0;
  int ensurePermissionCalls = 0;
  int presenceScanCalls = 0;

  @override
  Future<bool> hasAudioPermission() async {
    hasPermissionCalls++;
    return hasPermission;
  }

  @override
  Future<bool> ensureAudioPermission() async {
    ensurePermissionCalls++;
    return hasPermission;
  }

  @override
  Future<({List<AudioTrack> added, Set<String> present})>
  scanNewFilesWithPresence(List<String> dirs, Set<String> known) {
    presenceScanCalls++;
    return super.scanNewFilesWithPresence(dirs, known);
  }
}

class _StartupScanTestController extends MusicController {
  _StartupScanTestController(
    StorageService storage,
    LibraryScanner scanner,
    KazuAudioHandler handler, {
    super.startupScanDelay = Duration.zero,
  }) : super(
         storage: storage,
         scanner: scanner,
         audioHandler: handler,
         lyricsAutoDownloadDelay: Duration.zero,
       );

  @override
  Future<void> autoScanCatalog({
    bool forceRefresh = false,
    Set<String>? importedPaths,
  }) async {}

  @override
  Future<void> autoDownloadLyrics({
    Set<String>? importedPaths,
    bool forceRetryMisses = false,
  }) async {}
}

class _LifecyclePlayer extends Fake implements AudioPlayer {
  int playCalls = 0;
  int loadCalls = 0;
  int stopCalls = 0;
  bool failNextPlay = false;
  bool stallAfterPreload = false;
  bool bufferAfterPreload = false;
  final recoveredPlay = Completer<void>();
  final _eventController = StreamController<PlaybackEvent>.broadcast();
  final _stateController = StreamController<ProcessingState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _indexController = StreamController<int?>.broadcast();
  final _playingController = StreamController<bool>.broadcast();

  void emitPosition(Duration pos) {
    position = pos;
    _positionController.add(pos);
  }

  void simulateBackgroundIdleReset() {
    currentIndex = null;
    _indexController.add(null);
    position = Duration.zero;
    _positionController.add(Duration.zero);
    playing = false;
    _playingController.add(false);
    processingState = ProcessingState.idle;
    _stateController.add(ProcessingState.idle);
    emitEvent();
  }

  void emitState(ProcessingState state) {
    processingState = state;
    _stateController.add(state);
    emitEvent();
  }

  void emitEvent() {
    _eventController.add(
      PlaybackEvent(
        processingState: processingState,
        updatePosition: position,
        currentIndex: currentIndex,
      ),
    );
  }

  @override
  bool playing = false;

  @override
  double volume = 1;

  @override
  Duration position = Duration.zero;

  @override
  Duration? duration = const Duration(minutes: 3);

  @override
  Duration bufferedPosition = Duration.zero;

  @override
  double speed = 1.0;

  @override
  LoopMode loopMode = LoopMode.off;

  @override
  int? currentIndex;

  @override
  ProcessingState processingState = ProcessingState.idle;

  @override
  bool get shuffleModeEnabled => false;

  @override
  Stream<PlaybackEvent> get playbackEventStream => _eventController.stream;

  @override
  Stream<PositionDiscontinuity> get positionDiscontinuityStream =>
      const Stream.empty();

  @override
  Stream<LoopMode> get loopModeStream => const Stream.empty();

  @override
  Stream<int?> get currentIndexStream => _indexController.stream;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<ProcessingState> get processingStateStream => Stream.multi((events) {
    events.add(processingState);
    if (bufferAfterPreload && processingState == ProcessingState.buffering) {
      return;
    }
    final sub = _stateController.stream.listen(events.add);
    events.onCancel = sub.cancel;
  });

  @override
  Stream<Duration> get positionStream => Stream.multi((events) {
    events.add(position);
    final sub = _positionController.stream.listen(events.add);
    events.onCancel = sub.cancel;
  });

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    loadCalls++;
    currentIndex = initialIndex ?? 0;
    position = initialPosition ?? Duration.zero;
    processingState = bufferAfterPreload && loadCalls == 1
        ? ProcessingState.buffering
        : ProcessingState.ready;
    return const Duration(minutes: 3);
  }

  @override
  Future<void> insertAudioSource(int index, AudioSource audioSource) async {}

  @override
  Future<void> stop() async {
    stopCalls++;
    playing = false;
    currentIndex = null;
    position = Duration.zero;
    processingState = ProcessingState.idle;
  }

  @override
  Future<void> pause() async {
    playing = false;
    _playingController.add(false);
  }

  @override
  Future<void> play() async {
    expect(processingState, ProcessingState.ready);
    playCalls++;
    playing = true;
    _playingController.add(true);
    emitEvent();
    if (failNextPlay) {
      failNextPlay = false;
      throw StateError('Native player disconnected');
    }
    if (playCalls > 1 && !recoveredPlay.isCompleted) recoveredPlay.complete();
  }

  @override
  Future<void> setVolume(double volume) async {
    if (stallAfterPreload && loadCalls > 0) {
      stallAfterPreload = false;
      await Completer<void>().future;
    }
    this.volume = volume;
  }

  @override
  Future<void> dispose() async {
    await _eventController.close();
    await _stateController.close();
    await _positionController.close();
    await _indexController.close();
    await _playingController.close();
  }
}

class _FakeCanvasVideoPlatform extends VideoPlayerPlatform {
  int creates = 0;
  int disposals = 0;
  int plays = 0;
  int pauses = 0;
  final List<String?> createdUris = <String?>[];
  final events = StreamController<VideoEvent>.broadcast();

  @override
  Future<void> init() async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    createdUris.add(options.dataSource.uri);
    return ++creates;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events.stream;
  @override
  Future<void> dispose(int playerId) async {
    disposals++;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> pause(int playerId) async {
    pauses++;
  }

  @override
  Future<void> play(int playerId) async {
    plays++;
  }

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

class _BackgroundTestController extends MusicController {
  _BackgroundTestController(
    StorageService storage,
    KazuAudioHandler handler,
    CatalogScanService catalog,
  ) : super(
        storage: storage,
        scanner: LibraryScanner(storage),
        audioHandler: handler,
        catalogScanService: catalog,
      );

  bool _allowScan = false;

  Future<void> runIntentionalCatalogScan({Set<String>? importedPaths}) async {
    _allowScan = true;
    try {
      await super.autoScanCatalog(
        forceRefresh: true,
        importedPaths: importedPaths,
      );
    } finally {
      _allowScan = false;
    }
  }

  @override
  Future<void> autoScanCatalog({
    bool forceRefresh = false,
    Set<String>? importedPaths,
  }) async {
    if (_allowScan) {
      await super.autoScanCatalog(
        forceRefresh: forceRefresh,
        importedPaths: importedPaths,
      );
    }
  }

  @override
  Future<void> autoDownloadLyrics({
    Set<String>? importedPaths,
    bool forceRetryMisses = false,
  }) async {}
}

class _RecordingFolderScanner extends LibraryScanner {
  _RecordingFolderScanner(super.storage);

  List<AudioTrack> imported = [];
  @override
  Future<List<AudioTrack>> importFiles() async => imported;

  int defaultLookups = 0;
  List<String>? scanned;

  @override
  Future<bool> ensureAudioPermission() async => true;

  @override
  Future<List<String>> existingDefaultDirectories() async {
    defaultLookups++;
    return ['default-music'];
  }

  @override
  Future<List<AudioTrack>> scanDirectories(List<String> directoryPaths) async {
    scanned = List.of(directoryPaths);
    return [];
  }
}

class _MetadataController extends MusicController {
  _MetadataController(
    StorageService storage,
    CatalogScanService service, {
    LibraryScanner? scanner,
  }) : super(
         storage: storage,
         scanner: scanner ?? LibraryScanner(storage),
         audioHandler: _RestoringAudioHandler(),
         catalogScanService: service,
       );
  final firstScan = Completer<void>();
  final scans = <Set<String>?>[];
  @override
  Future<void> autoScanCatalog({
    bool forceRefresh = false,
    Set<String>? importedPaths,
  }) async {
    scans.add(importedPaths);
    await super.autoScanCatalog(
      forceRefresh: forceRefresh,
      importedPaths: importedPaths,
    );
    if (!firstScan.isCompleted) firstScan.complete();
  }

  @override
  Future<void> autoDownloadLyrics({
    Set<String>? importedPaths,
    bool forceRetryMisses = false,
  }) async {}
}

class _LocalMusicController extends MusicController {
  final StorageService storage;
  _LocalMusicController(
    this.storage,
    KazuAudioHandler handler, {
    LibraryScanner? scanner,
  }) : super(
         storage: storage,
         scanner: scanner ?? LibraryScanner(storage),
         audioHandler: handler,
       );

  @override
  Future<void> autoScanCatalog({
    bool forceRefresh = false,
    Set<String>? importedPaths,
  }) async {}

  @override
  Future<void> autoDownloadLyrics({
    Set<String>? importedPaths,
    bool forceRetryMisses = false,
  }) async {}

  @override
  Future<String> loadRawLyricsForEditing(AudioTrack track) async => '';

  @override
  Future<bool> hasCustomLyrics(AudioTrack track) async => false;
}

class _AutoLyricsTestController extends MusicController {
  _AutoLyricsTestController(
    StorageService storage,
    KazuAudioHandler handler,
    LyricsService lyricsService,
  ) : super(
        storage: storage,
        scanner: LibraryScanner(storage),
        audioHandler: handler,
        lyricsService: lyricsService,
        lyricsAutoDownloadDelay: Duration.zero,
      );

  @override
  Future<void> autoScanCatalog({
    bool forceRefresh = false,
    Set<String>? importedPaths,
  }) async {}
}

class _RestoringAudioHandler extends BaseAudioHandler
    implements KazuAudioHandler {
  final loadStarted = Completer<void>();
  final finishLoad = Completer<void>();
  int playCalls = 0;
  int loadCalls = 0;
  Completer<void>? blockNextSwitch;
  Duration initialPosition = Duration.zero;

  @override
  Future<void> Function()? onBeforeTaskRemoved;
  @override
  void Function(String, Duration?)? onNaturalEnd;
  @override
  void Function(Duration?)? onHistorySeek;

  @override
  Future<void> seek(Duration position) async {
    onHistorySeek?.call(null);
    positions.add(position);
    onHistorySeek?.call(position);
  }

  @override
  bool hasLoadedAudio = false;

  @override
  bool get isPlaybackRunning => false;

  @override
  bool isMutatingQueue = false;

  @override
  SleepTimerMode get sleepMode => SleepTimerMode.off;

  @override
  bool get isEqualizerSupported => false;

  @override
  Duration get livePosition => initialPosition;

  @override
  Duration? get liveDuration => null;

  @override
  void setShuffleFlagOnly(bool enabled) {}

  @override
  List<AudioTrack> currentTracks = [];

  @override
  AudioTrack? currentTrack;

  @override
  int? get currentIndex =>
      currentTrack == null ? null : currentTracks.indexOf(currentTrack!);

  @override
  Stream<bool> get playingStream => playing.stream;
  final playing = StreamController<bool>.broadcast(sync: true);
  final positions = StreamController<Duration>.broadcast(sync: true);
  final indices = StreamController<int?>.broadcast(sync: true);

  @override
  Stream<Duration> get positionStream => positions.stream;

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<int?> get currentIndexStream => indices.stream;

  @override
  Stream<bool> get shuffleModeEnabledStream => const Stream.empty();

  @override
  Stream<LoopMode> get loopModeStream => const Stream.empty();

  @override
  Stream<Duration?> get sleepRemainingStream => const Stream.empty();

  @override
  Future<void> configureEqualizer({
    required bool enabled,
    required List<double> gainsDb,
  }) async {}

  @override
  Future<void> playTrackAt(int index) async {
    currentTrack = currentTracks[index];
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    final updated = [...currentTracks];
    updated.insert(newIndex, updated.removeAt(oldIndex));
    currentTracks = updated;
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    final wasCurrent = currentIndex == index;
    currentTracks = [...currentTracks]..removeAt(index);
    if (wasCurrent) currentTrack = currentTracks.firstOrNull;
  }

  @override
  void updateTracksMetadata(Map<String, AudioTrack> updatedById) {
    currentTracks = currentTracks
        .map((track) => updatedById[track.id] ?? track)
        .toList();
    currentTrack = updatedById[currentTrack?.id] ?? currentTrack;
  }

  @override
  Future<void> playTrackList(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool autoPlay = true,
    List<AudioTrack>? unshuffledSource,
  }) async {
    currentTracks = tracks;
    currentTrack = tracks[initialIndex];
    this.initialPosition = initialPosition;
    if (++loadCalls == 1) {
      isMutatingQueue = true;
      loadStarted.complete();
      try {
        await finishLoad.future;
      } finally {
        isMutatingQueue = false;
      }
    }
    final block = blockNextSwitch;
    blockNextSwitch = null;
    if (block != null) await block.future;
    hasLoadedAudio = true;
    if (autoPlay) await play();
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> restoreFullVolumeAndFocus() async {}

  @override
  void configureOutput(Object options) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
