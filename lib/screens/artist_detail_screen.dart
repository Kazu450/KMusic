import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/edit_metadata_sheet.dart';
import '../widgets/loading_status.dart';
import '../widgets/mini_player.dart';
import '../widgets/multi_select_bar.dart';
import '../widgets/track_actions_sheet.dart';
import 'album_detail_screen.dart';

class ArtistDetailScreen extends StatefulWidget {
  const ArtistDetailScreen({super.key, required this.artist});

  final ArtistGroup artist;

  @override
  State<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends State<ArtistDetailScreen> {
  final Random _random = Random();
  List<String>? _shuffledTrackIds;
  bool _showAllTracks = false;
  bool _fetchingArtistPhoto = false;
  late String _artistId;
  final Set<String> _selectedIds = <String>{};

  bool get _isSelecting => _selectedIds.isNotEmpty;

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _clearSelection() {
    if (_selectedIds.isEmpty) return;
    setState(() => _selectedIds.clear());
  }

  List<AudioTrack> _resolveShuffledTracks(List<AudioTrack> rawTracks) {
    if (rawTracks.isEmpty) return const [];
    final byId = {for (final t in rawTracks) t.id: t};
    if (_shuffledTrackIds == null) {
      _shuffledTrackIds = rawTracks.map((t) => t.id).toList()..shuffle(_random);
    } else {
      final existing = <String>[];
      final seen = <String>{};
      for (final id in _shuffledTrackIds!) {
        if (byId.containsKey(id) && seen.add(id)) {
          existing.add(id);
        }
      }
      final added =
          rawTracks.map((t) => t.id).where((id) => !seen.contains(id)).toList()
            ..shuffle(_random);
      _shuffledTrackIds = [...existing, ...added];
    }
    return _shuffledTrackIds!.map((id) => byId[id]!).toList();
  }

  @override
  void initState() {
    super.initState();
    _artistId = widget.artist.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = context.read<MusicController>();
      final name = widget.artist.name;
      if (controller.customArtistPhotoFor(name, artistId: _artistId) == null &&
          controller.autoFetchedArtistPhotoFor(name, artistId: _artistId) ==
              null) {
        controller.fetchArtistProfilePhoto(
          name,
          artistId: _artistId,
          forceRefresh: false,
        );
      }
    });
  }

  Future<void> _openEditArtist(
    ArtistGroup liveArtist,
    MusicController controller,
  ) async {
    final result = await showEditArtistMetadataSheet(
      context,
      artistName: liveArtist.name,
      artistId: liveArtist.id,
      currentArtworkPath: liveArtist.artworkPath,
      hasCustomPhoto:
          controller.customArtistPhotoFor(
            liveArtist.name,
            artistId: liveArtist.id,
          ) !=
          null,
      currentGenre:
          controller.customArtistGenreFor(
            liveArtist.name,
            artistId: liveArtist.id,
          ) ??
          (liveArtist.genres.isNotEmpty ? liveArtist.genres.join(', ') : null),
    );
    if (result != null && mounted) {
      setState(() => _artistId = result.artistId);
      showCleanToast(context, 'Artist updated');
    }
  }

  Future<void> _showArtistMenu(
    BuildContext context,
    MusicController controller,
    ArtistGroup liveArtist,
  ) async {
    final hasCustomPhoto =
        controller.customArtistPhotoFor(
          liveArtist.name,
          artistId: liveArtist.id,
        ) !=
        null;
    final action = await showCleanOptionSheet<String>(
      context: context,
      title: 'Artist Options',
      options: [
        const CleanSheetOption<String>(
          value: 'edit',
          label: 'Edit artist',
          subtitle: 'Change artist name, photo, or genre',
        ),
        const CleanSheetOption<String>(
          value: 'photo',
          label: 'Change artist photo',
          subtitle: 'Pick a square cover photo from your device',
        ),
        const CleanSheetOption<String>(
          value: 'fetch_photo',
          label: 'Auto-fetch artist photo',
          subtitle: 'Automatically find an artist portrait',
        ),
        if (hasCustomPhoto)
          const CleanSheetOption<String>(
            value: 'reset_photo',
            label: 'Reset artist photo',
          ),
      ],
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'edit':
        await _openEditArtist(liveArtist, controller);
      case 'photo':
        final picked = await controller.pickCoverImageFile();
        if (picked != null && context.mounted) {
          await controller.updateArtistMetadata(
            oldArtist: liveArtist.name,
            newArtist: liveArtist.name,
            artistId: liveArtist.id,
            newArtworkPath: picked,
          );
          if (context.mounted) {
            showCleanToast(context, 'Artist photo updated');
          }
        }
      case 'fetch_photo':
        setState(() => _fetchingArtistPhoto = true);
        try {
          final res = await controller.fetchArtistProfilePhoto(
            liveArtist.name,
            artistId: liveArtist.id,
          );
          if (context.mounted) {
            showCleanToast(
              context,
              res?.imagePath != null
                  ? 'Artist portrait updated'
                  : 'No artist portrait found',
            );
          }
        } catch (_) {
          if (context.mounted)
            showCleanToast(context, 'Could not fetch the artist portrait');
        } finally {
          if (mounted) setState(() => _fetchingArtistPhoto = false);
        }
      case 'reset_photo':
        await controller.updateArtistMetadata(
          oldArtist: liveArtist.name,
          newArtist: liveArtist.name,
          artistId: liveArtist.id,
          clearCustomPhoto: true,
        );
        if (context.mounted) {
          showCleanToast(context, 'Artist photo reset');
        }
    }
  }

  Future<void> _separateArtists(
    MusicController controller,
    ArtistGroup source,
    List<AudioTrack> tracks,
  ) async {
    final others = controller.artists.where(
      (artist) =>
          artist.id != source.id &&
          AudioTrack.normalizeArtistName(artist.name) ==
              AudioTrack.normalizeArtistName(source.name),
    );
    final target = await showCleanOptionSheet<String>(
      context: context,
      title: 'Assign selected tracks',
      options: [
        const CleanSheetOption<String>(
          value: 'new',
          label: 'Create separate artist',
          subtitle: 'Keep the same display name',
        ),
        for (final artist in others)
          CleanSheetOption<String>(
            value: artist.id,
            label: artist.name,
            subtitle: artist.tracks
                .map((track) => track.album)
                .toSet()
                .take(2)
                .join(' · '),
          ),
      ],
    );
    if (!mounted || target == null) return;
    final destination = target == 'new' ? null : controller.artistById(target);
    if (target != 'new' && destination == null) return;
    final id = await controller.assignArtistIdentity(
      source: source,
      trackIds: tracks.map((track) => track.id).toSet(),
      destination: destination,
    );
    if (!mounted || id == null) return;
    _clearSelection();
    if (controller.artistById(source.id) == null) {
      setState(() => _artistId = id);
    }
    showCleanToast(context, 'Artist assignment saved');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<MusicController>();
    final liveArtist = controller.artistById(_artistId) ?? widget.artist;
    final tracks = _resolveShuffledTracks(liveArtist.tracks);
    int byOfficialRelease(AlbumGroup a, AlbumGroup b) {
      final da = a.effectiveReleaseDate;
      final db = b.effectiveReleaseDate;
      if (da != null && db != null) {
        final cmp = db.compareTo(da);
        if (cmp != 0) return cmp;
      } else if (da != null) {
        return -1;
      } else if (db != null) {
        return 1;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }

    final artistAlbums = controller.albums
        .where((album) => album.artistIds.contains(liveArtist.id))
        .toList();
    final albumsOnly =
        artistAlbums.where((a) => a.releaseType == 'Album').toList()
          ..sort(byOfficialRelease);
    final epsOnly = artistAlbums.where((a) => a.releaseType == 'EP').toList()
      ..sort(byOfficialRelease);
    final singlesOnly =
        artistAlbums.where((a) => a.releaseType == 'Single').toList()
          ..sort(byOfficialRelease);
    final otherReleases =
        artistAlbums
            .where(
              (a) =>
                  a.releaseType != 'Album' &&
                  a.releaseType != 'EP' &&
                  a.releaseType != 'Single',
            )
            .toList()
          ..sort(byOfficialRelease);
    final creditedTracks = liveArtist.tracks.map((track) => track.id).toSet();
    final appearsOnAlbums =
        controller.albums
            .where(
              (album) =>
                  !album.artistIds.contains(liveArtist.id) &&
                  album.tracks.any(
                    (track) => creditedTracks.contains(track.id),
                  ),
            )
            .toList()
          ..sort(byOfficialRelease);

    final visibleTracks = _showAllTracks ? tracks : tracks.take(5).toList();
    final currentTrackId = controller.currentTrack?.id;
    final isArtistPlaying =
        controller.isPlaying && tracks.any((t) => t.id == currentTrackId);
    final artistContextKey = AudioTrack.isLegacyArtistId(liveArtist.id)
        ? PlaybackSource.artistKey(liveArtist.name)
        : 'artist:${liveArtist.id}';
    final isArtistShuffled = controller.isContextShuffled(artistContextKey);

    final artPath = liveArtist.artworkPath;
    final hasPhoto =
        artPath != null && artPath.isNotEmpty && File(artPath).existsSync();

    final selectedTracks = _isSelecting
        ? tracks.where((t) => _selectedIds.contains(t.id)).toList()
        : const <AudioTrack>[];

    return PopScope(
      canPop: !_isSelecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelecting) {
          _clearSelection();
        }
      },
      child: Scaffold(
        backgroundColor: p.canvas,
        bottomNavigationBar: _isSelecting
            ? TrackMultiSelectActionBar(
                selectedTracks: selectedTracks,
                onDone: _clearSelection,
              )
            : const DockedMiniPlayer(),
        body: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Builder(
                builder: (context) {
                  final size = MediaQuery.sizeOf(context);
                  final heroHeight = size.width > size.height
                      ? (size.height * 0.56).clamp(220.0, 380.0)
                      : size.width.clamp(280.0, 460.0);
                  return SizedBox(
                    height: heroHeight,
                    width: double.infinity,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (hasPhoto)
                          Image.file(
                            File(artPath),
                            fit: BoxFit.cover,
                            cacheWidth:
                                (size.width *
                                        MediaQuery.devicePixelRatioOf(context))
                                    .round()
                                    .clamp(320, 1080),
                            filterQuality: FilterQuality.medium,
                            gaplessPlayback: true,
                          )
                        else
                          Container(
                            color: p.surface,
                            child: Center(
                              child: Icon(
                                Icons.person_rounded,
                                size: 84,
                                color: p.iconIdle,
                              ),
                            ),
                          ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: 112,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.black.withValues(alpha: 0.45),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: 0.52,
                              widthFactor: 1,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      p.canvas.withValues(alpha: 0.72),
                                      p.canvas,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: SafeArea(
                            bottom: false,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  _HeroOverlayButton(
                                    icon: Icons.arrow_back_rounded,
                                    tooltip: 'Back',
                                    onTap: () => Navigator.maybePop(context),
                                  ),
                                  _HeroOverlayButton(
                                    icon: Icons.more_horiz_rounded,
                                    tooltip: _fetchingArtistPhoto
                                        ? 'Finding artist photo…'
                                        : 'Artist options',
                                    loading: _fetchingArtistPhoto,
                                    onTap: () => _showArtistMenu(
                                      context,
                                      controller,
                                      liveArtist,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 16,
                          right: 16,
                          bottom: 14,
                          child: Text(
                            liveArtist.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                              letterSpacing: -0.6,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (liveArtist.genreSummary.isNotEmpty) ...[
                      Text(
                        liveArtist.genreSummary,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: p.textMuted,
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else
                      const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () =>
                              controller.toggleContextShuffle(artistContextKey),
                          style: isArtistShuffled
                              ? OutlinedButton.styleFrom(
                                  backgroundColor: p.brandAccent.withValues(
                                    alpha: 0.14,
                                  ),
                                  foregroundColor: p.brandAccent,
                                  side: BorderSide(color: p.brandAccent),
                                )
                              : null,
                          icon: const Icon(Icons.shuffle_rounded, size: 18),
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Shuffle'),
                              if (isArtistShuffled) ...[
                                const SizedBox(width: 6),
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: p.brandAccent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: tracks.isEmpty
                              ? null
                              : () {
                                  if (isArtistPlaying) {
                                    controller.togglePlayPause();
                                  } else {
                                    controller.playTracks(
                                      tracks,
                                      pickRandomStartWhenShuffled: true,
                                      source: PlaybackSource(
                                        label: 'PLAYING FROM ARTIST',
                                        title: liveArtist.name,
                                        contextKey: artistContextKey,
                                      ),
                                    );
                                  }
                                },
                          borderRadius: BorderRadius.circular(
                            KazuPalette.radiusControl,
                          ),
                          child: Container(
                            width: 52,
                            height: 48,
                            decoration: BoxDecoration(
                              color: p.brandAccent,
                              borderRadius: BorderRadius.circular(
                                KazuPalette.radiusControl,
                              ),
                            ),
                            child: Icon(
                              isArtistPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: p.onAccent,
                              size: 28,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  'Tracks',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
            ),
            if (_isSelecting)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TrackMultiSelectHeader(
                    selectedCount: selectedTracks.length,
                    totalCount: visibleTracks.length,
                    onClose: _clearSelection,
                    onToggleSelectAll: () {
                      setState(() {
                        if (selectedTracks.length >= visibleTracks.length) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(visibleTracks.map((t) => t.id));
                        }
                      });
                    },
                  ),
                ),
              ),
            if (selectedTracks.any(
              (track) => track.primaryArtistId == liveArtist.id,
            ))
              SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => _separateArtists(
                      controller,
                      liveArtist,
                      selectedTracks,
                    ),
                    child: const Text('Separate artist'),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.separated(
                itemCount: visibleTracks.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, idx) {
                  final track = visibleTracks[idx];
                  final active = track.id == currentTrackId;
                  final selected = _selectedIds.contains(track.id);
                  final highlighted = _isSelecting ? selected : active;
                  return InkWell(
                    onTap: () {
                      if (_isSelecting) {
                        _toggleSelection(track.id);
                      } else {
                        controller.playSmartRadio(
                          track,
                          source: PlaybackSource(
                            label: 'PLAYING FROM ARTIST',
                            title: liveArtist.name,
                          ),
                        );
                      }
                    },
                    onLongPress: () {
                      HapticFeedback.selectionClick();
                      _toggleSelection(track.id);
                    },
                    borderRadius: BorderRadius.circular(
                      KazuPalette.radiusCompact,
                    ),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 56),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 7,
                      ),
                      decoration: highlighted
                          ? BoxDecoration(
                              color: p.subtle.withValues(
                                alpha: selected ? 0.85 : 0.65,
                              ),
                              borderRadius: BorderRadius.circular(
                                KazuPalette.radiusCompact,
                              ),
                            )
                          : null,
                      child: Row(
                        children: [
                          if (_isSelecting) ...[
                            Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: Icon(
                                selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 22,
                                color: selected ? p.brandAccent : p.iconIdle,
                              ),
                            ),
                          ] else if (active) ...[
                            Container(
                              width: 2.5,
                              height: 30,
                              decoration: BoxDecoration(
                                color: p.brandAccent,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${idx + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: active ? p.textPrimary : p.textMuted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ArtworkBox(
                            artworkPath: track.artworkPath,
                            size: 42,
                            radius: KazuPalette.radiusCompact,
                            iconSize: 16,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  track.displayArtists,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            active && controller.isPlaying
                                ? 'Playing'
                                : track.formattedDuration,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: active ? p.textPrimary : p.textMuted,
                            ),
                          ),
                          IconButton(
                            onPressed: () =>
                                showTrackActionsSheet(context, track),
                            icon: Icon(
                              Icons.more_vert_rounded,
                              size: 18,
                              color: p.iconIdle,
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: 'Track options',
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (tracks.length > 5)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () =>
                          setState(() => _showAllTracks = !_showAllTracks),
                      child: Text(
                        _showAllTracks
                            ? 'Show less'
                            : 'See all ${tracks.length} tracks',
                      ),
                    ),
                  ),
                ),
              ),
            ..._buildReleaseSection(
              context,
              p,
              title: 'Albums',
              items: albumsOnly,
              subtitleBuilder: (album) => [
                if (album.releaseYear != null) '${album.releaseYear}',
                album.effectiveGenre ?? album.trackCountLabel,
              ].join(' · '),
            ),
            ..._buildReleaseSection(
              context,
              p,
              title: 'EPs',
              items: epsOnly,
              subtitleBuilder: (album) => [
                if (album.releaseYear != null) '${album.releaseYear}',
                album.effectiveGenre ?? album.trackCountLabel,
              ].join(' · '),
            ),
            ..._buildReleaseSection(
              context,
              p,
              title: 'Singles',
              items: singlesOnly,
              subtitleBuilder: (album) => [
                if (album.releaseYear != null) '${album.releaseYear}',
                album.effectiveGenre ?? album.trackCountLabel,
              ].join(' · '),
            ),
            ..._buildReleaseSection(
              context,
              p,
              title: 'Other Releases',
              items: otherReleases,
              subtitleBuilder: (album) => [
                if (album.releaseYear != null) '${album.releaseYear}',
                album.releaseType,
              ].join(' · '),
            ),
            ..._buildReleaseSection(
              context,
              p,
              title: 'Appears On',
              items: appearsOnAlbums,
              subtitleBuilder: (album) => [
                if (album.releaseYear != null) '${album.releaseYear}',
                album.artist,
              ].join(' · '),
            ),
            const SliverToBoxAdapter(
              child: SafeArea(top: false, child: SizedBox(height: 24)),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildReleaseSection(
    BuildContext context,
    KazuPalette p, {
    required String title,
    required List<AlbumGroup> items,
    required String Function(AlbumGroup) subtitleBuilder,
  }) {
    if (items.isEmpty) return const [];
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 192,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, idx) {
              final album = items[idx];
              return InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => AlbumDetailScreen(album: album),
                  ),
                ),
                borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
                child: SizedBox(
                  width: 136,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkBox(
                        artworkPath: album.artworkPath,
                        size: 136,
                        radius: KazuPalette.radiusControl,
                        iconSize: 32,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        album.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitleBuilder(album),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ];
  }
}

class _HeroOverlayButton extends StatelessWidget {
  const _HeroOverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.loading = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        child: InkWell(
          onTap: loading ? null : onTap,
          borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
          child: SizedBox(
            width: 40,
            height: 40,
            child: loading
                ? Center(
                    child: BusyIndicator(label: tooltip, color: Colors.white),
                  )
                : Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}
