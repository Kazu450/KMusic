import 'release_type.dart';

import 'package:path/path.dart' as p;

/// Supported audio file extensions for local scanning and importing.
const List<String> kSupportedAudioExtensions = [
  'flac',
  'mp3',
  'wav',
  'm4a',
  'aac',
  'ogg',
  'opus',
  'alac',
  'aiff',
  'wma',
];

enum LibrarySortField {
  title('Title'),
  artist('Artist'),
  album('Album'),
  dateAdded('Date added'),
  format('Format'),
  duration('Duration'),
  custom('Custom');

  const LibrarySortField(this.label);
  final String label;
}

enum CollectionViewMode { list, grid }

enum CollectionSortField {
  recents('Recents'),
  recentlyAdded('Recently added'),
  alphabetical('Alphabetical'),
  mostTracks('Most tracks'),
  artist('Artist'),
  custom('Custom');

  const CollectionSortField(this.label);
  final String label;
}

class AudioTrack {
  const AudioTrack({
    required this.id,
    required this.filePath,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.format,
    required this.fileSizeBytes,
    required this.folderPath,
    required this.dateAdded,
    this.trackNumber,
    this.trackTotal,
    this.year,
    this.genre,
    this.releaseType,
    this.performers = const [],
    this.embeddedArtistCredit,
    this.embeddedArtistIds = const {},
    this.localArtistId,
    this.bitrateKbps,
    this.sampleRateHz,
    this.artworkPath,
  });

  final String id;
  final String filePath;
  final String title;
  final String artist;
  final String album;
  final int? trackNumber;
  final int? trackTotal;
  final int? year;
  final String? genre;
  final String? releaseType;
  final List<String> performers;
  final String? embeddedArtistCredit;
  final Map<String, String> embeddedArtistIds;
  final String? localArtistId;
  final int durationMs;
  final String format;
  final int? bitrateKbps;
  final int? sampleRateHz;
  final int fileSizeBytes;
  final String folderPath;
  final DateTime dateAdded;
  final String? artworkPath;

  /// Parses raw embedded genre tags (which may contain `;`, `/`, `,`, `|`, or
  /// numeric ID3v1 codes like `(13)` / `13`) into clean deduplicated labels.
  List<String> get parsedGenres {
    final raw = genre;
    if (raw == null || raw.trim().isEmpty) return const [];
    final seen = <String>{};
    final result = <String>[];
    for (final part in raw.split(RegExp(r'[;/,|]'))) {
      final cleaned = part.trim().replaceAll(RegExp(r'^\(\d+\)\s*'), '').trim();
      if (cleaned.isEmpty) continue;
      if (RegExp(r'^\d+$').hasMatch(cleaned)) continue;
      final lower = cleaned.toLowerCase();
      if (seen.add(lower)) {
        result.add(cleaned);
      }
    }
    return result;
  }

  /// Extracts featured/guest artist names from `performers` tags and
  /// `(feat. ...)`, `(ft. ...)`, `(with ...)`, or trailing `feat. ...` in `title`.
  List<String> get featuredArtists {
    final seen = <String>{artist.trim().toLowerCase()};
    final result = <String>[];

    void addRaw(String raw) {
      final normalized = raw.replaceAll(
        RegExp(r'\s+(?:feat\.?|ft\.?|featuring|with)\s+', caseSensitive: false),
        ', ',
      );
      for (final part in _splitCollaborators(normalized)) {
        final clean = part.trim();
        if (clean.isEmpty) continue;
        final lower = clean.toLowerCase();
        if (seen.add(lower)) {
          result.add(clean);
        }
      }
    }

    for (final performer in performers) {
      addRaw(performer);
    }

    for (final guests in _titleFeaturedArtists(title)) {
      addRaw(guests);
    }

    return result;
  }

