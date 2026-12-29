import 'dart:async';

import '../widgets/confirm_removal.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_brand.dart';
import '../services/audio_handler.dart';
import '../services/storage_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/equalizer_sheet.dart';
import '../widgets/loading_status.dart';
import '../widgets/mini_player.dart';
import '../widgets/sleep_timer_sheet.dart';
import 'listening_history_screen.dart';
import 'replay_screen.dart';

String _formatCacheBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var amount = bytes.toDouble();
  var unit = 0;
  while (amount >= 1024 && unit < units.length - 1) {
    amount /= 1024;
    unit++;
  }
  return '${amount.toStringAsFixed(unit == 0
      ? 0
      : unit >= 3
      ? 2
      : 1)} ${units[unit]}';
}

String _cacheUsageLabel(int? bytes, int limit) {
  if (limit < 0) return 'Disabled';
  final label = StorageService.allCacheLimits[limit] ?? '$limit MB';
  if (bytes == null) return '$label · Calculating size…';
  final size = _formatCacheBytes(bytes);
  return limit > 0 ? '$size used of $label' : '$label · $size used';
}

enum _Category {
  playback(
    'Playback',
    'Equalizer, crossfade, headphones and sleep timer',
    Icons.tune_rounded,
  ),
  appearance(
    'Appearance',
    'Now Playing, artwork and mini player',
    Icons.palette_outlined,
  ),
  lyrics('Lyrics', 'Font size, alignment and timing', Icons.lyrics_outlined),
  library(
    'Music library',
    'Folders, scanning, filters and playlists',
    Icons.library_music_outlined,
  ),
  storage(
    'Downloads & storage',
    'Wi-Fi preferences and cache',
    Icons.cloud_download_outlined,
  ),
  rewind(
    'Rewind & backup',
    'Listening history, privacy and backups',
    Icons.history_rounded,
  );

