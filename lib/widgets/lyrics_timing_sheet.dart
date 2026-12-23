import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'clean_bottom_sheet.dart';

/// Per-song fine adjustment so lyrics line up with the vocals of this exact file.
Future<void> showLyricsTimingSheet(BuildContext context) {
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
        child: Consumer<MusicController>(
          builder: (context, controller, _) {
            final ms = controller.trackLyricsOffsetMs;
            final label = ms == 0 ? '0 ms' : '${ms > 0 ? '+' : ''}$ms ms';

            Widget stepButton(String text, int delta) {
              return Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      controller.setTrackLyricsOffsetMs(ms + delta),
                  child: Text(text),
                ),
              );
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lyric Timing',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Saved for this song only. Positive values show lyrics earlier, negative values show them later.',
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      stepButton('-500', -500),
                      const SizedBox(width: 8),
                      stepButton('-100', -100),
                      const SizedBox(width: 8),
                      stepButton('+100', 100),
                      const SizedBox(width: 8),
                      stepButton('+500', 500),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      stepButton('-50', -50),
                      const SizedBox(width: 8),
                      stepButton('+50', 50),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed:
                          ms == 0 ? null : () => controller.setTrackLyricsOffsetMs(0),
                      child: const Text('Reset'),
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