  /// Extracts ONLY primary artists from a raw `artist` tag, stripping any
  /// `feat.` / `ft.` / `featuring` / `with` guest clauses so featured guests
  /// are never promoted into primary album/collab artists.
  static List<String> extractPrimaryArtists(String rawArtist) {
    final trimmed = rawArtist.trim();
    if (trimmed.isEmpty) return const [];
    // Remove bracketed `(feat. ...)` / `[ft. ...]` and trailing `feat. ...`.
    var primaryOnly = trimmed
        .replaceAll(_bracketedFeatureCredit, '')
        .replaceAll(_trailingFeatureCredit, '')
        .trim();
    if (primaryOnly.isEmpty) primaryOnly = trimmed;

    final seen = <String>{};
    final out = <String>[];
    for (final part in _splitCollaborators(primaryOnly)) {
      final clean = part.trim();
      if (clean.isEmpty || clean.toLowerCase() == 'unknown artist') continue;
      if (seen.add(clean.toLowerCase())) {
        out.add(clean);
      }
    }
    return out;
  }

  /// Extracts all credited artists (primary collaborators + featured artists)
  /// from raw metadata strings, deduplicated case-insensitively.
  static List<String> extractAllArtists({
    required String artist,
    required String title,
    List<String> performers = const [],
  }) {
    final seen = <String>{};
    final result = <String>[];

    void addName(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (seen.add(lower)) {
        result.add(clean);
      }
    }

    void addRaw(String raw) {
      final normalized = raw.replaceAll(
        RegExp(r'\s+(?:feat\.?|ft\.?|featuring|with)\s+', caseSensitive: false),
        ', ',
      );
      for (final part in _splitCollaborators(normalized)) {
        addName(part);
      }
    }

    final primaryNormalized = artist.replaceAll(
      RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s+', caseSensitive: false),
      ', ',
    );
    for (final part in _splitCollaborators(primaryNormalized)) {
      addName(part);
    }

    for (final performer in performers) {
      addRaw(performer);
    }

    for (final guests in _titleFeaturedArtists(title)) {
      addRaw(guests);
    }

    if (result.isEmpty && artist.trim().isNotEmpty) {
      result.add(artist.trim());
    }
    return result;
  }

  /// All credited artists for display and navigation: primary `artist`(s) plus
  /// any extracted `featuredArtists`, deduplicated case-insensitively.
  List<String> get allArtists =>
      extractAllArtists(artist: artist, title: title, performers: performers);

