import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'clean_bottom_sheet.dart';
import 'clean_toast.dart';

class AlbumMetadataEditResult {
  const AlbumMetadataEditResult({
    required this.album,
    required this.artist,
    this.artworkPath,
    this.customReleaseType,
  });

  final String album;
  final String artist;
  final String? artworkPath;
  final String? customReleaseType;
}

class ArtistMetadataEditResult {
  const ArtistMetadataEditResult({
    required this.artist,
    required this.artistId,
    this.genre,
    this.artworkPath,
    this.clearedPhoto = false,
  });

  final String artist;
  final String artistId;
  final String? genre;
  final String? artworkPath;
  final bool clearedPhoto;
}

Future<AlbumMetadataEditResult?> showEditAlbumMetadataSheet(
  BuildContext context, {
  required String albumName,
  required String artistName,
  required String artistId,
  required Set<String> trackIds,
  String? currentArtworkPath,
  String? currentReleaseType,
  int? currentReleaseYear,
}) {
  final p = context.palette;
  final controller = context.read<MusicController>();
  final albumController = TextEditingController(text: albumName);
  final artistController = TextEditingController(text: artistName);
  final existingCustomYear =
      controller.customAlbumReleaseYearFor(albumName, artistName, artistId: artistId);
  final yearController = TextEditingController(
    text: (existingCustomYear ?? currentReleaseYear)?.toString() ?? '',
  );
  String? pickedArtwork = currentArtworkPath;
  // null means Auto (detected automatically), or one of 'Album', 'EP', 'Single'.
  final existingReleaseType =
      controller.customAlbumReleaseTypeFor(albumName, artistName, artistId: artistId);
  String? selectedReleaseType = existingReleaseType;
  bool saving = false;
  String? saveError;

  return showModalBottomSheet<AlbumMetadataEditResult>(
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
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          return BottomSheetSafeArea(
            extraBottom: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Edit Album Metadata',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        ArtworkBox(
                          artworkPath: pickedArtwork,
                          size: 72,
                          radius: KazuPalette.radiusControl,
                          iconSize: 28,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    final nextArt =
                                        await controller.pickCoverImageFile();
                                    if (nextArt != null && ctx.mounted) {
                                      setSheetState(
                                        () => pickedArtwork = nextArt,
                                      );
                                    }
                                  },
                            child: const Text('Change cover image'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Album title',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: albumController,
                      decoration: const InputDecoration(
                        hintText: 'Album title',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Artist',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: artistController,
                      decoration: const InputDecoration(
                        hintText: 'Artist name',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Release type',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final option in const <(String, String?)>[
                          ('Auto', null),
                          ('Album', 'Album'),
                          ('EP', 'EP'),
                          ('Single', 'Single'),
                        ]) ...[
                          if (option.$1 != 'Auto') const SizedBox(width: 8),
                          Expanded(
                            child: InkWell(
                              onTap: saving
                                  ? null
                                  : () => setSheetState(
                                        () => selectedReleaseType = option.$2,
                                      ),
                              borderRadius: BorderRadius.circular(
                                KazuPalette.radiusCompact,
                              ),
                              child: Container(
                                height: 38,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selectedReleaseType == option.$2
                                      ? p.brandAccent
                                      : p.subtle,
                                  borderRadius: BorderRadius.circular(
                                    KazuPalette.radiusCompact,
                                  ),
                                  border: Border.all(
                                    color: selectedReleaseType == option.$2
                                        ? p.brandAccent
                                        : p.border,
                                    width: 1,
                                  ),
                                ),
                                child: Text(
                                  option.$1,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: selectedReleaseType == option.$2
                                        ? p.onAccent
                                        : p.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (selectedReleaseType == null &&
                        currentReleaseType != null &&
                        currentReleaseType.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Currently detected as $currentReleaseType',
                        style: TextStyle(
                          fontSize: 11,
                          color: p.textMuted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      'Release year',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: yearController,
                      keyboardType: TextInputType.number,
                      maxLength: 4,
                      decoration: const InputDecoration(
                        hintText: 'e.g. 2020 (leave blank for auto)',
                        counterText: '',
                      ),
                    ),
                    if (saveError != null) ...[
                      const SizedBox(height: 8),
                      Text(saveError!, style: TextStyle(color: p.textMuted)),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                saving ? null : () => Navigator.pop(ctx),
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
                                    final nextAlbum =
                                        albumController.text.trim().isEmpty
                                            ? albumName
                                            : albumController.text.trim();
                                    final nextArtist =
                                        artistController.text.trim().isEmpty
                                            ? artistName
                                            : artistController.text.trim();
                                    final rawYear = yearController.text.trim();
                                    final parsedYear = rawYear.isEmpty
                                        ? null
                                        : int.tryParse(rawYear);
                                    final validYear = (parsedYear != null &&
                                            parsedYear >= 1900 &&
                                            parsedYear <= 2100)
                                        ? parsedYear
                                        : null;
                                    final yearChanged =
                                        validYear != currentReleaseYear ||
                                            (rawYear.isEmpty &&
                                                existingCustomYear != null);
                                    final result =
                                        await controller.updateAlbumMetadata(
                                      oldAlbum: albumName,
                                      oldArtist: artistName,
                                      newAlbum: nextAlbum,
                                      newArtist: nextArtist,
                                      targetIds: trackIds,
                                      artistId: artistId,
                                      newArtworkPath:
                                          pickedArtwork != currentArtworkPath
                                              ? pickedArtwork
                                              : null,
                                      updateReleaseType:
                                          selectedReleaseType != existingReleaseType,
                                      customReleaseType: selectedReleaseType,
                                      updateReleaseYear: yearChanged,
                                      customReleaseYear: validYear,
                                    ).catchError((Object _) => (
                                      wroteFile: false,
                                      error: 'Could not finish saving the album.',
                                    ));
                                    if (!result.wroteFile) {
                                      if (ctx.mounted) {
                                        setSheetState(() {
                                          saving = false;
                                          saveError = result.error;
                                        });
                                      }
                                      return;
                                    }
                                    if (ctx.mounted) {
                                      Navigator.pop(
                                        ctx,
                                        AlbumMetadataEditResult(
                                          album: nextAlbum,
                                          artist: nextArtist,
                                          artworkPath: pickedArtwork,
                                          customReleaseType:
                                              selectedReleaseType,
                                        ),
                                      );
                                    }
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        'Album details saved',
                                      );
                                    }
                                  },
                            child: SaveButtonLabel(saving: saving, label: 'Save'),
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
}

Future<ArtistMetadataEditResult?> showEditArtistMetadataSheet(
  BuildContext context, {
  required String artistName,
  required String artistId,
  String? currentArtworkPath,
  bool hasCustomPhoto = false,
  String? currentGenre,
}) {
  final p = context.palette;
  final controller = context.read<MusicController>();
  final artistController = TextEditingController(text: artistName);
  final genreController = TextEditingController(text: currentGenre ?? '');
  String? pickedArtwork = currentArtworkPath;
  bool clearPhoto = false;
  bool saving = false;

  return showModalBottomSheet<ArtistMetadataEditResult>(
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
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          final previewArt = clearPhoto ? null : pickedArtwork;
          final showReset = hasCustomPhoto ||
              (!clearPhoto &&
                  pickedArtwork != null &&
                  pickedArtwork != currentArtworkPath);

          return BottomSheetSafeArea(
            extraBottom: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Edit Artist',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        ArtworkBox(
                          artworkPath: previewArt,
                          size: 72,
                          radius: KazuPalette.radiusControl,
                          iconSize: 28,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              OutlinedButton(
                                onPressed: saving
                                    ? null
                                    : () async {
                                        final nextArt = await controller
                                            .pickCoverImageFile();
                                        if (nextArt != null && ctx.mounted) {
                                          setSheetState(() {
                                            pickedArtwork = nextArt;
                                            clearPhoto = false;
                                          });
                                        }
                                      },
                                child: const Text('Change photo'),
                              ),
                              if (showReset) ...[
                                const SizedBox(height: 4),
                                TextButton(
                                  onPressed: saving
                                      ? null
                                      : () {
                                          setSheetState(() {
                                            clearPhoto = true;
                                            pickedArtwork = null;
                                          });
                                        },
                                  child: const Text('Reset photo'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Artist name',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: artistController,
                      decoration: const InputDecoration(
                        hintText: 'Artist name',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Genre',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: genreController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Pop, J-Pop, R&B (optional)',
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                saving ? null : () => Navigator.pop(ctx),
                            child: const Text('Cancel'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    setSheetState(() => saving = true);
                                    final nextArtist =
                                        artistController.text.trim().isEmpty
                                            ? artistName
                                            : artistController.text.trim();
                                    final nextGenre =
                                        genreController.text.trim();
                                    final String nextArtistId;
                                    try {
                                      nextArtistId = await controller.updateArtistMetadata(
                                        oldArtist: artistName,
                                        newArtist: nextArtist,
                                        artistId: artistId,
                                        newGenre: nextGenre,
                                        newArtworkPath: !clearPhoto &&
                                                pickedArtwork !=
                                                    currentArtworkPath
                                            ? pickedArtwork
                                            : null,
                                        clearCustomPhoto: clearPhoto,
                                      );
                                    } catch (_) {
                                      if (ctx.mounted) {
                                        setSheetState(() => saving = false);
                                        showCleanToast(ctx, 'Could not finish saving the artist.');
                                      }
                                      return;
                                    }
                                    if (ctx.mounted) {
                                      Navigator.pop(
                                        ctx,
                                        ArtistMetadataEditResult(
                                          artist: nextArtist,
                                          artistId: nextArtistId,
                                          genre: nextGenre,
                                          artworkPath: previewArt,
                                          clearedPhoto: clearPhoto,
                                        ),
                                      );
                                    }
                                  },
                            child: SaveButtonLabel(saving: saving, label: 'Save'),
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
}

Future<void> showEditTrackMetadataSheet(
  BuildContext context,
  AudioTrack track,
) {
  final p = context.palette;
  final controller = context.read<MusicController>();
  final titleController = TextEditingController(text: track.title);
  final artistController = TextEditingController(text: track.displayArtists);
  final albumController = TextEditingController(text: track.album);
  final genreController = TextEditingController(text: track.genre ?? '');
  final yearController = TextEditingController(
    text: track.year?.toString() ?? '',
  );
  final numberController = TextEditingController(
    text: track.trackNumber?.toString() ?? '',
  );
  bool saving = false;
  String? inlineNotice;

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
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          return BottomSheetSafeArea(
            extraBottom: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Edit Track Metadata',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Title',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: titleController,
                      decoration: const InputDecoration(hintText: 'Track title'),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Artist',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: artistController,
                      decoration: const InputDecoration(hintText: 'Artist'),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Album',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: albumController,
                                decoration:
                                    const InputDecoration(hintText: 'Album'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Track #',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: numberController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(hintText: '1'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Genre',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: genreController,
                                decoration:
                                    const InputDecoration(hintText: 'Genre'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Year',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: yearController,
                                keyboardType: TextInputType.number,
                                maxLength: 4,
                                decoration: const InputDecoration(
                                  hintText: '2020',
                                  counterText: '',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (inlineNotice != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        inlineNotice!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                saving ? null : () => Navigator.pop(ctx),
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
                                      inlineNotice = null;
                                    });
                                    final numText =
                                        numberController.text.trim();
                                    final yearText = yearController.text.trim();
                                    final parsedYear = yearText.isEmpty
                                        ? null
                                        : int.tryParse(yearText);
                                    final validYear = (parsedYear != null &&
                                            parsedYear >= 1900 &&
                                            parsedYear <= 2100)
                                        ? parsedYear
                                        : null;
                                    final result =
                                        await controller.updateTrackMetadata(
                                      trackId: track.id,
                                      title: titleController.text,
                                      artist: artistController.text,
                                      album: albumController.text,
                                      trackNumber: int.tryParse(numText),
                                      clearTrackNumber: numText.isEmpty,
                                      year: validYear,
                                      clearYear: yearText.isEmpty,
                                      genre: genreController.text,
                                    ).catchError((Object _) => (
                                      wroteFile: false,
                                      needsPermission: false,
                                      error: 'Could not finish saving the song.',
                                    ));
                                    if (!result.wroteFile) {
                                      if (ctx.mounted) {
                                        setSheetState(() {
                                          saving = false;
                                          inlineNotice = result.error;
                                        });
                                      }
                                      return;
                                    }
                                    if (ctx.mounted) {
                                      Navigator.pop(ctx);
                                    }
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        'Song details saved',
                                      );
                                    }
                                  },
                            child: SaveButtonLabel(saving: saving, label: 'Save'),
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
}