  const _Category(this.title, this.subtitle, this.icon);
  final String title, subtitle;
  final IconData icon;
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 36),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Settings',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final category in _Category.values) ...[
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 6,
            ),
            leading: Icon(category.icon, color: p.iconActive, size: 24),
            title: Text(
              category.title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                category.subtitle,
                style: TextStyle(fontSize: 13, color: p.textMuted),
              ),
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              color: p.iconIdle,
              size: 22,
            ),
            onTap: () {
              if (category == _Category.storage) {
                final controller = context.read<MusicController>();
                if (controller.cacheBreakdown.value == null &&
                    !controller.allDownloadsDisabled) {
                  unawaited(controller.refreshCacheUsage());
                }
              }
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => _CategoryPage(category)),
              );
            },
          ),
          Divider(
            height: 1,
            indent: 72,
            endIndent: 16,
            color: p.border.withValues(alpha: 0.45),
          ),
        ],
        const SizedBox(height: 24),
        const _SectionHeader(label: 'About'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppWordmark(
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Version 1.3.0 · Local lossless and compressed audio player',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CategoryPage extends StatelessWidget {
  const _CategoryPage(this.category);
  final _Category category;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final o = controller.options;
        Widget toggle(String key, String title, String subtitle) =>
            _SettingsSwitchRow(
              title: title,
              subtitle: subtitle,
              value: o.flag(key),
              onChanged: (value) => controller.setOption(key, value),
            );
        Widget choose(String key, String title, Map<int, String> values) =>
            _SettingsActionRow(
              title: title,
              subtitle: values[o.number(key)] ?? o.number(key).toString(),
              onTap: () async {
                final result = await showCleanOptionSheet<int>(
                  context: context,
                  title: title,
                  selectedValue: o.number(key),
                  options: [
                    for (final e in values.entries)
                      CleanSheetOption(value: e.key, label: e.value),
                  ],
                );
                if (result != null) await controller.setOption(key, result);
              },
            );
        Widget slider(
          String key,
          String title,
          int min,
          int max,
          String Function(int) label,
        ) => _SettingsActionRow(
          title: title,
          subtitle: label(o.number(key)),
          onTap: () async {
            int value = o.number(key);
            final result = await showModalBottomSheet<int>(
              context: context,
              backgroundColor: p.surface,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              builder: (ctx) => StatefulBuilder(
                builder: (ctx, update) => SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: p.border,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                              ),
                            ),
                            Text(
                              label(value),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: p.textBody,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Slider(
                          min: min.toDouble(),
                          max: max.toDouble(),
                          divisions: max - min,
                          value: value.toDouble(),
                          onChanged: (v) => update(() => value = v.round()),
                        ),
                        if (key == 'font')
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Center(
                              child: Text(
                                'Lyrics preview',
                                style: TextStyle(
                                  fontSize: value.toDouble(),
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, value),
                              child: const Text('Apply'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            if (result != null) await controller.setOption(key, result);
          },
        );
        final sleepLabel = switch (controller.sleepMode) {
          SleepTimerMode.off => 'Off',
          SleepTimerMode.endOfTrack => 'End of track',
          SleepTimerMode.minutes => () {
            final r = controller.sleepRemaining;
            if (r == null) return 'Active';
            final mm = r.inMinutes.toString().padLeft(2, '0');
            final ss = (r.inSeconds % 60).toString().padLeft(2, '0');
            return '$mm:$ss remaining';
          }(),
        };

        Widget section(String heading, List<Widget> rows) => Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SectionHeader(label: heading),
              const SizedBox(height: 4),
              _SettingsGroup(children: rows),
            ],
          ),
        );
        return Scaffold(
          backgroundColor: p.canvas,
          appBar: AppBar(
            backgroundColor: p.canvas,
            foregroundColor: p.textPrimary,
            scrolledUnderElevation: 0,
            centerTitle: false,
            title: Text(
              category.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          bottomNavigationBar: const DockedMiniPlayer(),
          body: SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.only(top: 16, bottom: 12),
              children: switch (category) {
                _Category.playback => [
                  section('Sound', [
                    _SettingsActionRow(
                      title: 'Equalizer',
                      subtitle: controller.eqEnabled
                          ? 'Enabled · ${controller.eqPresetName}'
                          : 'Disabled',
                      onTap: () => showEqualizerSheet(context),
                    ),
                    slider(
                      'fade',
                      'Crossfade',
                      0,
                      12,
                      (v) => v == 0 ? 'Off' : '$v s between songs',
                    ),
                    toggle(
                      'mono',
                      'Mono audio',
                      'Mix stereo channels into both ears',
                    ),
                  ]),
                  section('Headphones & Bluetooth', [
                    toggle(
                      'disconnect',
                      'Pause on disconnect',
                      'Wired headphones and Bluetooth',
                    ),
                    if (o.flag('disconnect'))
                      toggle(
                        'resume',
                        'Resume on reconnect',
                        'Only after headphones disconnected during playback',
                      ),
                  ]),
                  section('Queue & timer', [
                    _SettingsSwitchRow(
                      title: 'Persistent queue',
                      subtitle: 'Remember your playback queue and position across restarts',
                      value: controller.persistentQueue,
                      onChanged: controller.setPersistentQueue,
                    ),
                    _SettingsActionRow(
                      title: 'Sleep Timer',
                      subtitle: sleepLabel,
                      onTap: () => showSleepTimerSheet(context),
                    ),
                  ]),
                ],
                _Category.appearance => [
                  section('Now Playing', [
                    _SettingsActionRow(
                      title: 'Now Playing style',
                      subtitle: controller.nowPlayingLayout.label,
                      onTap: () async {
                        final picked =
                            await showCleanOptionSheet<NowPlayingLayout>(
                              context: context,
                              title: 'Now Playing Style',
                              selectedValue: controller.nowPlayingLayout,
                              options: NowPlayingLayout.values
                                  .map(
                                    (s) => CleanSheetOption<NowPlayingLayout>(
                                      value: s,
                                      label: s.label,
                                      subtitle: s.subtitle,
                                    ),
                                  )
                                  .toList(),
                            );
                        if (picked != null) {
                          await controller.setNowPlayingLayout(picked);
                        }
                      },
                    ),
                    _SettingsSwitchRow(
                      title: 'Animated Artwork Canvas',
                      subtitle: 'Ambient color backdrop and uploaded video or GIF loops',
                      value: controller.animatedCanvasEnabled,
                      onChanged: controller.setAnimatedCanvasEnabled,
                    ),
                    _SettingsSwitchRow(
                      title: 'Show audio specs in player',
                      subtitle: 'Display format, sample rate, and kbps on Now Playing',
                      value: controller.showPlayerAudioSpecs,
                      onChanged: controller.setShowPlayerAudioSpecs,
                    ),
                  ]),
                  section('Mini player', [
                    _SettingsSwitchRow(
                      title: 'Color mini player',
                      subtitle: 'Use the current album page’s cover color',
                      value: controller.colorMiniPlayer,
                      onChanged: controller.setColorMiniPlayer,
                    ),
                  ]),
                  section('Artist page', [
                    _SettingsSwitchRow(
                      title: 'Artist video profiles',
                      subtitle:
                          'Stream animated artist headers without saving to storage',
                      value: controller.artistVideoProfileEnabled,
                      onChanged: controller.setArtistVideoProfileEnabled,
                    ),
                  ]),
                ],
                _Category.lyrics => [
                  section('Display', [
                    slider('font', 'Lyrics font size', 16, 36, (v) => '$v sp'),
                    choose('align', 'Lyrics alignment', {
                      0: 'Original',
                      1: 'Left',
                      2: 'Center',
                    }),
                  ]),
                  section('Sync & controls', [
                    _SettingsSwitchRow(
                      title: 'Auto-fetch Synced Lyrics',
                      subtitle:
                          'Automatically download and cache synced lyrics for your library',
                      value: controller.autoFetchLyrics,
                      onChanged: controller.setAutoFetchLyrics,
                    ),
                    _SettingsActionRow(
                      title: 'Lyrics timing offset',
                      subtitle: controller.lyricsOffsetMs == 0
                          ? 'No offset'
                          : '${controller.lyricsOffsetMs > 0 ? '+' : ''}${controller.lyricsOffsetMs} ms',
                      onTap: () async {
                        final picked = await showCleanOptionSheet<int>(
                          context: context,
                          title: 'Lyrics Timing Offset',
                          selectedValue: controller.lyricsOffsetMs,
                          options:
                              const [
                                    -500,
                                    -300,
                                    -200,
                                    -100,
                                    0,
                                    100,
                                    200,
                                    300,
                                    500,
                                  ]
                                  .map(
                                    (v) => CleanSheetOption<int>(
                                      value: v,
                                      label: v == 0
                                          ? 'No offset'
                                          : '${v > 0 ? '+' : ''}$v ms',
                                      subtitle: v > 0
                                          ? 'Lyrics appear earlier'
                                          : (v < 0
                                                ? 'Lyrics appear later'
                                                : null),
                                    ),
                                  )
                                  .toList(),
                        );
                        if (picked != null) {
                          await controller.setLyricsOffsetMs(picked);
                        }
                      },
                    ),
                    toggle(
                      'tap',
                      'Tap lyrics to seek',
                      'Jump to a synced line',
                    ),
                  ]),
                ],
                _Category.library => [
                  section('Add music', [
                    _SettingsActionRow(
                      title: 'Scan device music',
                      subtitle: controller.watchedFolders.isEmpty
                          ? 'Search default music folders'
                          : 'Scan only the folders you added',
                      busySubtitle: 'Scanning audio files…',
                      onAsyncTap: () async {
                        final added = await controller.scanDeviceMusic();
                        if (!context.mounted) return;
                        showCleanToast(
                          context,
                          added < 0
                              ? 'Permission or scan error'
                              : 'Scan complete ($added new tracks)',
                        );
                      },
                    ),
                    _SettingsActionRow(
                      title: 'Import audio files',
                      subtitle:
                          'Pick FLAC, MP3, WAV, M4A, OGG, AAC, or OPUS files',
                      busySubtitle: 'Importing audio files…',
                      onAsyncTap: () async {
                        final added = await controller.importAudioFiles();
                        if (!context.mounted) return;
                        if (added > 0) {
                          showCleanToast(context, 'Imported $added tracks');
                        }
                      },
                    ),
                    _SettingsActionRow(
                      title: 'Add folder to library',
                      subtitle:
                          '${controller.watchedFolders.length} custom folders tracked',
                      busySubtitle: 'Adding folder…',
                      onAsyncTap: () async {
                        final added = await controller.addAndScanFolder();
                        if (!context.mounted) return;
                        if (added > 0) {
                          showCleanToast(context, 'Added $added tracks');
                        }
                      },
                    ),
                  ]),
                  section('Scanning & filters', [
                    toggle(
                      'startup',
                      'Scan on startup',
                      'Look for new music in your selected folders',
                    ),
                    choose('minimum', 'Minimum track duration', {
                      0: 'All tracks',
                      10: '10 seconds',
                      15: '15 seconds',
                      30: '30 seconds',
                      45: '45 seconds',
                      60: '1 minute',
                      90: '90 seconds',
                      120: '2 minutes',
                    }),
                    _SettingsActionRow(
                      title: 'Exclude a folder',
                      subtitle: 'Hide music in this folder and its subfolders',
                      onAsyncTap: controller.excludeFolder,
                    ),
                    for (final folder in o.excluded)
                      _SettingsActionRow(
                        title: folder,
                        subtitle: 'Excluded · tap to include again',
                        onTap: () => controller.setOption(
                          'excluded',
                          o.excluded.where((e) => e != folder).toList(),
                        ),
                      ),
                    _SettingsActionRow(
                      title: 'Hidden albums',
                      subtitle: controller.hiddenAlbums.isEmpty
                          ? 'None'
                          : '${controller.hiddenAlbums.length} hidden · tap to restore',
                      onTap: () => _showHiddenAlbumsSheet(context, controller),
                    ),
                  ]),
                  section('Playlists', [
                    _SettingsActionRow(
                      title: 'Import playlist',
                      subtitle: 'Match M3U or M3U8 entries to library tracks',
                      onAsyncTap: () async {
                        try {
                          final msg = await controller.importPlaylistFile();
                          if (context.mounted && msg != null)
                            showCleanToast(context, msg);
                        } catch (_) {
                          if (context.mounted)
                            showCleanToast(context, 'Could not read playlist');
                        }
                      },
                    ),
                    _SettingsActionRow(
                      title: 'Export playlist',
                      subtitle: 'Save an M3U or M3U8 file',
                      onAsyncTap: () async {
                        final lists = controller.playlists;
                        if (lists.isEmpty) {
                          showCleanToast(context, 'Create a playlist first');
                          return;
                        }
                        final list = await showCleanOptionSheet<String>(
                          context: context,
                          title: 'Export playlist',
                          options: [
                            for (final pl in lists)
                              CleanSheetOption(value: pl.id, label: pl.name),
                          ],
                        );
                        if (list == null || !context.mounted) return;
                        final ext = await showCleanOptionSheet<String>(
                          context: context,
                          title: 'File format',
                          options: const [
                            CleanSheetOption(value: 'm3u', label: 'M3U'),
                            CleanSheetOption(value: 'm3u8', label: 'M3U8'),
                          ],
                        );
                        if (ext == null) return;
                        try {
                          final msg = await controller.exportPlaylistFile(
                            lists.firstWhere((e) => e.id == list),
                            ext,
                          );
                          if (context.mounted && msg != null)
                            showCleanToast(context, msg);
                        } catch (_) {
                          if (context.mounted)
                            showCleanToast(
                              context,
                              'Could not export playlist',
                            );
                        }
                      },
                    ),
                  ]),
                  section('Library index', [
                    _SettingsActionRow(
                      title: 'Clear library index',
                      subtitle: 'Removes tracks from app index without deleting files',
                      onTap: () async {
                        if (!await confirmRemoval(
                              context,
                              "Clear library index?",
                              "Playback will stop and your tracks and selected folders will be removed from KMusic. Your audio files will stay on your device.",
                              "Clear index",
                            ) ||
                            !context.mounted)
                          return;
                        await controller.clearLibrary();
                        if (context.mounted) {
                          showCleanToast(context, 'Library index cleared');
                        }
                      },
                    ),
                  ]),
                ],
                _Category.storage => [
                  section('Downloads', [
                    toggle(
                      'wifi',
                      'Wi-Fi only downloads',
                      'Artwork, artist photos, metadata and online lyrics',
                    ),
                    _SettingsActionRow(
                      title: 'Scan & download all',
                      busy: controller.isAnyMediaDownloadActive,
                      busySubtitle: () {
                        if (controller.isDownloadingLyrics &&
                            controller.lyricsDownloadTotal > 0) {
                          return controller.isScanningCatalog
                              ? 'Scanning metadata & lyrics (${controller.lyricsDownloadDone} / ${controller.lyricsDownloadTotal})…'
                              : 'Downloading lyrics (${controller.lyricsDownloadDone} / ${controller.lyricsDownloadTotal})…';
                        }
                        if (controller.isDownloadingAnimatedCovers) {
                          return controller.motionDownloadTotal > 0
                              ? 'Downloading animated covers (${controller.motionDownloadDone} / ${controller.motionDownloadTotal})…'
                              : 'Checking animated covers…';
                        }
                        if (controller.isDownloadingArtistPhotos) {
                          return controller.artistPhotoDownloadTotal > 0
                              ? 'Downloading artist photos (${controller.artistPhotoDownloadDone} / ${controller.artistPhotoDownloadTotal})…'
                              : 'Checking artist photos…';
                        }
                        return 'Scanning library metadata…';
                      }(),
                      subtitle: switch ((
                        controller.canDownloadCategory(
                          MediaCacheCategory.animatedCovers,
                        ),
                        controller.autoFetchLyrics &&
                            controller.canDownloadCategory(
                              MediaCacheCategory.lyrics,
                            ),
                        controller.canDownloadCategory(
                          MediaCacheCategory.artistPhotos,
                        ),
                      )) {
                        (true, true, true) =>
                          'Metadata, animated covers, lyrics and artist photos',
                        (true, true, false) =>
                          'Metadata, animated covers and lyrics',
                        (true, false, true) =>
                          'Metadata, animated covers and artist photos',
                        (false, true, true) =>
                          'Metadata, lyrics and artist photos',
                        (true, false, false) => 'Metadata and animated covers',
                        (false, true, false) => 'Metadata and lyrics',
                        (false, false, true) => 'Metadata and artist photos',
                        (false, false, false) =>
                          'Release types, artist credits and genres',
                      },
                      onTap: () {
                        if (controller.allTracks.isEmpty) {
                          showCleanToast(context, 'Scan device music first');
                          return;
                        }
                        if (!controller.options.online) {
                          showCleanToast(
                            context,
                            'Connect to Wi-Fi or turn off Wi-Fi only downloads',
                          );
                          return;
                        }
                        controller.autoScanCatalog();
                        controller.autoDownloadLyrics(forceRetryMisses: true);
                        showCleanToast(
                          context,
                          'Scanning library metadata and downloads…',
                        );
                      },
                    ),
                  ]),
                  ValueListenableBuilder<MediaCacheBreakdown?>(
                    valueListenable: controller.cacheBreakdown,
                    builder: (context, breakdown, _) => section('Cache', [
                      for (final spec in const [
                        (
                          category: MediaCacheCategory.animatedCovers,
                          title: 'Animated covers',
                          downloadLabel: 'Download missing animated covers',
                          downloadToast: 'Downloading missing animated covers…',
                          disabledHint:
                              'Clear downloaded animated covers and stream only as you open or play music.',
                          clearTitle: 'Clear animated covers?',
                          clearBody:
                              'Downloaded animated covers will be removed. Your music files and custom covers will stay.',
                          clearedToast: 'Animated covers cache cleared',
                          disabledToast:
                              'Animated covers cache disabled. Covers will stream on demand.',
                        ),
                        (
                          category: MediaCacheCategory.lyrics,
                          title: 'Lyrics',
                          downloadLabel: 'Download missing lyrics',
                          downloadToast: 'Downloading missing lyrics…',
                          disabledHint:
                              'Clear downloaded lyrics and fetch online lyrics only as you play music.',
                          clearTitle: 'Clear lyrics cache?',
                          clearBody:
                              'Downloaded lyrics will be removed. Your custom, edited and embedded lyrics will stay.',
                          clearedToast: 'Lyrics cache cleared',
                          disabledToast:
                              'Lyrics cache disabled. Online lyrics will load on demand.',
                        ),
                        (
                          category: MediaCacheCategory.artistPhotos,
                          title: 'Artist photos',
                          downloadLabel: 'Download missing artist photos',
                          downloadToast: 'Downloading missing artist photos…',
                          disabledHint:
                              'Clear downloaded artist photos and load them only as you open an artist.',
                          clearTitle: 'Clear artist photos?',
                          clearBody:
                              'Downloaded artist photos will be removed. Your custom artist photos will stay.',
                          clearedToast: 'Artist photos cache cleared',
                          disabledToast:
                              'Artist photos cache disabled. Photos will load on demand.',
                        ),
                      ])
                        _CacheCategoryRow(
                          title: spec.title,
                          bytes: breakdown?.bytesFor(spec.category),
                          limitMb: controller.cacheLimitFor(spec.category),
                          downloadingLabel: controller
                              .categoryDownloadProgressLabel(spec.category),
                          busy:
                              controller.cleaningCache &&
                              (controller.cleaningCacheCategory == null ||
                                  controller.cleaningCacheCategory ==
                                      spec.category),
                          anyBusy: controller.cleaningCache,
                          onTapOptions: () async {
                            final currentLimit = controller.cacheLimitFor(
                              spec.category,
                            );
                            final currentBytes =
                                breakdown?.bytesFor(spec.category) ?? 0;
                            final isLyricsOff =
                                spec.category == MediaCacheCategory.lyrics &&
                                !controller.autoFetchLyrics;
                            final hasTracks = controller.allTracks.isNotEmpty;
                            final canDownload =
                                hasTracks &&
                                currentLimit >= 0 &&
                                !isLyricsOff &&
                                controller.options.online &&
                                !controller.isCacheCategoryFull(spec.category);
                            final downloadSubtitle = !hasTracks
                                ? 'Scan device music first'
                                : currentLimit < 0
                                ? 'Enable a cache limit first'
                                : isLyricsOff
                                ? 'Enable Auto-fetch Synced Lyrics first'
                                : !controller.options.online
                                ? 'Connect to Wi-Fi or turn off Wi-Fi only'
                                : controller.isCacheCategoryFull(spec.category)
                                ? 'Cache limit reached — raise limit or clear space'
                                : 'Fetch and cache items missing from your library';

                            final action = await showCleanOptionSheet<String>(
                              context: context,
                              title: spec.title,
                              options: [
                                CleanSheetOption<String>(
                                  value: 'download',
                                  label: spec.downloadLabel,
                                  subtitle: downloadSubtitle,
                                ),
                                CleanSheetOption<String>(
                                  value: 'limit',
                                  label: 'Cache limit',
                                  subtitle: _cacheUsageLabel(
                                    breakdown?.bytesFor(spec.category),
                                    currentLimit,
                                  ),
                                ),
                              ],
                            );
                            if (!context.mounted || action == null) return;
                            if (action == 'download') {
                              if (!canDownload) {
                                showCleanToast(context, downloadSubtitle);
                                return;
                              }
                              unawaited(
                                controller.downloadMissingCategory(
                                  spec.category,
                                ),
                              );
                              showCleanToast(context, spec.downloadToast);
                              return;
                            }
                            final baseOptions = StorageService.cacheLimitsFor(
                              spec.category,
                            );
                            final optionEntries = <MapEntry<int, String>>[
                              ...baseOptions.entries,
                              if (!baseOptions.containsKey(currentLimit) &&
                                  StorageService.allCacheLimits.containsKey(
                                    currentLimit,
                                  ))
                                MapEntry(
                                  currentLimit,
                                  StorageService.allCacheLimits[currentLimit]!,
                                ),
                            ];
                            final selected = await showCleanOptionSheet<int>(
                              context: context,
                              title: '${spec.title} cache limit',
                              selectedValue: currentLimit,
                              options: [
                                for (final entry in optionEntries)
                                  CleanSheetOption<int>(
                                    value: entry.key,
                                    label: entry.value,
                                    subtitle: entry.key == -1
                                        ? spec.disabledHint
                                        : null,
                                  ),
                              ],
                            );
                            if (!context.mounted ||
                                selected == null ||
                                selected == currentLimit) {
                              return;
                            }
                            try {
                              if ((selected == -1 ||
                                          (selected > 0 &&
                                              currentBytes >
                                                  selected * 1024 * 1024)) &&
                                      !await confirmRemoval(
                                        context,
                                        'Clear cached ${spec.title.toLowerCase()}?',
                                        'This limit will remove downloaded ${spec.title.toLowerCase()}. Your music files and edits will stay.',
                                        'Continue',
                                      ) ||
                                  !context.mounted) {
                                return;
                              }
                              await controller.setCategoryCacheLimit(
                                spec.category,
                                selected,
                              );
                              if (context.mounted && selected == -1) {
                                showCleanToast(context, spec.disabledToast);
                              }
                            } catch (_) {
                              if (context.mounted) {
                                showCleanToast(
                                  context,
                                  'Could not finish updating the cache',
                                );
                              }
                            }
                          },
                          onClear: () async {
                            if (!await confirmRemoval(
                                  context,
                                  spec.clearTitle,
                                  spec.clearBody,
                                  'Clear',
                                ) ||
                                !context.mounted) {
                              return;
                            }
                            try {
                              await controller.clearCacheCategory(
                                spec.category,
                              );
                              if (context.mounted) {
                                showCleanToast(context, spec.clearedToast);
                              }
                            } catch (_) {
                              if (context.mounted) {
                                showCleanToast(context, 'Could not clear cache');
                              }
                            }
                          },
                        ),
                    ]),
                  ),
                ],
                _Category.rewind => [
                  section('Listening activity', [
                    _SettingsActionRow(
                      title: 'Listening History',
                      subtitle: 'Browse and replay past listens',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const ListeningHistoryScreen(),
                        ),
                      ),
                    ),
                    _SettingsActionRow(
                      title: 'Rewind',
                      subtitle: 'View your listening stats & story',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const ReplayScreen(),
                        ),
                      ),
                    ),
                    toggle(
                      'private',
                      'Pause listening history',
                      'Stop recording plays for History, Rewind and personalized mixes',
                    ),
                  ]),
                  section('Backup & restore', [
                    toggle(
                      'extras',
                      'Back up settings and edits',
                      'Include preferences, hidden albums, custom lyrics and edited tags for matching tracks when exporting and restoring JSON. Excludes media files.',
                    ),
                    _SettingsActionRow(
                      title: 'Export Rewind backup',
                      subtitle: 'Save listening history, playlists & favorites (.json)',
                      busySubtitle: 'Exporting backup…',
                      onAsyncTap: () async {
                        final saved = await controller.exportHistoryBackup();
                        if (context.mounted && saved != null) {
                          showCleanToast(context, 'Backup saved');
                        }
                      },
                    ),
                    _SettingsActionRow(
                      title: 'Import Rewind backup',
                      subtitle: 'Restore & merge stats from a saved .json file',
                      busySubtitle: 'Importing backup…',
                      onAsyncTap: () async {
                        if (controller.options.flag('extras') &&
                            !await confirmRemoval(
                              context,
                              'Restore backup?',
                              'Merge your history, favorites and playlists. Saved preferences and matching track edits can replace current values.',
                              'Restore',
                            ))
                          return;
                        final added = await controller.importHistoryBackup();
                        if (!context.mounted) return;
                        if (added < 0) {
                          showCleanToast(context, 'Invalid backup file');
                        } else if (added == 0) {
                          showCleanToast(
                            context,
                            'No new plays. Any included settings and edits have been merged.',
                          );
                        } else {
                          showCleanToast(
                            context,
                            'Restored $added listening events',
                          );
                        }
                      },
                    ),
                  ]),
                ],
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _showHiddenAlbumsSheet(
    BuildContext context,
    MusicController controller,
  ) async {
    final p = context.palette;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      isScrollControlled: true,
      useSafeArea: true,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(KazuPalette.radiusSheet),
        ),
        side: BorderSide(color: p.border, width: 1),
      ),
      builder: (ctx) {
        return BottomSheetSafeArea(
          child: Consumer<MusicController>(
            builder: (context, ctrl, _) {
              final hidden = ctrl.hiddenAlbums;
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Hidden Albums',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        if (hidden.isNotEmpty)
                          TextButton(
                            onPressed: () async {
                              await ctrl.unhideAllAlbums();
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (context.mounted) {
                                showCleanToast(context, 'Restored all albums');
                              }
                            },
                            child: const Text('Unhide all'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (hidden.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          'No hidden albums. Long-press any album in Library to hide it from the Albums tab.',
                          style: TextStyle(fontSize: 13, color: p.textMuted),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 360),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: hidden.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final album = hidden[idx];
                            return Row(
                              children: [
                                ArtworkBox(
                                  artworkPath: album.artworkPath,
                                  size: 44,
                                  radius: KazuPalette.radiusCompact,
                                  iconSize: 18,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                TextButton(
                                  onPressed: () async {
                                    await ctrl.unhideAlbumFromLibrary(album);
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        'Restored "${album.name}"',
                                      );
                                    }
                                  },
                                  child: const Text('Unhide'),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
          color: p.textMuted,
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = children;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          items[i],
          Divider(
            height: 1,
            indent: 16,
            endIndent: 16,
            color: p.border.withValues(
              alpha: i == items.length - 1 ? 0.65 : 0.45,
            ),
          ),
        ],
      ],
    );
  }
}

class _SettingsActionRow extends StatefulWidget {
  const _SettingsActionRow({
    required this.title,
    required this.subtitle,
    this.onTap,
    this.onAsyncTap,
    this.busySubtitle,
    this.busy = false,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Future<void> Function()? onAsyncTap;
  final String? busySubtitle;
  final bool busy;

  @override
  State<_SettingsActionRow> createState() => _SettingsActionRowState();
}

class _SettingsActionRowState extends State<_SettingsActionRow> {
  bool _busy = false;

  Future<void> _runAction() async {
    final action = widget.onAsyncTap;
    if (_busy || action == null) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) showCleanToast(context, 'Could not complete this action');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final busy = _busy || widget.busy;
    return InkWell(
      onTap: busy
          ? null
          : (widget.onAsyncTap == null ? widget.onTap : _runAction),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    busy
                        ? widget.busySubtitle ?? widget.subtitle
                        : widget.subtitle,
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ],
              ),
            ),
            if (busy)
              BusyIndicator(label: widget.busySubtitle ?? widget.subtitle)
            else
              Icon(Icons.chevron_right_rounded, color: p.iconIdle, size: 18),
          ],
        ),
      ),
    );
  }
}