  static String normalizeArtistName(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static String legacyArtistId(String name) =>
      'name:${normalizeArtistName(name)}';

  static bool isLegacyArtistId(String id) => id.startsWith('name:');

  String artistIdFor(String name) {
    final normalized = normalizeArtistName(name);
    if (localArtistId != null && normalized == normalizeArtistName(artist)) {
      return localArtistId!;
    }
    for (final entry in embeddedArtistIds.entries) {
      if (normalizeArtistName(entry.key) == normalized) return entry.value;
    }
    return legacyArtistId(name);
  }

  String get primaryArtistId => artistIdFor(artist);

  Iterable<({String id, String name})> get artistCredits sync* {
    final names = <String>{
      ...allArtists,
      ...embeddedArtistIds.keys,
      if (localArtistId != null) artist,
    };
    if (embeddedArtistIds.containsKey(artist) || localArtistId != null) {
      final parts = extractAllArtists(artist: artist, title: '');
      names.removeWhere(
        (name) =>
            name != artist &&
            parts.contains(name) &&
            !embeddedArtistIds.containsKey(name),
      );
    }
    final emitted = <String>{};
    for (final name in names) {
      if (name.trim().isEmpty) continue;
      final id = artistIdFor(name);
      if (emitted.add(id)) yield (id: id, name: name);
    }
  }

  /// Comma-separated primary and featured artists without album name.
  String get displayArtists {
    final list = allArtists;
    return list.isEmpty ? artist : list.join(', ');
  }

  /// The file's artist tag, independent of the library's parsed artist list.
  String get nowPlayingArtistCredit => embeddedArtistCredit ?? artist;

  static int compareRecentlyAdded(AudioTrack a, AudioTrack b) {
    final byDate = b.dateAdded.compareTo(a.dateAdded);
    return byDate != 0 ? byDate : a.filePath.compareTo(b.filePath);
  }

  static final _collaboratorSeparator = RegExp(
    r'\s*(?:;|/|&|\+|×|\bx\b|\bvs\.?\b|,(?!\s*(?:the|jr\.?|sr\.?|ii|iii)\b))\s*',
    caseSensitive: false,
  );
  static final _bracketedFeatureCredit = RegExp(
    r'[\(\[]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^\)\]]+)[\)\]]',
    caseSensitive: false,
  );
  static final _trailingFeatureCredit = RegExp(
    r'(?:^|\s|[-–—]\s*)(?:feat\.?|ft\.?|featuring)\s+([^\(\[\)\]]+)$',
    caseSensitive: false,
  );

  static Iterable<String> _titleFeaturedArtists(String title) sync* {
    for (final match in _bracketedFeatureCredit.allMatches(title)) {
      yield match.group(1)!;
    }
    final trailing = _trailingFeatureCredit.firstMatch(title);
    if (trailing != null) yield trailing.group(1)!;
  }

  static List<String> _splitCollaborators(String raw) {
    return raw
        .split(_collaboratorSeparator)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  String get folderName {
    final name = p.basename(folderPath);
    return name.isEmpty ? folderPath : name;
  }

  String get formattedDuration {
    if (durationMs <= 0) return '--:--';
    final totalSeconds = (durationMs / 1000).floor();
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }

  String get formattedSampleRate {
    final hz = sampleRateHz;
    if (hz == null || hz <= 0) return '';
    final khz = hz / 1000.0;
    if (khz == khz.roundToDouble()) {
      return '${khz.toInt()} kHz';
    }
    return '${khz.toStringAsFixed(1)} kHz';
  }

  String get formattedBitrate {
    final kbps = bitrateKbps;
    if (kbps == null || kbps <= 0) return '';
    return '$kbps kbps';
  }

  /// Unboxed monochrome technical spec string, e.g. `FLAC · 48 kHz · 1024 kbps`.
  String get formattedSpecLine {
    final parts = <String>[format.toUpperCase()];
    final sr = formattedSampleRate;
    if (sr.isNotEmpty) parts.add(sr);
    final br = formattedBitrate;
    if (br.isNotEmpty) parts.add(br);
    return parts.join(' · ');
  }

  String get formattedFileSize {
    if (fileSizeBytes <= 0) return '0 B';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (fileSizeBytes >= gb) {
      return '${(fileSizeBytes / gb).toStringAsFixed(2)} GB';
    }
    if (fileSizeBytes >= mb) {
      return '${(fileSizeBytes / mb).toStringAsFixed(1)} MB';
    }
    if (fileSizeBytes >= kb) {
      return '${(fileSizeBytes / kb).toStringAsFixed(0)} KB';
    }
    return '$fileSizeBytes B';
  }

  AudioTrack copyWith({
    String? id,
    String? filePath,
    String? title,
    String? artist,
    String? album,
    int? trackNumber,
    bool clearTrackNumber = false,
    int? trackTotal,
    int? year,
    bool clearYear = false,
    String? genre,
    bool clearGenre = false,
    String? releaseType,
    bool clearReleaseType = false,
    List<String>? performers,
    bool clearEmbeddedArtistCredit = false,
    int? durationMs,
    String? format,
    int? bitrateKbps,
    int? sampleRateHz,
    int? fileSizeBytes,
    String? folderPath,
    DateTime? dateAdded,
    String? artworkPath,
    bool clearArtwork = false,
    Map<String, String>? embeddedArtistIds,
    String? localArtistId,
    bool clearLocalArtistId = false,
  }) {
    return AudioTrack(
      id: id ?? this.id,
      filePath: filePath ?? this.filePath,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      trackNumber: clearTrackNumber ? null : (trackNumber ?? this.trackNumber),
      trackTotal: trackTotal ?? this.trackTotal,
      year: clearYear ? null : (year ?? this.year),
      genre: clearGenre ? null : (genre ?? this.genre),
      releaseType: clearReleaseType ? null : (releaseType ?? this.releaseType),
      performers: performers ?? this.performers,
      embeddedArtistCredit: clearEmbeddedArtistCredit
          ? null
          : (artist == null || artist == this.artist
                ? embeddedArtistCredit
                : null),
      embeddedArtistIds: embeddedArtistIds ?? this.embeddedArtistIds,
      localArtistId: clearLocalArtistId
          ? null
          : localArtistId ?? this.localArtistId,
      durationMs: durationMs ?? this.durationMs,
      format: format ?? this.format,
      bitrateKbps: bitrateKbps ?? this.bitrateKbps,
      sampleRateHz: sampleRateHz ?? this.sampleRateHz,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      folderPath: folderPath ?? this.folderPath,
      dateAdded: dateAdded ?? this.dateAdded,
      artworkPath: clearArtwork ? null : (artworkPath ?? this.artworkPath),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'filePath': filePath,
      'title': title,
      'artist': artist,
      if (embeddedArtistCredit != null)
        'embeddedArtistCredit': embeddedArtistCredit,
      if (embeddedArtistIds.isNotEmpty) 'embeddedArtistIds': embeddedArtistIds,
      if (localArtistId != null) 'localArtistId': localArtistId,
      'album': album,
      'trackNumber': trackNumber,
      'trackTotal': trackTotal,
      if (year != null) 'year': year,
      'genre': genre,
      if (releaseType != null) 'releaseType': releaseType,
      'performers': performers,
      'durationMs': durationMs,
      'format': format,
      'bitrateKbps': bitrateKbps,
      'sampleRateHz': sampleRateHz,
      'fileSizeBytes': fileSizeBytes,
      'folderPath': folderPath,
      'dateAdded': dateAdded.toIso8601String(),
      'artworkPath': artworkPath,
    };
  }

  factory AudioTrack.fromJson(Map<String, dynamic> json) {
    final rawPerformers = json['performers'] as List<dynamic>? ?? const [];
    return AudioTrack(
      id: json['id'] as String,
      filePath: json['filePath'] as String,
      title: json['title'] as String? ?? 'Unknown Title',
      artist: json['artist'] as String? ?? 'Unknown Artist',
      embeddedArtistCredit: json['embeddedArtistCredit'] as String?,
      embeddedArtistIds:
          (json['embeddedArtistIds'] as Map<String, dynamic>?)
              ?.cast<String, String>() ??
          const {},
      localArtistId: json['localArtistId'] as String?,
      album: json['album'] as String? ?? 'Unknown Album',
      trackNumber: json['trackNumber'] as int?,
      trackTotal: json['trackTotal'] as int?,
      year: (json['year'] as num?)?.toInt(),
      genre: json['genre'] as String?,
      releaseType: json['releaseType'] as String?,
      performers: rawPerformers
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      durationMs: json['durationMs'] as int? ?? 0,
      format: json['format'] as String? ?? 'AUDIO',
      bitrateKbps: json['bitrateKbps'] as int?,
      sampleRateHz: json['sampleRateHz'] as int?,
      fileSizeBytes: json['fileSizeBytes'] as int? ?? 0,
      folderPath: json['folderPath'] as String? ?? '',
      dateAdded:
          DateTime.tryParse(json['dateAdded'] as String? ?? '') ??
          DateTime.now(),
      artworkPath: json['artworkPath'] as String?,
    );
  }
}

class AlbumGroup {
  const AlbumGroup({
    required this.name,
    required this.artist,
    required this.tracks,
    this.artworkPath,
    this.genre,
    this.detectedReleaseType,
    this.customReleaseType,
    this.customReleaseYear,
    this.detectedTrackCount,
    this.releaseDate,
  });

  final String name;
  final String artist;
  final List<AudioTrack> tracks;
  final String? artworkPath;
  final String? genre;
  final String? detectedReleaseType;
  final String? customReleaseType;
  final int? customReleaseYear;
  final int? detectedTrackCount;
  final DateTime? releaseDate;

  String get primaryArtistId =>
      tracks
          .where(
            (track) =>
                AudioTrack.normalizeArtistName(track.artist) ==
                AudioTrack.normalizeArtistName(artist),
          )
          .firstOrNull
          ?.primaryArtistId ??
      AudioTrack.legacyArtistId(artist);

  String get identityKey {
    final id = primaryArtistId;
    final key = AudioTrack.isLegacyArtistId(id)
        ? AudioTrack.normalizeArtistName(artist)
        : id;
    return '${name.trim().toLowerCase()}::$key';
  }

  Set<String> get artistIds {
    final targetNames = albumArtists
        .map(AudioTrack.normalizeArtistName)
        .toSet();
    final primaryName = AudioTrack.normalizeArtistName(artist);
    final ids = <String>{};
    for (final track in tracks) {
      if (AudioTrack.normalizeArtistName(track.artist) == primaryName) {
        ids.add(track.primaryArtistId);
      }
      for (final credit in track.artistCredits) {
        if (targetNames.contains(AudioTrack.normalizeArtistName(credit.name))) {
          ids.add(credit.id);
        }
      }
    }
    if (ids.isEmpty) {
      ids.add(primaryArtistId);
    }
    return ids;
  }

  int? get _embeddedTrackYear {
    final counts = <int, int>{};
    for (final t in tracks) {
      final y = t.year;
      if (y != null && y >= 1900 && y <= 2100) {
        counts[y] = (counts[y] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return null;
    return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  /// Resolves the album's release date with user & file-embedded tags always
  /// taking priority over online auto-scan results so clearing app data or
  /// running auto-scan never overwrites what is saved in the audio files:
  /// 1. Manual override (`customReleaseYear`)
  /// 2. Embedded `year` tag from the audio files (`_embeddedTrackYear`)
  /// 3. Online auto-scan (`releaseDate`) only when the files have no year tag.
  DateTime? get effectiveReleaseDate {
    final manual = customReleaseYear;
    if (manual != null && manual >= 1900 && manual <= 2100) {
      return DateTime(manual);
    }
    final embedded = _embeddedTrackYear;
    if (embedded != null) return DateTime(embedded);
    if (releaseDate != null) return releaseDate;
    return null;
  }

  int? get releaseYear => effectiveReleaseDate?.year;

  /// All credited primary & collaborating artists for this album.
  /// - Excludes featured guests (`feat.` / `ft.` / `with`) so guest artists
  ///   are never promoted to album artists.
  /// - Preserves comma-bearing artist names like `Tyler, The Creator`.
  /// - On multi-track collab albums, includes every primary artist appearing
  ///   on at least 40% of the album's tracks (handling 50/50 split albums and
  ///   collab albums with solo tracks cleanly).
  List<String> get albumArtists {
    final seen = <String>{};
    final out = <String>[];

    void addUnique(String raw) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty || cleaned.toLowerCase() == 'unknown artist') return;
      if (seen.add(cleaned.toLowerCase())) {
        out.add(cleaned);
      }
    }

    if (tracks.length <= 1) {
      final source = tracks.isNotEmpty ? tracks.first.artist : artist;
      for (final name in AudioTrack.extractPrimaryArtists(source)) {
        addUnique(name);
      }
      if (out.isEmpty) return [artist];
      return out;
    }

    // Count primary artist appearances across all tracks in the album
    // (ignoring featured guests).
    final counts = <String, int>{};
    final display = <String, String>{};
    final firstOrder = <String, int>{};
    var orderIdx = 0;

    for (final t in tracks) {
      final perTrack = <String>{};
      for (final name in AudioTrack.extractPrimaryArtists(t.artist)) {
        final lower = name.toLowerCase();
        if (perTrack.add(lower)) {
          counts[lower] = (counts[lower] ?? 0) + 1;
          display.putIfAbsent(lower, () => name);
          firstOrder.putIfAbsent(lower, () => orderIdx++);
        }
      }
    }

    // Start with the canonical album artist's primary credits (in order).
    for (final name in AudioTrack.extractPrimaryArtists(artist)) {
      final lower = name.toLowerCase();
      // Only keep a canonical artist if it's actually primary on at least
      // 40% of tracks (or if no artist meets 40%, keep it as fallback).
      if ((counts[lower] ?? 0) * 5 >= tracks.length * 2) {
        addUnique(name);
      }
    }

    // Add any other primary collaborating artist appearing on >= 40% of
    // tracks (and at least 2 tracks on 4+ track albums so a 1-track skit
    // never pollutes a solo album).
    final minTracks = tracks.length >= 4
        ? (tracks.length * 0.4).ceil().clamp(2, tracks.length)
        : (tracks.length * 0.4).ceil().clamp(1, tracks.length);
    final qualified = counts.entries
        .where((e) => e.value >= minTracks)
        .toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return (firstOrder[a.key] ?? 0).compareTo(firstOrder[b.key] ?? 0);
      });

    for (final entry in qualified) {
      addUnique(display[entry.key]!);
    }

    if (out.isEmpty) {
      for (final name in AudioTrack.extractPrimaryArtists(artist)) {
        addUnique(name);
      }
    }
    if (out.isEmpty) return [artist];
    return out;
  }

  String get displayArtist => albumArtists.join(', ');

  /// Classifies the release using:
  /// 1. User's manual override (`customReleaseType`), if set.
  /// 2. Explicit title markers (`- Single`, `(EP)`, etc.).
  /// 3. Verified special release types, such as Live or Compilation.
  /// 4. Local track count sanity guard (a 7+ track
  ///    release without an explicit EP marker is always an Album).
  /// 5. Verified catalog scan metadata (`detectedReleaseType`).
  /// 6. Embedded `trackTotal` / `trackNumber` / local track count fallback.
  String get releaseType {
    final manual = customReleaseType?.trim();
    if (manual != null && manual.isNotEmpty) {
      if (manual.toLowerCase() == 'mixtape' ||
          manual.toLowerCase() == 'mixtape/street') {
        return 'Album';
      }
      return manual;
    }

    final lower = name.trim().toLowerCase();
    if (lower.contains('(single)') ||
        lower.contains('[single]') ||
        lower.endsWith(' - single')) {
      return 'Single';
    }
    if (lower.contains('(ep)') ||
        lower.contains('[ep]') ||
        lower.endsWith(' - ep')) {
      return 'EP';
    }

    var maxTotal = 0;
    for (final t in tracks) {
      final total = t.trackTotal;
      if (total != null && total > maxTotal) {
        maxTotal = total;
      }
    }
    final localCount = tracks.length;

    // Never let a mismatched online scan downgrade an album with 7+ local
    // tracks into an EP or Single (unless the user sets customReleaseType).
    final detected = detectedReleaseType?.trim();
    if (specialReleaseTypes.containsValue(detected)) return detected!;

    if (localCount >= 7) {
      return 'Album';
    }

    if (detected != null && detected.isNotEmpty) {
      if (detected.toLowerCase() == 'mixtape' ||
          detected.toLowerCase() == 'mixtape/street') {
        return 'Album';
      }
      if (detected == 'Single' && localCount >= 4) {
        return 'Album';
      }
      return detected;
    }

    if (maxTotal == 1 || (maxTotal >= 2 && maxTotal <= 3)) {
      return 'Single';
    }
    if (maxTotal >= 4 && maxTotal <= 6) {
      return 'EP';
    }
    if (maxTotal >= 7) {
      return 'Album';
    }

    final hasHigherTrackNumber = tracks.any(
      (t) => t.trackNumber != null && t.trackNumber! > 1,
    );
    if (hasHigherTrackNumber) {
      return 'Album';
    }

    return localCount == 1 ? 'Single' : 'Album';
  }

  bool get isSingle => releaseType == 'Single';

  /// Returns the resolved album genre (passed-in or most frequent embedded genre).
  String? get effectiveGenre {
    final direct = genre?.trim();
    if (direct != null && direct.isNotEmpty) {
      return direct;
    }
    final counts = <String, int>{};
    final display = <String, String>{};
    for (final t in tracks) {
      for (final g in t.parsedGenres) {
        final key = g.toLowerCase();
        counts[key] = (counts[key] ?? 0) + 1;
        display.putIfAbsent(key, () => g);
      }
    }
    if (counts.isEmpty) return null;
    final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
    return display[top.key];
  }

  String get trackCountLabel =>
      tracks.length == 1 ? '1 track' : '${tracks.length} tracks';
}

class ArtistGroup {
  const ArtistGroup({
    required this.name,
    required this.tracks,
    required this.albumCount,
    this.identityId,
    this.artworkPath,
    this.genres = const [],
  });

  final String name;
  final String? identityId;
  final List<AudioTrack> tracks;
  final int albumCount;
  final String? artworkPath;
  final List<String> genres;

  String get id => identityId ?? AudioTrack.legacyArtistId(name);
  String get genreSummary => genres.take(2).join(' · ');
}

class FolderGroup {
  const FolderGroup({
    required this.path,
    required this.name,
    required this.tracks,
  });

  final String path;
  final String name;
  final List<AudioTrack> tracks;

  String get formatSummary {
    final formats = tracks.map((t) => t.format.toUpperCase()).toSet().toList()
      ..sort();
    return formats.take(3).join(' · ');
  }
}
