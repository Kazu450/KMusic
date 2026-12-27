import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/models/listening_history.dart';
import 'package:kazu_music/screens/collection_detail_screen.dart';
import 'package:kazu_music/screens/home_shell.dart';
import 'package:kazu_music/screens/listening_history_screen.dart';
import 'package:kazu_music/screens/now_playing_screen.dart';
import 'package:kazu_music/widgets/synced_lyrics_view.dart';
import 'package:kazu_music/screens/onboarding_screen.dart';
import 'package:kazu_music/screens/replay_screen.dart';
import 'package:kazu_music/services/audio_handler.dart';
import 'package:kazu_music/services/library_scanner.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:kazu_music/state/music_controller.dart';
import 'package:kazu_music/theme/app_theme.dart';
import 'package:kazu_music/theme/app_tokens.dart';
import 'package:kazu_music/widgets/track_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
  setupQueue({List<PlayEvent> history = const []}) async {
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
          title: id,
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          durationMs: 180000,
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
    addTearDown(controller.dispose);
    return (controller: controller, handler: handler);
  }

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

    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    expect(find.text('$previousYear Rewind'), findsOneWidget);
    expect(find.text('January'), findsNothing);
    expect(find.byTooltip('Backup & restore'), findsOneWidget);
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

      expect(find.text('KMusic'), findsOneWidget);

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

  testWidgets('OnboardingScreen is unboxed, navigates all steps, and updates Now Playing style', (tester) async {
    final controller = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('kmusic-onboarding');
      addTearDown(() => directory.delete(recursive: true));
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

    // Welcome step: unboxed (zero ElevatedButton or rounded ClipRRect cards), zero transient callbacks when reduced motion is on.
    expect(find.text('WELCOME TO'), findsOneWidget);
    expect(find.text('Get Started'), findsOneWidget);
    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(ClipRRect), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);

    // Step 2: Now Playing style (Standard vs Immersive).
    await tester.tap(find.text('Get Started'));
    await tester.pumpAndSettle();
    expect(find.text('NOW PLAYING'), findsOneWidget);
    expect(find.text('Standard'), findsOneWidget);
    expect(find.text('Immersive'), findsOneWidget);
    expect(controller.nowPlayingLayout, NowPlayingLayout.immersive);

    await tester.ensureVisible(find.text('Standard'));
    await tester.tap(find.text('Standard'));
    await tester.pumpAndSettle();
    expect(controller.nowPlayingLayout, NowPlayingLayout.classic);

    // Step 3: Permissions.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('PERMISSIONS'), findsOneWidget);
    expect(find.text('Music & Audio'), findsOneWidget);
    expect(find.text('All Files Access'), findsOneWidget);

    // Step 4: Library setup.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('YOUR LIBRARY'), findsOneWidget);
    expect(find.text('Start Listening'), findsOneWidget);

    // Back returns to Permissions step cleanly.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('PERMISSIONS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('addTrackToQueue inserts songs in Spotify-style FIFO Up Next order', () async {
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

    expect(
      handler.currentTracks.map((t) => t.id).toList(),
      ['t1', 'nextFirst', 'qA', 'qB', 't2', 't3'],
    );
  });

  test('notification duck focus event never pauses playback or lowers volume', () async {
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

    // Permanent focus loss (another media player) -> pauses cleanly.
    handler.handleAndroidAudioFocus(AndroidAudioFocus.loss);
    await Future<void>.delayed(Duration.zero);
    expect(player.playing, isFalse);
  });
}

class _LifecyclePlayer extends Fake implements AudioPlayer {
  int playCalls = 0;
  int loadCalls = 0;
  int stopCalls = 0;
  bool failNextPlay = false;
  bool stallAfterPreload = false;
  bool bufferAfterPreload = false;
  final recoveredPlay = Completer<void>();

  @override
  bool playing = false;

  @override
  double volume = 1;

  @override
  Duration position = Duration.zero;

  @override
  int? currentIndex;

  @override
  ProcessingState processingState = ProcessingState.idle;

  @override
  bool get shuffleModeEnabled => false;

  @override
  Stream<PlaybackEvent> get playbackEventStream => const Stream.empty();

  @override
  Stream<LoopMode> get loopModeStream => const Stream.empty();

  @override
  Stream<int?> get currentIndexStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<ProcessingState> get processingStateStream => Stream.multi((events) {
    events.add(processingState);
    if (!bufferAfterPreload || processingState != ProcessingState.buffering) {
      events.close();
    }
  });

  @override
  Stream<Duration> get positionStream => Stream.value(position);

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
  }

  @override
  Future<void> play() async {
    expect(processingState, ProcessingState.ready);
    playCalls++;
    playing = true;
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
  Future<void> dispose() async {}
}

class _RecordingFolderScanner extends LibraryScanner {
  _RecordingFolderScanner(super.storage);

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

class _LocalMusicController extends MusicController {
  _LocalMusicController(
    StorageService storage,
    KazuAudioHandler handler, {
    LibraryScanner? scanner,
  }) : super(
         storage: storage,
         scanner: scanner ?? LibraryScanner(storage),
         audioHandler: handler,
       );

  @override
  Future<void> autoScanCatalog({bool forceRefresh = false}) async {}

  @override
  Future<String> loadRawLyricsForEditing(AudioTrack track) async => '';

  @override
  Future<bool> hasCustomLyrics(AudioTrack track) async => false;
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
  Stream<bool> get playingStream => const Stream.empty();

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<int?> get currentIndexStream => const Stream.empty();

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
  Future<void> removeQueueItemAt(int index) async {
    final removed = currentTracks[index];
    currentTracks = [...currentTracks]..removeAt(index);
    if (currentTrack == removed) currentTrack = currentTracks.firstOrNull;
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
