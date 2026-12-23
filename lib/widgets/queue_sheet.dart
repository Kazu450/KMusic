import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'clean_bottom_sheet.dart';

Future<void> showQueueSheet(BuildContext context) {
  final p = context.palette;
  return showModalBottomSheet<void>(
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
        extraBottom: 0,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Consumer<MusicController>(
              builder: (context, controller, _) {
                final queue = controller.queueTracks;
                final currentId = controller.currentTrack?.id;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Play Queue',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${queue.length} tracks',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(Icons.close_rounded, color: p.iconIdle),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: p.border),
                    if (queue.isEmpty)
                      Expanded(
                        child: Center(
                          child: Text(
                            'Your play queue is empty.',
                            style: TextStyle(color: p.textMuted, fontSize: 14),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ReorderableListView.builder(
                          scrollController: scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          itemCount: queue.length,
                          onReorderItem: controller.reorderQueue,
                          itemBuilder: (context, index) {
                            final track = queue[index];
                            final active = track.id == currentId;
                            return Container(
                              key: ValueKey('${track.id}::$index'),
                              margin: const EdgeInsets.only(bottom: 4),
                              decoration: active
                                  ? BoxDecoration(
                                      color: p.subtle.withValues(alpha: 0.65),
                                      borderRadius: BorderRadius.circular(
                                        KazuPalette.radiusCompact,
                                      ),
                                    )
                                  : null,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 2,
                                ),
                                onTap: () => controller.playQueueIndex(index),
                                leading: ArtworkBox(
                                  artworkPath: track.artworkPath,
                                  size: 40,
                                  radius: KazuPalette.radiusCompact,
                                  iconSize: 16,
                                ),
                                title: Text(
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
                                subtitle: Text(
                                  track.displayArtists,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.textMuted,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      onPressed: () =>
                                          controller.removeFromQueue(index),
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: p.iconIdle,
                                      ),
                                      tooltip: 'Remove from queue',
                                    ),
                                    ReorderableDragStartListener(
                                      index: index,
                                      child: Icon(
                                        Icons.drag_handle_rounded,
                                        size: 20,
                                        color: p.iconIdle,
                                      ),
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
          },
        ),
      );
    },
  );
}
