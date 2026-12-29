import 'dart:math' as math;

import '../widgets/confirm_removal.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../services/storage_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/swipe_to_queue_tile.dart';
import '../widgets/track_actions_sheet.dart';
import '../widgets/track_tile.dart';
import 'album_detail_screen.dart';
import 'artist_detail_screen.dart';
import 'playlist_detail_screen.dart';

enum _Category {
  all('All'),
  songs('Songs'),
  artists('Artists'),
  albums('Albums'),
  playlists('Playlists');

  const _Category(this.label);
  final String label;
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  SearchScreenState createState() => SearchScreenState();
}

class SearchScreenState extends State<SearchScreen> {
  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  String _query = '';
  String? _genre;
  List<AudioTrack>? _genreSource;
  List<AudioTrack> _songs = [];
  void _openGenre(String label, List<AudioTrack> source) {
    _focusNode.unfocus();
    setState(() {
      _genre = label;
      _genreSource = source;
      _songs = List.of(source)..shuffle();
    });
  }

  Widget _genreView(KazuPalette p, MusicController controller, String genre) {
    final source = controller.genreTracks[genre] ?? const <AudioTrack>[];
    if (!identical(source, _genreSource)) {
      final available = {for (final t in source) t.id: t};
      _songs = [
        for (final t in _songs) ?available.remove(t.id),
        ...available.values,
      ];
      _genreSource = source;
    }
    final songs = _songs;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 12, 10),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Back to genres',
                onPressed: handleBack,
                icon: Icon(Icons.arrow_back_rounded, color: p.iconActive),
              ),
              Expanded(
                child: Text(
                  genre,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 23,
                  ),
                ),
              ),
              Text(
                songs.length == 1
                    ? '1 song'
                    : songs.length.toString() + ' songs',
                style: TextStyle(color: p.textMuted),
              ),
              if (songs.length > 1)
                IconButton(
                  tooltip: 'Shuffle songs',
                  onPressed: () => _openGenre(genre, source),
                  icon: Icon(Icons.shuffle_rounded, color: p.iconActive),
                ),
            ],
          ),
        ),
        Expanded(
          child: songs.isEmpty
              ? const Center(child: Text('No songs in this genre'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: songs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final track = songs[index];
                    return TrackTile(
                      key: ValueKey(track.id),
                      track: track,
                      isActive: controller.currentTrack?.id == track.id,
                      isPlaying: controller.isPlaying,
                      onSwipeQueue: () =>
                          queueTrackWithToast(context, controller, track),
                      onMoreTap: () => showTrackActionsSheet(context, track),
                      onTap: () => controller.playTracks(
                        songs,
                        initialIndex: index,
                        respectShuffle: false,
                        source: PlaybackSource(
                          label: 'PLAYING FROM GENRE',
                          title: genre,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // Use a stable seed independent of platform hash codes and library order.
  static Color genreColor(String label) {
    final key = label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    var seed = 17;
    for (final unit in key.codeUnits) {
      seed = (seed * 131 + unit) & 0x7fffffff;
    }
    final hue = (seed * 137) % 360;
    final saturation = .53 + ((seed ~/ 360) % 26) / 100;
    var shade = HSLColor.fromAHSL(1, hue.toDouble(), saturation, .43);
    // Keep the white labels readable even on yellow and green cards.
    while (shade.toColor().computeLuminance() > .18) {
      shade = shade.withLightness(shade.lightness - .025);
    }
    return shade.toColor();
  }

  _Category? _category;
  void _submit(String value) {
    _focusNode.unfocus();
    setState(() {
      _query = value;
      _category = value.trim().isEmpty ? null : _Category.all;
    });
  }

  bool _isSearchActive = false;
  (String, List<AudioTrack>, List<AlbumGroup>, List<ArtistGroup>)?
  _resultInputs;
  ({
    List<AudioTrack> tracks,
    List<AlbumGroup> albums,
    List<ArtistGroup> artists,
  })?
  _results;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus && !_isSearchActive) {
      setState(() => _isSearchActive = true);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _applyQuery(String value) {
    setState(() {
      _query = value;
      _category = null;
      if (value.isNotEmpty) _isSearchActive = true;
    });
  }

  void _exitSearchMode() {
    _textController.clear();
    _focusNode.unfocus();
    setState(() {
      _query = '';
      _category = null;
      _isSearchActive = false;
    });
  }

  bool handleBack() {
    if (_genre != null) {
      setState(() {
        _genre = null;
        _genreSource = null;
        _songs = [];
      });
      return true;
    }
    if (!_isSearchActive) return false;
    _exitSearchMode();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Consumer<MusicController>(
      builder: (context, controller, _) {
        if (_genre case final String genre)
          return _genreView(p, controller, genre);
        final allTracks = controller.allTracks;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Text(
                'Search',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: _isSearchActive ? 1.0 : 0.0),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 230),
                    curve: Curves.easeOutCubic,
                    builder: (_, progress, child) {
                      if (progress == 0) return const SizedBox.shrink();
                      return ClipRect(
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: progress,
                          child: Opacity(opacity: progress, child: child),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: IconButton(
                        onPressed: _exitSearchMode,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 20,
                          color: p.iconActive,
                        ),
                        tooltip: 'Back to browse',
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      focusNode: _focusNode,
                      onTap: () {
                        if (!_isSearchActive) {
                          setState(() => _isSearchActive = true);
                        }
                      },
                      onChanged: _applyQuery,
                      onSubmitted: _submit,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Songs, artists, albums, playlists',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 14,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(100),
                          borderSide: BorderSide(color: p.inputBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(100),
                          borderSide: BorderSide(
                            color: p.brandAccent,
                            width: 1.5,
                          ),
                        ),
                        prefixIcon: AnimatedScale(
                          scale: _isSearchActive ? 1.1 : 1,
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          child: Icon(
                            Icons.search_rounded,
                            size: 20,
                            color: _isSearchActive ? p.iconActive : p.iconIdle,
                          ),
                        ),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  _textController.clear();
                                  _applyQuery('');
                                },
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: p.iconIdle,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_category != null)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    for (final category in _Category.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(category.label),
                          showCheckmark: false,
                          selected: category == _category,
                          selectedColor: p.textPrimary,
                          backgroundColor: p.surface,
                          side: BorderSide.none,
                          labelStyle: TextStyle(
                            color: category == _category
                                ? p.canvas
                                : p.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) =>
                              setState(() => _category = category),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            Expanded(
              child: allTracks.isEmpty && controller.playlists.isEmpty
                  ? EmptyStateView(
                      title: 'Nothing to search yet',
                      description: 'Scan or import local FLAC, MP3, WAV, or M4A music files first.',
                      primaryLabel: 'Import files',
                      onPrimaryPressed: controller.importAudioFiles,
                    )
                  : _query.trim().isNotEmpty
                  ? _buildResults(context, p, controller)
                  : (_isSearchActive
                        ? _buildRecentSearches(context, p, controller)
                        : _buildBrowseCategories(p, controller)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildRecentSearches(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final recents = controller.recentSearches;
    if (recents.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Play what you love',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Search for songs, artists, or albums in your library.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: p.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: recents.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Recent searches',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          );
        }
        if (index == recents.length + 1) {
          return Center(
            child: TextButton(
              onPressed: () async {
                if (await confirmRemoval(
                      context,
                      'Clear recent searches?',
                      recents.length == 1
                          ? 'This will remove 1 recent search. You can’t undo this.'
                          : 'This will remove all ${recents.length} recent searches. You can’t undo this.',
                      'Clear',
                    ) &&
                    context.mounted) {
                  await controller.clearRecentSearches();
                }
              },
              child: Text(
                'Clear recent searches',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.textMuted,
                ),
              ),
            ),
          );
        }
        final item = recents[index - 1];
        final subtitleText = switch (item.type) {
          RecentSearchType.track =>
            item.subtitle.isNotEmpty ? 'Song · ${item.subtitle}' : 'Song',
          RecentSearchType.album =>
            item.subtitle.isNotEmpty ? 'Album · ${item.subtitle}' : 'Album',
          RecentSearchType.artist => 'Artist',
          RecentSearchType.query => 'Search',
        };

        String? resolvedArt = item.artworkPath;
        if (item.type == RecentSearchType.artist) {
          resolvedArt =
              controller.customArtistPhotoFor(item.title) ??
              controller.autoFetchedArtistPhotoFor(item.title) ??
              resolvedArt;
        }

        final row = Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: InkWell(
            onTap: () => _openRecentSearch(context, controller, item),
            borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                children: [
                  if (item.type == RecentSearchType.query)
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: p.subtle,
                        borderRadius: BorderRadius.circular(
                          KazuPalette.radiusCompact,
                        ),
                      ),
                      child: Icon(
                        Icons.history_rounded,
                        size: 20,
                        color: p.iconIdle,
                      ),
                    )
                  else if (item.type == RecentSearchType.artist)
                    (resolvedArt != null && resolvedArt.isNotEmpty)
                        ? ArtworkBox(
                            artworkPath: resolvedArt,
                            size: 46,
                            radius: 23,
                            iconSize: 20,
                          )
                        : Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: p.subtle,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.person_rounded,
                              size: 20,
                              color: p.iconIdle,
                            ),
                          )
                  else
                    ArtworkBox(
                      artworkPath: resolvedArt,
                      size: 46,
                      radius: KazuPalette.radiusCompact,
                      iconSize: 18,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => controller.removeRecentSearch(item),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: p.iconIdle,
                    ),
                    tooltip: 'Remove from recent searches',
                  ),
                ],
              ),
            ),
          ),
        );
        if (item.type != RecentSearchType.track) return row;
        final track = controller.allTracks
            .where((track) => track.id == item.id)
            .firstOrNull;
        if (track == null) return row;
        return SwipeToQueueTile(
          key: ValueKey(item.id),
          onQueue: () => queueTrackWithToast(context, controller, track),
          child: row,
        );
      },
    );
  }

  void _openRecentSearch(
    BuildContext context,
    MusicController controller,
    RecentSearchItem item,
  ) {
    _focusNode.unfocus();
    controller.addRecentSearch(item);
    switch (item.type) {
      case RecentSearchType.track:
        final track = controller.allTracks
            .where((t) => t.id == item.id)
            .firstOrNull;
        if (track != null) {
          controller.playSmartRadio(
            track,
            source: const PlaybackSource(
              label: 'PLAYING FROM',
              title: 'Recent Searches',
            ),
          );
        } else {
          controller.removeRecentSearch(item);
        }
        return;
      case RecentSearchType.album:
        final candidates = controller.albums
            .where(
              (album) =>
                  album.identityKey == item.id ||
                  '${album.name.toLowerCase()}::${album.displayArtist.toLowerCase()}' ==
                      item.id.toLowerCase(),
            )
            .take(2)
            .toList();
        final album = candidates.length == 1 ? candidates.single : null;
        if (album != null) {
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => AlbumDetailScreen(album: album),
            ),
          );
        }
        return;
      case RecentSearchType.artist:
        final artist =
            controller.artistById(item.id) ??
            (!item.id.contains(':')
                ? controller.uniqueArtistNamed(item.title)
                : null);
        if (artist != null) {
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ArtistDetailScreen(artist: artist),
            ),
          );
        }
        return;
      case RecentSearchType.query:
        _textController.text = item.title;
        _submit(item.title);
        return;
    }
  }

  Widget _buildBrowseCategories(KazuPalette p, MusicController controller) {
    final genres = controller.genreTracks.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));

    final useGenres = genres.isNotEmpty;
    final items = useGenres
        ? genres
              .take(12)
              .map((e) => (label: e.key, count: e.value.length))
              .toList()
        : controller.artists
              .take(12)
              .map((a) => (label: a.name, count: a.tracks.length))
              .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Text(
          useGenres ? 'Browse by Genre' : 'Browse Artists',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final columns = width >= 900
                ? 4
                : width >= 540
                ? 3
                : 2;
            final textScaler = MediaQuery.textScalerOf(context);
            final extent = math.max(
              74.0,
              (34.0 + textScaler.scale(15) * 1.3 + textScaler.scale(12) * 1.3)
                  .ceilToDouble(),
            );
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                mainAxisExtent: extent,
              ),
              itemCount: items.length,
              itemBuilder: (_, idx) {
                final entry = items[idx];
                return InkWell(
                  onTap: () {
                    if (useGenres) {
                      _openGenre(
                        entry.label,
                        controller.genreTracks[entry.label]!,
                      );
                      return;
                    }
                    _textController.text = entry.label;
                    _applyQuery(entry.label);
                  },
                  borderRadius: BorderRadius.circular(
                    KazuPalette.radiusCompact,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: useGenres ? genreColor(entry.label) : p.surface,
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: useGenres ? Colors.white : p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${entry.count} tracks',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: useGenres ? Colors.white : p.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }

  void _updateResults(MusicController controller) {
    final q = _query.trim().toLowerCase();
    final tracks = controller.allTracks;
    final albums = controller.albums;
    final artists = controller.artists;
    final inputs = (q, tracks, albums, artists);
    if (inputs == _resultInputs) return;

    final matchedAlbums = albums.where((a) {
      return a.name.toLowerCase().contains(q) ||
          a.artist.toLowerCase().contains(q) ||
          a.displayArtist.toLowerCase().contains(q) ||
          (a.effectiveGenre?.toLowerCase().contains(q) ?? false);
    }).toList();

    final matchedAlbumKeys = matchedAlbums
        .map((a) => '${a.name.toLowerCase()}::${a.artist.toLowerCase()}')
        .toSet();

    final matchedTracks = tracks.where((t) {
      return t.title.toLowerCase().contains(q) ||
          t.artist.toLowerCase().contains(q) ||
          t.displayArtists.toLowerCase().contains(q) ||
          t.album.toLowerCase().contains(q) ||
          (t.genre?.toLowerCase().contains(q) ?? false) ||
          matchedAlbumKeys.contains(
            '${t.album.toLowerCase()}::${t.artist.toLowerCase()}',
          );
    }).toList();

    final matchedArtists = artists.where((a) {
      return a.name.toLowerCase().contains(q) ||
          a.genreSummary.toLowerCase().contains(q);
    }).toList();

    _results = (
      tracks: matchedTracks,
      albums: matchedAlbums,
      artists: matchedArtists,
    );
    _resultInputs = inputs;
  }

  Widget _buildResults(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    _updateResults(controller);
    bool show(_Category category) =>
        _category == null ||
        _category == _Category.all ||
        _category == category;
    final matchedTracks = show(_Category.songs)
        ? _results!.tracks
        : const <AudioTrack>[];
    final matchedAlbums = show(_Category.albums)
        ? _results!.albums
        : const <AlbumGroup>[];
    final matchedArtists = show(_Category.artists)
        ? _results!.artists
        : const <ArtistGroup>[];
    final q = _query.trim().toLowerCase();
    final matchedPlaylists = controller.sortedPlaylists
        .where(
          (pl) =>
              show(_Category.playlists) && pl.name.toLowerCase().contains(q),
        )
        .toList();
    if (matchedTracks.isEmpty &&
        matchedAlbums.isEmpty &&
        matchedArtists.isEmpty &&
        matchedPlaylists.isEmpty) {
      return Center(
        child: Text(
          'No results for "${_query.trim()}".',
          style: TextStyle(color: p.textMuted, fontSize: 14),
        ),
      );
    }

    final currentId = controller.currentTrack?.id;
    return CustomScrollView(
      key: ValueKey((_category, q)),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (matchedTracks.isNotEmpty)
                _resultSection(p, 'Songs', matchedTracks.length, (context, i) {
                  final track = matchedTracks[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TrackTile(
                      track: track,
                      isActive: track.id == currentId,
                      isPlaying: controller.isPlaying,
                      onSwipeQueue: () =>
                          queueTrackWithToast(context, controller, track),
                      onTap: () {
                        _focusNode.unfocus();
                        controller.addRecentSearch(
                          RecentSearchItem(
                            type: RecentSearchType.track,
                            id: track.id,
                            title: track.title,
                            subtitle: track.displayArtists,
                            artworkPath: track.artworkPath,
                          ),
                        );
                        final trimmedQuery = _query.trim();
                        controller.playSmartRadio(
                          track,
                          source: trimmedQuery.isNotEmpty
                              ? PlaybackSource(
                                  label: 'PLAYING FROM SEARCH',
                                  title: '"$trimmedQuery"',
                                )
                              : const PlaybackSource(
                                  label: 'PLAYING FROM',
                                  title: 'Search',
                                ),
                        );
                      },
                      onMoreTap: () => showTrackActionsSheet(context, track),
                    ),
                  );
                }),
              if (matchedAlbums.isNotEmpty)
                _resultSection(p, 'Albums', matchedAlbums.length, (context, i) {
                  final album = matchedAlbums[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: () {
                        _focusNode.unfocus();
                        controller.addRecentSearch(
                          RecentSearchItem(
                            type: RecentSearchType.album,
                            id: album.identityKey,
                            title: album.name,
                            subtitle: album.displayArtist,
                            artworkPath: album.artworkPath,
                          ),
                        );
                        Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => AlbumDetailScreen(album: album),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            ArtworkBox(
                              artworkPath: album.artworkPath,
                              size: 46,
                              radius: KazuPalette.radiusCompact,
                              iconSize: 18,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    album.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    album.displayArtist,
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
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: p.iconIdle,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              if (matchedArtists.isNotEmpty)
                _resultSection(p, 'Artists', matchedArtists.length, (
                  context,
                  i,
                ) {
                  final artist = matchedArtists[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: () {
                        _focusNode.unfocus();
                        controller.addRecentSearch(
                          RecentSearchItem(
                            type: RecentSearchType.artist,
                            id: artist.id,
                            title: artist.name,
                            artworkPath: artist.artworkPath,
                          ),
                        );
                        Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => ArtistDetailScreen(artist: artist),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            (artist.artworkPath != null &&
                                    artist.artworkPath!.isNotEmpty)
                                ? ArtworkBox(
                                    artworkPath: artist.artworkPath,
                                    size: 46,
                                    radius: 23,
                                    iconSize: 20,
                                  )
                                : Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      color: p.subtle,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.person_rounded,
                                      size: 20,
                                      color: p.iconIdle,
                                    ),
                                  ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    artist.name,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    controller.uniqueArtistNamed(artist.name) ==
                                            null
                                        ? artist.tracks
                                              .map((track) => track.album)
                                              .toSet()
                                              .take(2)
                                              .join(' · ')
                                        : '${artist.albumCount} albums · ${artist.tracks.length} tracks',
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
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: p.iconIdle,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              if (matchedPlaylists.isNotEmpty)
                _resultSection(p, 'Playlists', matchedPlaylists.length, (
                  context,
                  i,
                ) {
                  final playlist = matchedPlaylists[i];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ArtworkBox(
                      artworkPath: playlist.artworkPath,
                      size: 48,
                      radius: KazuPalette.radiusControl,
                      iconSize: 24,
                    ),
                    title: Text(
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () {
                      _focusNode.unfocus();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              PlaylistDetailScreen(playlistId: playlist.id),
                        ),
                      );
                    },
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _resultSection(
    KazuPalette p,
    String title,
    int count,
    IndexedWidgetBuilder itemBuilder,
  ) {
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          ),
        ),
        SliverList.builder(itemCount: count, itemBuilder: itemBuilder),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }
}
