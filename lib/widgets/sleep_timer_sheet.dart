import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/audio_handler.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'clean_bottom_sheet.dart';
import 'clean_toast.dart';

Future<void> showSleepTimerSheet(BuildContext context) {
  final p = context.palette;
  final options = <(String, VoidCallback, bool Function(MusicController))>[
    (
      'Off',
      () {
        context.read<MusicController>().cancelSleepTimer();
        showCleanToast(context, 'Sleep timer turned off');
      },
      (c) => c.sleepMode == SleepTimerMode.off,
    ),
    (
      '15 minutes',
      () {
        context.read<MusicController>().setSleepTimerMinutes(15);
        showCleanToast(context, 'Sleep timer set for 15 minutes');
      },
      (_) => false,
    ),
    (
      '30 minutes',
      () {
        context.read<MusicController>().setSleepTimerMinutes(30);
        showCleanToast(context, 'Sleep timer set for 30 minutes');
      },
      (_) => false,
    ),
    (
      '45 minutes',
      () {
        context.read<MusicController>().setSleepTimerMinutes(45);
        showCleanToast(context, 'Sleep timer set for 45 minutes');
      },
      (_) => false,
    ),
    (
      '60 minutes',
      () {
        context.read<MusicController>().setSleepTimerMinutes(60);
        showCleanToast(context, 'Sleep timer set for 60 minutes');
      },
      (_) => false,
    ),
    (
      'End of current track',
      () {
        context.read<MusicController>().setSleepEndOfTrack();
        showCleanToast(context, 'Playback will pause after this track');
      },
      (c) => c.sleepMode == SleepTimerMode.endOfTrack,
    ),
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
        child: SingleChildScrollView(
          child: Consumer<MusicController>(
          builder: (context, controller, _) {
            final remaining = controller.sleepRemaining;
            String statusText = 'No active timer';
            if (controller.sleepMode == SleepTimerMode.endOfTrack) {
              statusText = 'Pauses at end of track';
            } else if (remaining != null) {
              final mm = remaining.inMinutes.toString().padLeft(2, '0');
              final ss = (remaining.inSeconds % 60).toString().padLeft(2, '0');
              statusText = '$mm:$ss remaining';
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Sleep Timer',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      Text(
                        statusText,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: p.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: p.border),
                ...options.map((item) {
                  final active = item.$3(controller);
                  return InkWell(
                    onTap: () {
                      Navigator.pop(ctx);
                      item.$2();
                    },
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            item.$1,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight:
                                  active ? FontWeight.w600 : FontWeight.w400,
                              color: p.textPrimary,
                            ),
                          ),
                          if (active)
                            Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: p.iconActive,
                            ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
              ],
            );
          },
        ),
      ),
      );
    },
  );
}
