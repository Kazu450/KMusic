import '../widgets/confirm_removal.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../services/lyrics_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'clean_bottom_sheet.dart';
import 'clean_toast.dart';

Future<void> showEditLyricsSheet(
  BuildContext context, {
  AudioTrack? track,
}) async {
  final controller = context.read<MusicController>();
  final target = track ?? controller.currentTrack;
  if (target == null) return;

  final initialText = await controller.loadRawLyricsForEditing(target);
  final hasCustom = await controller.hasCustomLyrics(target);
  if (!context.mounted) return;

  final p = context.palette;
  final textCtrl = TextEditingController(text: initialText);

  String detectFormatLabel(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return 'Paste plain text, [mm:ss.xx] LRC, or <mm:ss.xx> word-synced LRC';
    }
    if (trimmed.contains('<tt') ||
        (trimmed.contains('<p') && trimmed.contains('begin='))) {
      return 'Word-synced TTML detected';
    }
    final hasLineTags = RegExp(r'\[\d{1,2}:\d{2}(?:[.:]\d{1,3})?\]')
        .hasMatch(trimmed);
    final hasWordTags = RegExp(r'<\d{1,2}:\d{2}(?:[.:]\d{1,3})?>')
        .hasMatch(trimmed);
    if (hasLineTags && hasWordTags) {
      return 'Enhanced word-by-word synced LRC detected';
    }
    if (hasLineTags) {
      return 'Line-synced LRC detected';
    }
    return 'Plain text lyrics';
  }

  void insertTimestamp({required bool wordTag}) {
    if (controller.currentTrack?.id != target.id) return;
    final stamp = wordTag
        ? LyricsService.formatWordTimestamp(controller.position)
        : '${LyricsService.formatLrcTimestamp(controller.position)} ';
    final value = textCtrl.value;
    final sel = value.selection;
    if (!sel.isValid) {
      final prefix =
          !wordTag && value.text.isNotEmpty && !value.text.endsWith('\n')
          ? '\n'
          : '';
      final next = '${value.text}$prefix$stamp';
      textCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      return;
    }
    final start = sel.start;
    final end = sel.end;
    final next = value.text.replaceRange(start, end, stamp);
    textCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + stamp.length),
    );
  }

  bool saving = false;
  String? saveError;
  ModalRoute<void>? sheetRoute;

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
      sheetRoute ??= ModalRoute.of<void>(ctx);
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          final canUsePlaybackTime = ctx.select(
            (MusicController music) => music.currentTrack?.id == target.id,
          );
          final maxEditorHeight = (MediaQuery.sizeOf(ctx).height * 0.42).clamp(
            180.0,
            360.0,
          );
          return BottomSheetSafeArea(
            extraBottom: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Edit Lyrics',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${target.title} · ${target.displayArtists}',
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
                        IconButton(
                          onPressed: saving ? null : () => Navigator.pop(ctx),
                          icon: Icon(Icons.close_rounded, color: p.iconIdle),
                          tooltip: 'Close',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: saving
                              ? null
                              : () async {
                                  final data = await Clipboard.getData(
                                    Clipboard.kTextPlain,
                                  );
                                  if (!ctx.mounted) return;
                                  final pasted = data?.text;
                                  if (pasted != null &&
                                      pasted.trim().isNotEmpty) {
                                    textCtrl.text = pasted;
                                    setSheetState(() {});
                                  } else if (context.mounted) {
                                    showCleanToast(
                                      context,
                                      'Clipboard is empty',
                                    );
                                  }
                                },
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text(
                            'Paste',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: saving || !canUsePlaybackTime
                              ? null
                              : () {
                                  insertTimestamp(wordTag: false);
                                  setSheetState(() {});
                                },
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text(
                            '+ Line time',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: saving || !canUsePlaybackTime
                              ? null
                              : () {
                                  insertTimestamp(wordTag: true);
                                  setSheetState(() {});
                                },
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text(
                            '+ Word time',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        if (textCtrl.text.isNotEmpty)
                          TextButton(
                            onPressed: saving
                                ? null
                                : () {
                                    textCtrl.clear();
                                    setSheetState(() {});
                                  },
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 34),
                            ),
                            child: const Text(
                              'Clear',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        if (hasCustom)
                          TextButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    if (!await confirmRemoval(
                                          ctx,
                                          "Reset lyrics?",
                                          "Remove your custom lyrics for this track and return to automatic lyrics?",
                                          "Reset",
                                        ) ||
                                        !ctx.mounted)
                                      return;
                                    setSheetState(() => saving = true);
                                    final error = await controller
                                        .clearCustomLyrics(target);
                                    if (!ctx.mounted) return;
                                    if (error != null) {
                                      setSheetState(() {
                                        saving = false;
                                        saveError = error;
                                      });
                                      return;
                                    }
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        'Restored automatic lyrics',
                                      );
                                    }
                                  },
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 34),
                            ),
                            child: const Text(
                              'Reset to auto',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: maxEditorHeight,
                      child: TextField(
                        controller: textCtrl,
                        readOnly: saving,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        textAlignVertical: TextAlignVertical.top,
                        keyboardType: TextInputType.multiline,
                        onChanged: (_) => setSheetState(() {}),
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: p.textPrimary,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Paste or type lyrics here...\n\nTip: Use [00:12.50] at the start of lines for synced lyrics.',
                          alignLabelWithHint: true,
                          contentPadding: EdgeInsets.all(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      detectFormatLabel(textCtrl.text),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: p.textMuted,
                      ),
                    ),
                    if (saveError != null) ...[
                      const SizedBox(height: 8),
                      Text(saveError!, style: TextStyle(color: p.textBody)),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: saving ? null : () => Navigator.pop(ctx),
                            child: const Text('Cancel'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    setSheetState(() {
                                      saving = true;
                                      saveError = null;
                                    });
                                    final result = await controller
                                        .saveCustomLyrics(target, textCtrl.text)
                                        .catchError(
                                          (Object _) => (
                                            saved: false,
                                            wroteFile: false,
                                            error: 'Could not finish saving the lyrics.',
                                          ),
                                        );
                                    if (!ctx.mounted) return;
                                    if (result.error != null) {
                                      setSheetState(() {
                                        saving = false;
                                        saveError = result.saved
                                            ? 'Saved in the app only. ${result.error}'
                                            : result.error;
                                      });
                                      return;
                                    }
                                    Navigator.pop(ctx);
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        !result.saved
                                            ? 'Custom lyrics cleared'
                                            : 'Lyrics saved to audio file',
                                      );
                                    }
                                  },
                            child: SaveButtonLabel(
                              saving: saving,
                              label: 'Save lyrics',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );

  await sheetRoute?.completed;
  textCtrl.dispose();
}
