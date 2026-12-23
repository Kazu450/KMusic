import 'package:flutter/material.dart';

import '../models/audio_track.dart';
import '../theme/app_tokens.dart';
import 'clean_bottom_sheet.dart';

Future<void> showTrackInfoSheet(BuildContext context, AudioTrack track) {
  final p = context.palette;
  final rows = <(String, String)>[
    ('Title', track.title),
    ('Artist', track.displayArtists),
    ('Album', track.album),
    ('Format', track.format.toUpperCase()),
    (
      'Sample Rate',
      track.formattedSampleRate.isEmpty ? 'Unknown' : track.formattedSampleRate
    ),
    (
      'Bitrate',
      track.formattedBitrate.isEmpty ? 'Unknown' : track.formattedBitrate
    ),
    ('Duration', track.formattedDuration),
    ('File Size', track.formattedFileSize),
    ('Folder', track.folderPath),
    ('File Path', track.filePath),
  ];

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
          initialChildSize: 0.58,
          minChildSize: 0.4,
          maxChildSize: 0.85,
          builder: (_, scrollController) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Audio Specifications',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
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
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    padding: const EdgeInsets.all(20),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 20,
                      color: p.border,
                    ),
                    itemBuilder: (_, idx) {
                      final row = rows[idx];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.$1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: p.textMuted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            row.$2,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
  );
}
