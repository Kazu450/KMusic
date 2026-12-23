import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/clean_toast.dart';
import '../widgets/empty_state_view.dart';
import 'collection_detail_screen.dart';

class FoldersScreen extends StatelessWidget {
  const FoldersScreen({super.key});

  Future<void> _addFolder(
    BuildContext context,
    MusicController controller,
  ) async {
    final added = await controller.addAndScanFolder();
    if (!context.mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Failed to scan selected folder');
    } else if (added > 0) {
      showCleanToast(context, 'Added $added tracks from folder');
    }
  }

  Future<void> _importFiles(
    BuildContext context,
    MusicController controller,
  ) async {
    final added = await controller.importAudioFiles();
    if (!context.mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Could not import selected files');
    } else if (added > 0) {
      showCleanToast(context, 'Imported $added tracks');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final folders = controller.folders;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Folders',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${folders.length} directories',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: p.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => _addFolder(context, controller),
                    icon: Icon(
                      Icons.create_new_folder_outlined,
                      color: p.iconActive,
                    ),
                    tooltip: 'Add folder',
                  ),
                ],
              ),
            ),
            Expanded(
              child: folders.isEmpty
                  ? EmptyStateView(
                      title: 'No audio folders added',
                      description:
                          'Select a folder on your device containing FLAC, MP3, WAV, or M4A music files.',
                      primaryLabel: 'Add folder',
                      onPrimaryPressed: () => _addFolder(context, controller),
                      secondaryLabel: 'Import files',
                      onSecondaryPressed: () =>
                          _importFiles(context, controller),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: folders.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final folder = folders[index];
                        return InkWell(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => CollectionDetailScreen(
                                title: folder.name,
                                subtitle:
                                    '${folder.tracks.length} tracks · ${folder.path}',
                                tracks: folder.tracks,
                              ),
                            ),
                          ),
                          borderRadius:
                              BorderRadius.circular(KazuPalette.radiusCompact),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        folder.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        folder.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: p.textMuted,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${folder.tracks.length} tracks',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: p.textBody,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: p.iconIdle,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
