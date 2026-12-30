import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/services/artwork_palette_service.dart';
import 'package:kazu_music/services/lyrics_service.dart';
import 'package:kazu_music/theme/app_theme.dart';
import 'package:kazu_music/theme/app_tokens.dart';
import 'package:kazu_music/widgets/animated_artwork_canvas.dart';
import 'package:kazu_music/widgets/collection_controls.dart';
import 'package:kazu_music/widgets/empty_state_view.dart';
import 'package:kazu_music/widgets/error_state_card.dart';
import 'package:kazu_music/widgets/mini_player.dart';
import 'package:kazu_music/widgets/playback_buttons.dart';
import 'package:kazu_music/widgets/synced_lyrics_view.dart';
import 'package:kazu_music/widgets/skeleton_list.dart';
import 'package:kazu_music/widgets/track_tile.dart';

Widget _wrapAmoled(Widget child) {
  return MaterialApp(
    theme: buildKazuTheme(KazuPalette.amoledDark),
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('Android system bars leave both insets untinted', (
    tester,
  ) async {
    final key = GlobalKey();
    for (final top in [24, 0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: MediaQuery(
              data: MediaQueryData(
                viewPadding: EdgeInsets.only(top: top.toDouble(), bottom: 32),
              ),
              child: RepaintBoundary(
                key: key,
                child: const SizedBox(
                  width: 80,
                  height: 120,
                  child: KMusicSystemBars(
                    child: ColoredBox(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData())!;
          expect(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            everyElement(255),
          );
        } finally {
          image.dispose();
        }
      });
    }
  });

  testWidgets('Artwork top shade matches the album gradient on white', (
    tester,
  ) async {
    final key = GlobalKey();
    for (final inset in [24.0, 48.0]) {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 80,
              height: 240,
              child: Stack(
                fit: StackFit.expand,
                textDirection: TextDirection.ltr,
                children: [
                  const ColoredBox(color: Colors.white),
                  ArtworkTopShade(topInset: inset),
                ],
              ),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData())!;
          for (var y = 0; y < image.height; y++) {
            final red = bytes.getUint8((y * image.width + 40) * 4);
            if (y >= inset + 48) {
              expect(red, 255);
            } else {
              final t = (y + 0.5) / (inset + 48);
              expect(red, closeTo(255 * (1 - 0.34 * (1 - t)), 1.5));
            }
          }
        } finally {
          image.dispose();
        }
      });
    }
  });

  testWidgets(
    'album fade seals bright artwork at fractional scroll positions',
    (tester) async {
      final key = GlobalKey();
      for (final offset in [0.0, .25, .5, .75]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 240,
                  height: 330,
                  child: ColoredBox(
                    color: Colors.black,
                    child: Stack(
                      children: [
                        Positioned(
                          top: -offset,
                          left: 0,
                          right: 0,
                          height: 320,
                          child: const AlbumArtworkFade(
                            color: Colors.black,
                            child: RepaintBoundary(
                              child: ColoredBox(color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1.5);
          final bytes = (await image.toByteData())!;
          expect(bytes.getUint8((100 * image.width + 180) * 4), 255);
          for (var y = 478; y <= 481; y++) {
            for (var x = 0; x < image.width; x++) {
              expect(
                bytes.getUint8((y * image.width + x) * 4),
                lessThanOrEqualTo(1),
              );
            }
          }
          image.dispose();
        });
      }
    },
  );
  test('soft waves retain tiny distinct accents on a mostly neutral cover', () {
    final colors = ArtworkPaletteService.softWaveColors([
      for (var index = 0; index < 400; index++) ...[28, 28, 28, 255],
      for (var index = 0; index < 2; index++) ...[230, 0, 0, 255],
      for (var index = 0; index < 2; index++) ...[0, 230, 0, 255],
      for (var index = 0; index < 2; index++) ...[0, 0, 230, 255],
    ]);
    expect(colors, hasLength(4));
    expect(colors.any((color) => color.r > 0.7 && color.g < 0.1), isTrue);
    expect(colors.any((color) => color.g > 0.7 && color.b < 0.1), isTrue);
    expect(colors.any((color) => color.b > 0.7 && color.r < 0.1), isTrue);
  });

  testWidgets('ambient drift pauses and honors reduced motion', (tester) async {
    Widget view({required bool playing, bool reduceMotion = false}) =>
        _wrapAmoled(
          Builder(
            builder: (context) {
              return MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduceMotion),
                child: AmbientArtworkBackdrop(
                  colors: const [Colors.indigo, Colors.blueGrey, Colors.teal],
                  isPlaying: playing,
                ),
              );
            },
          ),
        );

    await tester.pumpWidget(view(playing: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    await tester.pumpWidget(view(playing: false));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(view(playing: true, reduceMotion: true));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'word highlighting keeps letters joined to their combining marks',
    (tester) async {
      final doc = LyricsService.parseAuto(
        '[00:01.00]<00:01.00>Cafe<00:01.40>\u0301 <00:02.00>noir',
        source: 'Custom',
      )!;
      await tester.pumpWidget(
        _wrapAmoled(
          SyncedLyricsView(
            loadState: LyricsLoadState.data,
            document: doc,
            isPlaying: false,
            positionProvider: () => const Duration(milliseconds: 1500),
            onSeek: (_) {},
            onFetchOnline: () {},
            onImportFile: () {},
            onAdjustTiming: () {},
          ),
        ),
      );
      expect(find.text('Cafe\u0301'), findsOneWidget);
      expect(find.text('noir'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('long timing spans wrap in active and inactive lyrics', (
    tester,
  ) async {
    final doc = LyricsService.parseTtml('''
<tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
  <p begin="1.000" end="6.000">
    <span begin="1.000" end="6.000">Start of a long timing span with words to wrap through the end</span>
    <span ttm:role="x-bg" begin="2.000" end="5.000">Backing vocals also wrap across the narrow lyrics pane</span>
  </p>
  <p begin="8.000" end="10.000">Next line</p>
</div></body></tt>
''')!;
    var position = const Duration(seconds: 3);
    Widget view() => _wrapAmoled(
      Center(
        child: SizedBox(
          width: 240,
          height: 500,
          child: SyncedLyricsView(
            loadState: LyricsLoadState.data,
            document: doc,
            isPlaying: false,
            positionProvider: () => position,
            onSeek: (_) {},
            onFetchOnline: () {},
            onImportFile: () {},
            onAdjustTiming: () {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();

    void expectWrapped() {
      final start = tester.getTopLeft(find.text('Start'));
      final end = tester.getTopRight(find.text('end'));
      expect(end.dy, greaterThan(start.dy));
      final paneRight = tester.getTopRight(find.byType(SyncedLyricsView)).dx;
      expect(end.dx, lessThanOrEqualTo(paneRight));
      expect(
        tester.getTopLeft(find.text('pane')).dy,
        greaterThan(tester.getTopLeft(find.text('Backing')).dy),
      );
      expect(tester.takeException(), isNull);
    }

    expectWrapped();
    position = const Duration(seconds: 9);
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    expectWrapped();
  });

  testWidgets('instrumental dots fade around a long gap only', (tester) async {
    final doc = LyricsService.parseLrc('''
[00:01.00]First
[00:02.00]...
[00:02.50]Second
[00:03.00]Third
[00:04.00]
[00:12.00]Vocals return
[00:16.00]...
''', source: 'Imported LRC')!;
    var position = const Duration(milliseconds: 2200);
    await tester.pumpWidget(
      _wrapAmoled(
        SyncedLyricsView(
          loadState: LyricsLoadState.data,
          document: doc,
          isPlaying: true,
          positionProvider: () => position,
          onSeek: (_) {},
          onFetchOnline: () {},
          onImportFile: () {},
          onAdjustTiming: () {},
        ),
      ),
    );

    final dots = find.byKey(const ValueKey('instrumental-dots'));
    expect(dots, findsNothing);

    Future<void> moveTo(int milliseconds) async {
      position = Duration(milliseconds: milliseconds);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 250));
    }

    await moveTo(2600);
    expect(dots, findsNothing);
    await moveTo(4400);
    expect(dots, findsNothing);
    await moveTo(6000);
    expect(dots, findsNothing);
    await moveTo(8800);
    expect(dots, findsOneWidget);
    final dotsY = tester.getCenter(dots).dy;
    expect(dotsY, greaterThan(tester.getBottomLeft(find.text('Third')).dy));
    expect(dotsY, lessThan(tester.getTopLeft(find.text('Vocals return')).dy));
    int litDots() => List.generate(3, (i) {
      return tester
          .widget<Opacity>(find.byKey(ValueKey('countdown-dot-$i')))
          .opacity;
    }).where((opacity) => opacity >= 0.99).length;
    expect(litDots(), 0);
    await moveTo(9050);
    expect(litDots(), 1);
    await moveTo(10050);
    expect(litDots(), 2);
    await moveTo(11050);
    expect(litDots(), 3);
    await moveTo(11750);
    expect(dots, findsNothing);
    await moveTo(12100);
    expect(dots, findsNothing);
    expect(find.text('Vocals return'), findsOneWidget);
    await moveTo(28000);
    expect(dots, findsNothing);
  });

  testWidgets('EmptyStateView renders clean CTA buttons', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      _wrapAmoled(
        EmptyStateView(
          title: 'Your music library is empty',
          description: 'Import FLAC or MP3 files to start listening.',
          primaryLabel: 'Import files',
          onPrimaryPressed: () => tapped = true,
        ),
      ),
    );

    expect(find.text('Your music library is empty'), findsOneWidget);
    expect(find.text('Import files'), findsOneWidget);
    await tester.tap(find.text('Import files'));
    expect(tapped, isTrue);
  });

  testWidgets('ErrorStateCard renders message and Retry action', (
    tester,
  ) async {
    var retried = false;
    await tester.pumpWidget(
      _wrapAmoled(
        ErrorStateCard(
          message: 'Storage permission is required.',
          onRetry: () => retried = true,
        ),
      ),
    );

    expect(find.text('Storage permission is required.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retried, isTrue);
  });

  testWidgets(
    'SkeletonList renders unboxed list and home variants and honors reduced motion',
    (tester) async {
      await tester.pumpWidget(_wrapAmoled(const SkeletonList(itemCount: 3)));
      expect(find.byType(ListView), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(
        _wrapAmoled(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const SkeletonList(
                itemCount: 4,
                variant: SkeletonVariant.home,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'SyncedLyricsView loading state renders shimmer skeleton cleanly',
    (tester) async {
      await tester.pumpWidget(
        _wrapAmoled(
          SyncedLyricsView(
            loadState: LyricsLoadState.loading,
            document: null,
            isPlaying: false,
            positionProvider: () => Duration.zero,
            onSeek: (_) {},
            onFetchOnline: () {},
            onImportFile: () {},
            onAdjustTiming: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ShimmerSweep), findsOneWidget);
      expect(find.text('Loading lyrics…'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('TrackTile renders title, unboxed format, and active state', (
    tester,
  ) async {
    final track = AudioTrack(
      id: '1',
      filePath: '/music/test.flac',
      title: 'Midnight Rain',
      artist: 'Kazu',
      album: 'AMOLED Sessions',
      durationMs: 210000,
      format: 'FLAC',
      fileSizeBytes: 24000000,
      folderPath: '/music',
      dateAdded: DateTime(2026, 12, 18),
    );

    await tester.pumpWidget(
      _wrapAmoled(
        TrackTile(track: track, isActive: true, isPlaying: true, onTap: () {}),
      ),
    );

    expect(find.text('Midnight Rain'), findsOneWidget);
    expect(find.text('FLAC'), findsNothing);
    expect(find.text('Playing'), findsOneWidget);
  });

  testWidgets(
    'TrackTile swipe left or right triggers queue and respects threshold and selectionMode',
    (tester) async {
      final track = AudioTrack(
        id: 'swipe-1',
        filePath: '/music/swipe.flac',
        title: 'Midnight Rain',
        artist: 'Kazu',
        album: 'AMOLED Sessions',
        durationMs: 210000,
        format: 'FLAC',
        fileSizeBytes: 24000000,
        folderPath: '/music',
        dateAdded: DateTime(2026, 12, 18),
      );

      var queuedCount = 0;
      Widget buildTile({bool selectionMode = false}) => _wrapAmoled(
        Padding(
          padding: const EdgeInsets.all(16),
          child: TrackTile(
            track: track,
            selectionMode: selectionMode,
            onTap: () {},
            onSwipeQueue: () => queuedCount++,
          ),
        ),
      );

      await tester.pumpWidget(buildTile());

      // Short or moderate accidental swipes below threshold do not queue.
      await tester.drag(find.text('Midnight Rain'), const Offset(36, 0));
      await tester.pumpAndSettle();
      expect(queuedCount, 0);

      await tester.drag(find.text('Midnight Rain'), const Offset(95, 0));
      await tester.pumpAndSettle();
      expect(queuedCount, 0);

      // Diagonal thumb scroll (like scrolling a list) does not queue.
      await tester.drag(find.text('Midnight Rain'), const Offset(140, 100));
      await tester.pumpAndSettle();
      expect(queuedCount, 0);

      // Deliberate horizontal swipe right past threshold queues.
      await tester.drag(find.text('Midnight Rain'), const Offset(190, 0));
      await tester.pumpAndSettle();
      expect(queuedCount, 1);

      // Deliberate horizontal swipe left past threshold also queues.
      await tester.drag(find.text('Midnight Rain'), const Offset(-190, 0));
      await tester.pumpAndSettle();
      expect(queuedCount, 2);

      // Disabled in multi-select mode.
      await tester.pumpWidget(buildTile(selectionMode: true));
      await tester.drag(find.text('Midnight Rain'), const Offset(190, 0));
      await tester.pumpAndSettle();
      expect(queuedCount, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('MiniPlayer renders track info and favorite toggle', (
    tester,
  ) async {
    final track = AudioTrack(
      id: '2',
      filePath: '/music/test2.mp3',
      title: 'After Hours',
      artist: 'The Weeknd',
      album: 'After Hours',
      durationMs: 361000,
      format: 'MP3',
      fileSizeBytes: 14000000,
      folderPath: '/music',
      dateAdded: DateTime(2026, 12, 18),
    );

    var favTapped = false;
    await tester.pumpWidget(
      _wrapAmoled(
        MiniPlayer(
          track: track,
          isPlaying: true,
          positionListenable: ValueNotifier(const Duration(seconds: 60)),
          durationListenable: ValueNotifier(const Duration(seconds: 361)),
          isFavorite: false,
          onToggleFavorite: () => favTapped = true,
          onTap: () {},
          onPlayPause: () {},
          onNext: () {},
        ),
      ),
    );

    expect(find.text('After Hours'), findsOneWidget);
    await tester.tap(find.byTooltip('Favorite'));
    expect(favTapped, isTrue);
  });

  testWidgets('mini player uses the album tint and shows loading feedback', (
    tester,
  ) async {
    final track = AudioTrack(
      id: 'loading-track',
      filePath: '/music/track.mp3',
      title: 'Track',
      artist: 'Artist',
      album: 'Album',
      durationMs: 60000,
      format: 'MP3',
      fileSizeBytes: 1024,
      folderPath: '/music',
      dateAdded: DateTime(2026),
    );
    final position = ValueNotifier(Duration.zero);
    final duration = ValueNotifier(const Duration(minutes: 1));
    addTearDown(position.dispose);
    addTearDown(duration.dispose);
    Widget player(bool loading, {Color? albumTint}) => _wrapAmoled(
      MiniPlayer(
        track: track,
        isPlaying: false,
        isLoading: loading,
        albumTint: albumTint,
        positionListenable: position,
        durationListenable: duration,
        onTap: () {},
        onPlayPause: () {},
        onNext: () {},
      ),
    );

    Color? playerSurfaceColor() => tester
        .widgetList<Material>(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byType(Material),
          ),
        )
        .first
        .color;
    const palette = KazuPalette.amoledDark;
    await tester.pumpWidget(player(true, albumTint: Colors.red));
    expect(
      playerSurfaceColor(),
      Color.alphaBlend(palette.albumTintOverlay(Colors.red), palette.canvas),
    );
    expect(find.byTooltip('Loading audio'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(player(false));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(playerSurfaceColor(), palette.surface);
  });

  testWidgets(
    'CollectionControlsBar toggles view mode and selects sort field',
    (tester) async {
      var mode = CollectionViewMode.list;
      var sort = CollectionSortField.recents;

      await tester.pumpWidget(
        _wrapAmoled(
          StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  CollectionControlsBar(
                    sortField: sort,
                    sortOptions: const [
                      CollectionSortField.recents,
                      CollectionSortField.recentlyAdded,
                      CollectionSortField.alphabetical,
                    ],
                    viewMode: mode,
                    onSelectSort: (f) => setState(() => sort = f),
                    onToggleViewMode: () => setState(() {
                      mode = mode == CollectionViewMode.list
                          ? CollectionViewMode.grid
                          : CollectionViewMode.list;
                    }),
                  ),
                  Expanded(
                    child: ThreeColumnCollectionGrid(
                      itemCount: 3,
                      itemBuilder: (_, idx) => CollectionGridTile(
                        title: 'Album $idx',
                        subtitle: 'Artist $idx',
                        onTap: () {},
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );

      expect(find.text('Recents'), findsOneWidget);
      expect(find.text('Album 0'), findsOneWidget);
      expect(find.text('Album 2'), findsOneWidget);

      await tester.tap(find.byTooltip('Grid view'));
      await tester.pumpAndSettle();
      expect(mode, CollectionViewMode.grid);
      expect(find.byTooltip('List view'), findsOneWidget);

      await tester.tap(find.text('Recents'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recently added'));
      await tester.pumpAndSettle();
      expect(sort, CollectionSortField.recentlyAdded);
      expect(find.text('Recently added'), findsOneWidget);
    },
  );

  testWidgets('Shuffle uses the album outline and Play stays circular', (
    tester,
  ) async {
    var playing = false;
    var shuffled = false;

    await tester.pumpWidget(
      _wrapAmoled(
        StatefulBuilder(
          builder: (context, setState) => Row(
            children: [
              ShuffleButton(
                active: shuffled,
                onPressed: () => setState(() => shuffled = !shuffled),
              ),
              CircularPlayPauseButton(
                isPlaying: playing,
                onPressed: () => setState(() => playing = !playing),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Shuffle'), findsOneWidget);
    expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    expect(find.bySubtype<OutlinedButton>(), findsOneWidget);
    await tester.tap(find.byTooltip('Shuffle'));
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(shuffled, isTrue);
    expect(playing, isTrue);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
  });
}
