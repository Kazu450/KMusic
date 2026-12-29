import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/widgets/animated_artwork_canvas.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Player extends VideoPlayerPlatform {
  int disposals = 0;
  int creates = 0;
  int plays = 0;
  final events = StreamController<VideoEvent>.broadcast();
  final _perPlayer = <int, StreamController<VideoEvent>>{};

  StreamController<VideoEvent> _controllerFor(int playerId) =>
      _perPlayer.putIfAbsent(playerId, () {
        final ctrl = StreamController<VideoEvent>.broadcast();
        events.stream.listen((e) {
          if (!ctrl.isClosed) ctrl.add(e);
        });
        return ctrl;
      });

  void emitInitialized(int playerId) {
    _controllerFor(playerId).add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 10),
        size: const Size(300, 400),
      ),
    );
  }

  Future<void> close() async {
    await events.close();
    for (final c in _perPlayer.values) {
      await c.close();
    }
  }

  @override
  Future<void> init() async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = ++creates;
    _controllerFor(id);
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _controllerFor(playerId).stream;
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
  Future<void> pause(int playerId) async {}
  @override
  Future<void> play(int playerId) async {
    plays++;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(seconds: 1);
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const Text('motion');
}

void main() {
  testWidgets(
    'unused covers expire after 30 seconds and reuse cancels expiry',
    (tester) async {
      final original = VideoPlayerPlatform.instance;
      final player = _Player();
      VideoPlayerPlatform.instance = player;
      addTearDown(() async {
        AnimatedCanvasCache.clearAll();
        VideoPlayerPlatform.instance = original;
        await player.events.close();
      });
      const url = 'https://example.org/tall.m3u8';
      Future<void> prepare() async {
        AnimatedCanvasCache.prewarmForClosedPlayer(url);
        await tester.pump();
        player.events.add(
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: const Duration(seconds: 10),
            size: const Size(300, 400),
          ),
        );
        await tester.pump();
      }

      await tester.pumpWidget(const SizedBox());
      await prepare();
      expect(player.creates, 1);
      expect(AnimatedCanvasCache.protectedPaths, contains(url));
      await tester.pump(const Duration(seconds: 30));
      expect(AnimatedCanvasCache.protectedPaths, isNot(contains(url)));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(player.disposals, 1);
      AnimatedCanvasCache.setPlayingSource(url);
      AnimatedCanvasCache.prewarmForClosedPlayer(url);
      await tester.pump();
      AnimatedCanvasCache.prewarmLocal(
        'https://example.org/next.m3u8',
        allowStream: true,
      );
      await prepare();
      expect(player.creates, 2);
      await tester.pump(const Duration(seconds: 31));
      expect(player.plays, 0);
      final cover = AnimatedCanvasCache.take(url)!;
      AnimatedCanvasCache.park(url, cover, fromPlayer: true);
      await tester.pump(const Duration(seconds: 31));
      expect(AnimatedCanvasCache.protectedPaths, contains(url));
      AnimatedCanvasCache.setPlayingSource(null);
      await tester.pump(const Duration(seconds: 29));
      expect(AnimatedCanvasCache.take(url), same(cover));
      await tester.pump(const Duration(seconds: 2));
      expect(player.disposals, 1);
      AnimatedCanvasCache.park(url, cover, fromPlayer: true);
      await tester.pump(const Duration(seconds: 30));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(player.disposals, 2);
      expect(AnimatedCanvasCache.take(url), isNull);
    },
  );
  testWidgets(
    'immediate open replaces obsolete prewarm and joins the new stream',
    (tester) async {
      final original = VideoPlayerPlatform.instance;
      final player = _Player();
      VideoPlayerPlatform.instance = player;
      addTearDown(() async {
        AnimatedCanvasCache.setNowPlayingOpen(false);
        AnimatedCanvasCache.clearAll();
        VideoPlayerPlatform.instance = original;
        await player.close();
      });
      await tester.pumpWidget(const SizedBox());
      const old = 'https://example.org/previous.m3u8';
      const selected = 'https://example.org/current.m3u8';
      AnimatedCanvasCache.setPlayingSource(old);
      AnimatedCanvasCache.prewarmForClosedPlayer(old);
      await tester.pump();
      AnimatedCanvasCache.selectSource(selected, playing: true);
      AnimatedCanvasCache.prewarmForClosedPlayer(selected);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(player.disposals, 1);
      expect(player.creates, 2);
      AnimatedCanvasCache.setNowPlayingOpen(true);
      await tester.pumpWidget(
        MaterialApp(
          home: FullBleedAnimatedCanvas(
            artworkPath: null,
            customCanvasPath: selected,
            isPlaying: true,
            builder: (video) => video ?? const Text('loading'),
          ),
        ),
      );
      player.emitInitialized(2);
      await tester.pump();
      await tester.pump();
      expect(player.creates, 2);
      expect(find.text('motion'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      AnimatedCanvasCache.clearAll();
      await tester.pump();
    },
  );

  testWidgets(
    'opening streamed artwork reuses a muted player and recovers only unintended pauses',
    (tester) async {
      final original = VideoPlayerPlatform.instance;
      final player = _Player();
      VideoPlayerPlatform.instance = player;
      addTearDown(() async {
        AnimatedCanvasCache.setNowPlayingOpen(false);
        AnimatedCanvasCache.clearAll();
        VideoPlayerPlatform.instance = original;
        await player.events.close();
      });
      const url = 'https://example.org/tall.m3u8';
      Widget canvas(bool playing) => MaterialApp(
        home: FullBleedAnimatedCanvas(
          artworkPath: null,
          customCanvasPath: url,
          isPlaying: playing,
          builder: (video) => video ?? const Text('loading'),
        ),
      );
      AnimatedCanvasCache.prewarmForClosedPlayer(url);
      await tester.pump();
      expect(player.creates, 1);
      AnimatedCanvasCache.setNowPlayingOpen(true);
      AnimatedCanvasCache.setPlayingSource(url);
      await tester.pumpWidget(canvas(true));
      // Reopen before the first route's pending video finishes initializing.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(canvas(true));
      player.events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 10),
          size: const Size(300, 400),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(player.creates, 1);
      expect(find.text('motion'), findsOneWidget);
      expect(player.plays, 1);
      player.events.add(
        VideoEvent(
          eventType: VideoEventType.isPlayingStateUpdate,
          isPlaying: false,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(player.plays, 2);
      await tester.pumpWidget(canvas(false));
      await tester.pump(const Duration(seconds: 1));
      expect(player.plays, 2);
      await tester.pumpWidget(const SizedBox());
      AnimatedCanvasCache.clearAll();
      await tester.pump();
    },
  );

  testWidgets(
    'video canvas releases decoders when backgrounded, skips background updates, and resumes immediately',
    (tester) async {
      final original = VideoPlayerPlatform.instance;
      final player = _Player();
      VideoPlayerPlatform.instance = player;
      addTearDown(() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        AnimatedCanvasCache.setNowPlayingOpen(false);
        AnimatedCanvasCache.clearAll();
        VideoPlayerPlatform.instance = original;
        await player.close();
      });

      const urlA = 'https://example.org/a.m3u8';
      const urlB = 'https://example.org/b.m3u8';
      Widget buildCanvas(String url) => MaterialApp(
        home: FullBleedAnimatedCanvas(
          artworkPath: null,
          customCanvasPath: url,
          isPlaying: true,
          builder: (video) => video ?? const Text('static'),
        ),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(buildCanvas(urlA));
      await tester.pump();
      expect(player.creates, 1);

      player.emitInitialized(1);
      await tester.pump();
      await tester.pump();
      expect(find.text('motion'), findsOneWidget);

      // Lock screen / background app: active decoder is disposed and prewarms are blocked.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(player.disposals, 1);

      // Prewarm calls while backgrounded must NOT create decoders.
      AnimatedCanvasCache.prewarmForClosedPlayer(urlB);
      await tester.pump(const Duration(milliseconds: 200));
      expect(player.creates, 1);

      // Returning to foreground immediately re-initializes the visible canvas.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('static'), findsOneWidget);
      expect(player.creates, 2);

      player.emitInitialized(2);
      await tester.pump();
      await tester.pump();
      expect(find.text('motion'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      AnimatedCanvasCache.clearAll();
      await tester.pump();
    },
  );

  testWidgets(
    'rapid track switching in video canvas skips creating decoders for intermediate tracks',
    (tester) async {
      final original = VideoPlayerPlatform.instance;
      final player = _Player();
      VideoPlayerPlatform.instance = player;
      addTearDown(() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        AnimatedCanvasCache.setNowPlayingOpen(false);
        AnimatedCanvasCache.clearAll();
        VideoPlayerPlatform.instance = original;
        await player.close();
      });

      Widget buildCanvas(String url) => MaterialApp(
        home: FullBleedAnimatedCanvas(
          artworkPath: null,
          customCanvasPath: url,
          isPlaying: true,
          builder: (video) => video ?? const Text('static'),
        ),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(buildCanvas('https://example.org/t1.m3u8'));
      await tester.pump();
      player.emitInitialized(1);
      await tester.pump();
      await tester.pump();
      expect(player.creates, 1);

      // Rapidly skip t2 -> t3 -> t4 faster than the 90ms debounce.
      for (final id in ['t2', 't3', 't4']) {
        await tester.pumpWidget(buildCanvas('https://example.org/$id.m3u8'));
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(player.creates, 1);

      // Once rapid skipping settles, only the final track (t4) initializes.
      await tester.pump(const Duration(milliseconds: 100));
      expect(player.creates, 2);
      player.emitInitialized(2);
      await tester.pump();
      await tester.pump();
      expect(find.text('motion'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      AnimatedCanvasCache.clearAll();
      await tester.pump();
    },
  );
}
