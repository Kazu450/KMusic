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
import '../widgets/sleep_timer_sheet.dart';
import 'listening_history_screen.dart';
import 'replay_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Consumer<MusicController>(
      builder: (context, controller, _) {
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
            const SizedBox(height: 20),
            _SectionHeader(label: 'Appearance'),
            const SizedBox(height: 4),
            _SettingsGroup(
              children: [
                _SettingsActionRow(
                  title: 'Now Playing layout',
                  subtitle: controller.tallArtwork
                      ? 'Minimal · headerless layout with larger artwork'
                      : 'Standard · header bar with 1:1 square artwork',
                  onTap: () async {
                    final picked = await showCleanOptionSheet<bool>(
                      context: context,
                      title: 'Now Playing Layout',
                      selectedValue: controller.tallArtwork,
                      options: const [
                        CleanSheetOption<bool>(
                          value: false,
                          label: 'Standard',
                          subtitle: 'Header bar with 1:1 square artwork',
                        ),
                        CleanSheetOption<bool>(
                          value: true,
                          label: 'Minimal',
                          subtitle:
                              'Headerless layout with larger artwork and edge-to-edge motion',
                        ),
                      ],
                    );
                    if (picked != null) {
                      await controller.setTallArtwork(picked);
                    }
                  },
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsSwitchRow(
                  title: 'Color mini player',
                  subtitle: 'Use the current album page’s cover color',
                  value: controller.colorMiniPlayer,
                  onChanged: controller.setColorMiniPlayer,
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsSwitchRow(
                  title: 'Animated Artwork Canvas',
                  subtitle:
                      'Ambient color backdrop and uploaded video or GIF loops',
                  value: controller.animatedCanvasEnabled,
                  onChanged: controller.setAnimatedCanvasEnabled,
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Animated artwork quality',
                  subtitle: '${controller.animatedArtworkQuality}p',
                  onTap: () async {
                    final picked = await showCleanOptionSheet<int>(
                      context: context,
                      title: 'Animated Artwork Quality',
                      selectedValue: controller.animatedArtworkQuality,
                      options: [
                        for (final quality
                            in StorageService.animatedArtworkQualities)
                          CleanSheetOption<int>(
                            value: quality,
                            label: '${quality}p',
                            subtitle: 'Prefer up to $quality × $quality',
                          ),
                      ],
                    );
                    if (picked != null) {
                      await controller.setAnimatedArtworkQuality(picked);
                    }
                  },
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                const _AnimatedArtworkCacheRow(),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsSwitchRow(
                  title: 'Show audio specs in player',
                  subtitle:
                      'Display format, sample rate, and kbps on Now Playing',
                  value: controller.showPlayerAudioSpecs,
                  onChanged: controller.setShowPlayerAudioSpecs,
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsSwitchRow(
                  title: 'Auto-fetch Synced Lyrics',
                  subtitle:
                      'Automatically fetch word-synced and line-synced lyrics',
                  value: controller.autoFetchLyrics,
                  onChanged: controller.setAutoFetchLyrics,
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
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
                          const [-500, -300, -200, -100, 0, 100, 200, 300, 500]
                              .map(
                                (v) => CleanSheetOption<int>(
                                  value: v,
                                  label: v == 0
                                      ? 'No offset'
                                      : '${v > 0 ? '+' : ''}$v ms',
                                  subtitle: v > 0
                                      ? 'Lyrics appear earlier'
                                      : (v < 0 ? 'Lyrics appear later' : null),
                                ),
                              )
                              .toList(),
                    );
                    if (picked != null) {
                      await controller.setLyricsOffsetMs(picked);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionHeader(label: 'Library'),
            const SizedBox(height: 4),
            _SettingsGroup(
              children: [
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
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Import audio files',
                  subtitle: 'Pick FLAC, MP3, WAV, M4A, OGG, AAC, or OPUS files',
                  busySubtitle: 'Importing audio files…',
                  onAsyncTap: () async {
                    final added = await controller.importAudioFiles();
                    if (!context.mounted) return;
                    if (added > 0) {
                      showCleanToast(context, 'Imported $added tracks');
                    }
                  },
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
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
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Auto-scan profiles, motion art & genres',
                  busy: controller.isScanningCatalog,
                  subtitle: controller.isScanningCatalog
                      ? 'Scanning library metadata...'
                      : 'Detect artist photos, motion covers, genres & release types',
                  onTap: () {
                    controller.autoScanCatalog(forceRefresh: true);
                    showCleanToast(
                      context,
                      'Scanning artist photos & motion covers...',
                    );
                  },
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Hidden albums',
                  subtitle: controller.hiddenAlbums.isEmpty
                      ? 'None'
                      : '${controller.hiddenAlbums.length} hidden · tap to restore',
                  onTap: () => _showHiddenAlbumsSheet(context, controller),
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Clear library index',
                  subtitle:
                      'Removes tracks from app index without deleting files',
                  onTap: () async {
                    await controller.clearLibrary();
                    if (context.mounted) {
                      showCleanToast(context, 'Library index cleared');
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionHeader(label: 'Audio'),
            const SizedBox(height: 4),
            _SettingsGroup(
              children: [
                _SettingsSwitchRow(
                  title: 'Persistent queue',
                  subtitle: 'Remember your playback queue and position across restarts',
                  value: controller.persistentQueue,
                  onChanged: controller.setPersistentQueue,
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Equalizer',
                  subtitle: controller.eqEnabled
                      ? 'Enabled · ${controller.eqPresetName}'
                      : 'Disabled',
                  onTap: () => showEqualizerSheet(context),
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Sleep Timer',
                  subtitle: sleepLabel,
                  onTap: () => showSleepTimerSheet(context),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionHeader(label: 'Rewind & Backup'),
            const SizedBox(height: 4),
            _SettingsGroup(
              children: [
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
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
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
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Export Rewind backup',
                  subtitle:
                      'Save listening history, playlists & favorites (.json)',
                  busySubtitle: 'Exporting backup…',
                  onAsyncTap: () async {
                    final saved = await controller.exportHistoryBackup();
                    if (context.mounted && saved != null) {
                      showCleanToast(context, 'Backup saved');
                    }
                  },
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: p.border.withValues(alpha: 0.45),
                ),
                _SettingsActionRow(
                  title: 'Import Rewind backup',
                  subtitle: 'Restore & merge stats from a saved .json file',
                  busySubtitle: 'Importing backup…',
                  onAsyncTap: () async {
                    final added = await controller.importHistoryBackup();
                    if (!context.mounted) return;
                    if (added < 0) {
                      showCleanToast(context, 'Invalid backup file');
                    } else if (added == 0) {
                      showCleanToast(context, 'Backup already up to date');
                    } else {
                      showCleanToast(
                        context,
                        'Restored $added listening events',
                      );
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SectionHeader(label: 'About'),
            const SizedBox(height: 4),
            _SettingsGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        appName,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Version 1.0.0 · Local lossless and compressed audio player',
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...children,
        Divider(
          height: 1,
          indent: 16,
          endIndent: 16,
          color: p.border.withValues(alpha: 0.65),
        ),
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
    final enabled = widget.onTap != null || widget.onAsyncTap != null;
    return InkWell(
      onTap: (busy || !enabled)
          ? null
          : (widget.onAsyncTap == null ? widget.onTap : _runAction),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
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
              else if (enabled)
                Icon(Icons.chevron_right_rounded, color: p.iconIdle, size: 18),
            ],
          ),
        ),
      ),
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

class _AnimatedArtworkCacheRow extends StatefulWidget {
  const _AnimatedArtworkCacheRow();

  @override
  State<_AnimatedArtworkCacheRow> createState() =>
      _AnimatedArtworkCacheRowState();
}

class _AnimatedArtworkCacheRowState extends State<_AnimatedArtworkCacheRow> {
  int? _bytes;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _loadSize();
  }

  Future<void> _loadSize() async {
    final bytes = await context
        .read<MusicController>()
        .animatedArtworkCacheBytes();
    if (!mounted) return;
    setState(() => _bytes = bytes);
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _confirmAndClear() async {
    if (_clearing) return;
    final currentBytes = _bytes ?? 0;
    if (currentBytes <= 0) {
      showCleanToast(context, 'Animated artwork cache is already empty');
      return;
    }

    final p = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'Clear animated artwork cache?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        content: Text(
          'Deletes ${_formatBytes(currentBytes)} of downloaded animated cover videos to free up storage. Custom videos you picked yourself are kept.',
          style: TextStyle(fontSize: 13, color: p.textBody, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: p.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Clear',
              style: TextStyle(
                color: p.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      final freed = await context
          .read<MusicController>()
          .clearAnimatedArtworkCache();
      if (!mounted) return;
      await _loadSize();
      if (!mounted) return;
      showCleanToast(
        context,
        freed > 0
            ? 'Cleared ${_formatBytes(freed)} of animated artwork'
            : 'Animated artwork cache cleared',
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final subtitle = _clearing
        ? 'Clearing cached videos…'
        : bytes == null
        ? 'Calculating storage…'
        : bytes == 0
        ? 'No cached animated videos'
        : '${_formatBytes(bytes)} cached · tap to free space';

    return _SettingsActionRow(
      title: 'Clear animated artwork cache',
      subtitle: subtitle,
      onTap: _clearing ? null : _confirmAndClear,
    );
  }
}