class _CacheCategoryRow extends StatelessWidget {
  const _CacheCategoryRow({
    required this.title,
    required this.bytes,
    required this.limitMb,
    required this.downloadingLabel,
    required this.busy,
    required this.anyBusy,
    required this.onTapOptions,
    required this.onClear,
  });

  final String title;
  final int? bytes;
  final int limitMb;
  final String? downloadingLabel;
  final bool busy;
  final bool anyBusy;
  final VoidCallback onTapOptions;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasCachedBytes = bytes != null && bytes! > 0;
    final isDownloading = downloadingLabel != null;
    final canEdit = !busy && !anyBusy && !isDownloading;
    final canClear = !busy && !anyBusy && hasCachedBytes;
    final subtitle = busy
        ? 'Updating cache…'
        : isDownloading
        ? downloadingLabel!
        : _cacheUsageLabel(bytes, limitMb);

    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: canEdit ? onTapOptions : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          subtitle,
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                      ),
                      if (canEdit) ...[
                        const SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: p.iconIdle,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        if (busy || isDownloading)
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: BusyIndicator(
              label: busy ? 'Updating cache…' : downloadingLabel!,
            ),
          )
        else ...[
          Container(
            width: 1,
            height: 20,
            color: p.border.withValues(alpha: 0.45),
          ),
          InkWell(
            onTap: canClear ? onClear : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: Text(
                'Clear',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: canClear
                      ? p.textPrimary
                      : p.textMuted.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SettingsSwitchRow extends StatelessWidget {
  const _SettingsSwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
