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

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  SearchScreenState createState() => SearchScreenState();
}

class SearchScreenState extends State<SearchScreen> {
  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  String _query = '';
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
      if (value.isNotEmpty) _isSearchActive = true;
    });
  }

  void _exitSearchMode() {
    _textController.clear();
    _focusNode.unfocus();
    setState(() {
      _query = '';
      _isSearchActive = false;
    });
  }

  bool handleBack() {
    if (!_isSearchActive) return false;
    _exitSearchMode();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Consumer<MusicController>(
      builder: (context, controller, _) {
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
                  if (_isSearchActive)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: IconButton(
                        onPressed: _exitSearchMode,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 20,
                          color: p.iconActive,
                        ),
                        tooltip: 'Back to browse',
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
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
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Songs, artists, or albums',
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: p.iconIdle,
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
            const SizedBox(height: 14),
            Expanded(
              child: allTracks.isEmpty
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
        child: Padding(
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
              onPressed: controller.clearRecentSearches,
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
        _applyQuery(item.title);
        return;
    }
  }

  Widget _buildBrowseCategories(KazuPalette p, MusicController controller) {
    final genreCounts = <String, int>{};
    for (final album in controller.albums) {
      final g = album.effectiveGenre;
      if (g != null && g.trim().isNotEmpty) {
        genreCounts[g] = (genreCounts[g] ?? 0) + album.tracks.length;
      }
    }
    final genres = genreCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final useGenres = genres.isNotEmpty;
    final items = useGenres
        ? genres.take(12).map((e) => (label: e.key, count: e.value)).toList()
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
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 74,
          ),
          itemCount: items.length,
          itemBuilder: (_, idx) {
            final entry = items[idx];
            return InkWell(
              onTap: () {
                _textController.text = entry.label;
                _applyQuery(entry.label);
              },
              borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surface,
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
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${entry.count} tracks',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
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
    final (
      tracks: matchedTracks,
      albums: matchedAlbums,
      artists: matchedArtists,
    ) = _results!;
    if (matchedTracks.isEmpty &&
        matchedAlbums.isEmpty &&
        matchedArtists.isEmpty) {
      return Center(
        child: Text(
          'No results for "${_query.trim()}".',
          style: TextStyle(color: p.textMuted, fontSize: 14),
        ),
      );
    }

    final currentId = controller.currentTrack?.id;
    return CustomScrollView(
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
