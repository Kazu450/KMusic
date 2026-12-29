import 'package:flutter/material.dart';

import '../widgets/confirm_removal.dart';

import 'package:provider/provider.dart';

import '../models/listening_history.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/rewind_details.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/empty_state_view.dart';
import 'album_detail_screen.dart';
import 'artist_detail_screen.dart';
import 'replay_story_screen.dart';

class ReplayScreen extends StatefulWidget {
  const ReplayScreen({super.key});

  @override
  State<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends State<ReplayScreen> {
  ReplayPeriod _period = ReplayPeriod.thisMonth;
  DateTime _selectedDate = DateTime.now();

  Future<void> _handleImport(MusicController controller) async {
    if (controller.options.flag('extras') &&
        !await confirmRemoval(
          context,
          'Restore backup?',
          'Merge your history, favorites and playlists. Saved preferences and matching track edits can replace current values.',
          'Restore',
        ))
      return;
    final added = await controller.importHistoryBackup();
    if (!mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Invalid Rewind backup file');
    } else if (added == 0) {
      showCleanToast(
        context,
        'No new plays. Any included settings and edits have been merged.',
      );
    } else {
      showCleanToast(context, 'Restored $added listening events');
    }
  }

  Future<void> _handleExport(MusicController controller) async {
    final saved = await controller.exportHistoryBackup();
    if (!mounted || saved == null) return;
    showCleanToast(context, 'Backup saved to $saved');
  }

  Future<void> _chooseMonth() async {
    final month = await showCleanOptionSheet<int>(
      context: context,
      title: 'Choose month',
      selectedValue: _selectedDate.month,
      options: [
        for (var month = 1; month <= 12; month++)
          CleanSheetOption(value: month, label: ReplayStats.monthName(month)),
      ],
    );
    if (mounted && month != null) {
      setState(() => _selectedDate = DateTime(_selectedDate.year, month));
    }
  }

  Future<void> _chooseYear(MusicController controller) async {
    final years = {
      DateTime.now().year,
      _selectedDate.year,
      for (final play in controller.playHistory) play.playedAt.toLocal().year,
    }.toList()..sort((a, b) => b.compareTo(a));
    final year = await showCleanOptionSheet<int>(
      context: context,
      title: 'Choose year',
      selectedValue: _selectedDate.year,
      options: [
        for (final year in years) CleanSheetOption(value: year, label: '$year'),
      ],
    );
    if (mounted && year != null) {
      setState(() => _selectedDate = DateTime(year, _selectedDate.month));
    }
  }

  Future<void> _showBackupSheet(MusicController controller) async {
    final last = controller.lastHistoryBackupAt;
    final action = await showCleanOptionSheet<String>(
      context: context,
      title: 'Rewind Backup & Restore',
      options: [
        CleanSheetOption(
          value: 'export',
          label: 'Export backup (.json)',
          subtitle: last == null
              ? 'Save listening history, playlists, and favorites'
              : 'Last backup: ${MaterialLocalizations.of(context).formatMediumDate(last)}',
          leading: const Icon(Icons.upload_file_outlined),
        ),
        const CleanSheetOption(
          value: 'import',
          label: 'Import & restore backup (.json)',
          subtitle: 'Merges history without duplicating plays',
          leading: Icon(Icons.download_outlined),
        ),
      ],
    );
    if (!mounted) return;
    if (action == 'export') await _handleExport(controller);
    if (action == 'import') await _handleImport(controller);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Consumer<MusicController>(
      builder: (context, controller, _) => ListenableBuilder(
        listenable: controller.rewindProgress,
        builder: (context, _) => _buildRewind(controller, p),
      ),
    );
  }

  Widget _buildRewind(MusicController controller, KazuPalette p) {
    final stats = controller.replayStatsFor(_period, date: _selectedDate);

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        title: const Text('Rewind'),
        actions: [
          IconButton(
            onPressed: () => _showBackupSheet(controller),
            icon: Icon(Icons.backup_outlined, color: p.iconActive),
            tooltip: 'Backup & restore',
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: ReplayPeriod.values.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final period = ReplayPeriod.values[idx];
                final active = _period == period;
                return InkWell(
                  onTap: () => setState(() => _period = period),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: active ? p.brandAccent : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Text(
                      period.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: active ? p.textPrimary : p.textMuted,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_period != ReplayPeriod.allTime)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 18,
                  runSpacing: 4,
                  children: [
                    if (_period == ReplayPeriod.thisMonth)
                      _InlinePeriodPicker(
                        label: ReplayStats.monthName(_selectedDate.month),
                        onTap: _chooseMonth,
                      ),
                    _InlinePeriodPicker(
                      label: '${_selectedDate.year}',
                      onTap: () => _chooseYear(controller),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Divider(height: 1, color: p.border.withValues(alpha: 0.45)),
          Expanded(
            child: stats.isEmpty
                ? EmptyStateView(
                    title: _period == ReplayPeriod.allTime
                        ? 'No listening history yet'
                        : 'No plays for this period',
                    description: _period == ReplayPeriod.allTime
                        ? 'Listen to songs to build your Rewind, or import a saved backup.'
                        : 'Choose a different month or year to see your listening stats.',
                    primaryLabel: 'Import backup',
                    onPrimaryPressed: () => _handleImport(controller),
                  )
                : _buildDashboard(context, p, controller, stats),
          ),
        ],
      ),
    );
  }

  void _openRewindStory(BuildContext context, ReplayStats stats) {
    Navigator.push(
      context,
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => ReplayStoryScreen(stats: stats),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween(begin: 0.96, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  Widget _buildDashboard(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
    ReplayStats stats,
  ) {
    final topArtistArt = stats.topArtists.firstOrNull?.artworkPath;
    final topTrackArt = stats.topTracks.firstOrNull?.artworkPath;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 36),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stats.periodTitle,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      TweenAnimationBuilder<int>(
                        key: ValueKey('${_period.name}_${stats.totalMinutes}'),
                        tween: IntTween(begin: 0, end: stats.totalMinutes),
                        duration: const Duration(milliseconds: 700),
                        curve: Curves.easeOutCubic,
                        builder: (_, val, _) => Text(
                          '$val',
                          style: TextStyle(
                            fontSize: 48,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                            letterSpacing: -1.6,
                            height: 1.0,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'min',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.textBody,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (topArtistArt != null && topArtistArt.isNotEmpty)
              RewindArtistAvatar(
                artworkPath: topArtistArt,
                size: 64,
                iconSize: 26,
              )
            else if (topTrackArt != null && topTrackArt.isNotEmpty)
              ArtworkBox(
                artworkPath: topTrackArt,
                size: 62,
                radius: KazuPalette.radiusCompact,
                iconSize: 22,
              ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            _MiniStat(label: 'Plays', value: '${stats.totalPlays}'),
            _MiniStat(label: 'Songs', value: '${stats.uniqueSongs}'),
            _MiniStat(label: 'Artists', value: '${stats.uniqueArtists}'),
            _MiniStat(label: 'Albums', value: '${stats.uniqueAlbums}'),
          ],
        ),
        const SizedBox(height: 20),
        Divider(height: 1, color: p.border.withValues(alpha: 0.45)),
        InkWell(
          onTap: () => _openRewindStory(context, stats),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 15),
            child: Row(
              children: [
                Icon(Icons.play_arrow_rounded, size: 22, color: p.textPrimary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Play Rewind Story',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 20, color: p.iconIdle),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: p.border.withValues(alpha: 0.55)),
        if (stats.topTracks.isNotEmpty) ...[
          const SizedBox(height: 24),
          const _SectionTitle(label: 'Top Songs'),
          const SizedBox(height: 10),
          ...List.generate(stats.topTracks.take(5).length, (i) {
            final item = stats.topTracks[i];
            final matchingTrack = controller.allTracks
                .where((t) => t.id == item.trackId)
                .firstOrNull;
            return _RankedRow(
              rank: i + 1,
              title: item.title,
              subtitle: item.artist,
              trailingPrimary: songPlayLabel(item.playCount),
              trailingSecondary: '${item.minutes} min',
              artworkPath: item.artworkPath,
              onTap: matchingTrack == null
                  ? null
                  : () => controller.playSmartRadio(
                      matchingTrack,
                      source: const PlaybackSource(
                        label: 'PLAYING FROM',
                        title: 'Rewind',
                      ),
                    ),
            );
          }),
        ],
        if (stats.topArtists.isNotEmpty) ...[
          const SizedBox(height: 16),
          Divider(height: 1, color: p.border.withValues(alpha: 0.45)),
          const SizedBox(height: 22),
          const _SectionTitle(label: 'Top Artists'),
          const SizedBox(height: 10),
          ...List.generate(stats.topArtists.take(5).length, (i) {
            final item = stats.topArtists[i];
            final matchingArtist = item.artistId == null
                ? controller.uniqueArtistNamed(item.name)
                : controller.artistById(item.artistId!);
            return _RankedRow(
              rank: i + 1,
              title: item.name,
              subtitle: '',
              trailingPrimary: '${item.minutes} min',
              artworkPath: item.artworkPath,
              isCircleArtwork: true,
              onTap: matchingArtist == null
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ArtistDetailScreen(artist: matchingArtist),
                      ),
                    ),
            );
          }),
        ],
        if (stats.topAlbums.isNotEmpty) ...[
          const SizedBox(height: 16),
          Divider(height: 1, color: p.border.withValues(alpha: 0.45)),
          const SizedBox(height: 22),
          const _SectionTitle(label: 'Top Albums'),
          const SizedBox(height: 10),
          ...List.generate(stats.topAlbums.take(5).length, (i) {
            final item = stats.topAlbums[i];
            final matchingAlbum =
                controller.albums
                    .where(
                      (a) =>
                          a.name.toLowerCase() == item.name.toLowerCase() &&
                          (a.displayArtist.toLowerCase() ==
                                  item.artist.toLowerCase() ||
                              a.artist.toLowerCase() ==
                                  item.artist.toLowerCase()),
                    )
                    .firstOrNull ??
                controller.albums
                    .where(
                      (a) => a.name.toLowerCase() == item.name.toLowerCase(),
                    )
                    .firstOrNull;
            return _RankedRow(
              rank: i + 1,
              title: item.name,
              subtitle: item.artist,
              trailingPrimary: '${item.minutes} min',
              artworkPath: item.artworkPath,
              onTap: matchingAlbum == null
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => AlbumDetailScreen(album: matchingAlbum),
                      ),
                    ),
            );
          }),
        ],
        if (stats.topGenres.isNotEmpty) ...[
          const SizedBox(height: 16),
          Divider(height: 1, color: p.border.withValues(alpha: 0.45)),
          const SizedBox(height: 22),
          const _SectionTitle(label: 'Top Genres'),
          const SizedBox(height: 10),
          for (final genre in stats.topGenres)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          genre.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '${(genre.share * 100).round()}% · ${genre.minutes} min',
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  LinearProgressIndicator(
                    value: genre.share.clamp(0.0, 1.0),
                    minHeight: 2,
                    borderRadius: BorderRadius.zero,
                    backgroundColor: p.subtle,
                    valueColor: AlwaysStoppedAnimation(p.brandAccent),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _InlinePeriodPicker extends StatelessWidget {
  const _InlinePeriodPicker({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.expand_more_rounded, size: 18, color: p.textMuted),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Text(
      label,
      style: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
        letterSpacing: -0.2,
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 11, color: p.textMuted)),
        ],
      ),
    );
  }
}

class _RankedRow extends StatelessWidget {
  const _RankedRow({
    required this.rank,
    required this.title,
    required this.subtitle,
    required this.trailingPrimary,
    this.trailingSecondary,
    this.artworkPath,
    this.isCircleArtwork = false,
    this.onTap,
  });

  final int rank;
  final String title;
  final String subtitle;
  final String trailingPrimary;
  final String? trailingSecondary;
  final String? artworkPath;
  final bool isCircleArtwork;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                '$rank',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: rank == 1 ? p.textPrimary : p.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (isCircleArtwork)
              RewindArtistAvatar(
                artworkPath: artworkPath,
                size: 44,
                iconSize: 20,
              )
            else
              ArtworkBox(
                artworkPath: artworkPath,
                size: 44,
                radius: KazuPalette.radiusCompact,
                iconSize: 18,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  trailingPrimary,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                if (trailingSecondary case final secondary?) ...[
                  const SizedBox(height: 2),
                  Text(
                    secondary,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: p.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
