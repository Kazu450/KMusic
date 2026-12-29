import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import 'player_options.dart';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../models/audio_track.dart';
import '../models/lyrics.dart';
import 'embedded_lyrics.dart';
import 'storage_service.dart';

class LyricsService {
  LyricsService(this._storage, {http.Client? client})
    : _client = DownloadClient(_storage.options, client ?? http.Client());

  final StorageService _storage;
  final http.Client _client;

  static const _headers = {'User-Agent': 'KMusic/1.0'};

  static final RegExp _lineTagRegex = RegExp(
    r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _wordTagRegex = RegExp(
    r'<(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?>',
  );
  static final RegExp _offsetRegex = RegExp(
    r'\[offset:\s*([+-]?\d+)\s*\]',
    caseSensitive: false,
  );

  /// Resolution order:
  /// 1. Lyrics the user imported manually
  /// 2. Lyrics embedded in the audio tags
  /// 3. Sidecar files next to the audio (.ttml, .elrc, .lrc)
  /// 4. Word-level TTML (cached, then BetterLyrics online)
  /// 5. Line-level LRC (cached, then LRCLIB online)
  /// 6. Any unsynced text as a last resort
  Future<LyricsDocument?> loadLyricsForTrack(
    AudioTrack track, {
    bool allowOnline = true,
    bool forceRefresh = false,
  }) async => (await _loadLyricsDetailed(
    track,
    allowOnline: allowOnline,
    forceRefresh: forceRefresh,
  )).document;

  /// Fetches lyrics for background auto-download and reports whether at least
  /// one upstream lyrics endpoint responded cleanly (`status < 500 && != 429`)
  /// so transient offline/rate-limit errors are never cached as permanent misses.
  Future<({LyricsDocument? document, bool contacted})>
  downloadLyricsForLibrary(AudioTrack track) =>
      _loadLyricsDetailed(track, allowOnline: true, forceRefresh: false);

  Future<({LyricsDocument? document, bool contacted})> _loadLyricsDetailed(
    AudioTrack track, {
    required bool allowOnline,
    required bool forceRefresh,
  }) async {
    final cacheDir = await _storage.lyricsCacheDir;
    File cacheFile(String name) => File(p.join(cacheDir.path, name));

    // 1. Manual imports always win.
    for (final ext in ['ttml', 'lrc']) {
      final f = cacheFile('${track.id}.user.$ext');
      if (await f.exists()) {
        final raw = await f.readAsString();
        final parsed = ext == 'ttml'
            ? parseTtml(raw, source: 'Imported TTML')
            : parseLrc(raw, source: 'Imported LRC');
        if (parsed != null) return (document: parsed, contacted: true);
      }
    }
    final userTxt = cacheFile('${track.id}.user.txt');
    LyricsDocument? plainFallback;
    if (await userTxt.exists()) {
      final custom = parsePlainText(
        await userTxt.readAsString(),
        source: 'Imported',
      );
      if (custom != null) return (document: custom, contacted: true);
    }

    // Prefer edits embedded in the audio over a sidecar or online copy.
    final embedded = await _readEmbeddedLyrics(track);
    if (embedded != null) {
      final parsed = parseAuto(embedded, source: 'Embedded');
      if (parsed != null) {
        if (parsed.isSynced || !forceRefresh) {
          return (document: parsed, contacted: true);
        }
        plainFallback = parsed;
      }
    }

    // 3. Sidecar files (check both lowercase and uppercase extensions for
    //    case-sensitive Android filesystems).
    final baseNoExt = p.join(
      p.dirname(track.filePath),
      p.basenameWithoutExtension(track.filePath),
    );
    for (final ext in const ['ttml', 'TTML', 'elrc', 'ELRC', 'lrc', 'LRC']) {
      final sidecar = File('$baseNoExt.$ext');
      if (await sidecar.exists()) {
        final raw = await sidecar.readAsString();
        final lower = ext.toLowerCase();
        final parsed = lower == 'ttml'
            ? parseTtml(raw, source: 'Local TTML')
            : parseLrc(raw, source: 'Local ${lower.toUpperCase()}');
        if (parsed != null) return (document: parsed, contacted: true);
      }
    }

    // 4. Already-downloaded cache files — return immediately with zero network
    //    requests unless the user explicitly asked for an online refresh.
    final ttmlCache = cacheFile('${track.id}.ttml');
    final lrcCache = cacheFile('${track.id}.lrc');
    final txtCache = cacheFile('${track.id}.txt');

    Future<LyricsDocument?> readCachedLyrics() async {
      if (await ttmlCache.exists()) {
        final cachedRaw = await ttmlCache.readAsString();
        final parsed = parseTtml(cachedRaw, source: 'BetterLyrics');
        if (parsed != null) {
          _storage.touchDownload(ttmlCache.path);
          return parsed;
        }
      }
      if (await lrcCache.exists()) {
        final parsed = parseLrc(
          await lrcCache.readAsString(),
          source: 'LRCLIB',
        );
        if (parsed != null) {
          _storage.touchDownload(lrcCache.path);
          return parsed;
        }
      }
      if (await txtCache.exists()) {
        final parsed = parsePlainText(
          await txtCache.readAsString(),
          source: 'LRCLIB',
        );
        if (parsed != null) {
          _storage.touchDownload(txtCache.path);
          return parsed;
        }
      }
      return null;
    }

    if (!forceRefresh) {
      final cached = await readCachedLyrics();
      if (cached != null) return (document: cached, contacted: true);
    } else if (allowOnline && _storage.options.online) {
      // Explicit refresh deletes stale cached downloads before fetching fresh
      // lyrics so the replacement is stored cleanly and old formats never win.
      await _deleteIfExists(ttmlCache);
      await _deleteIfExists(lrcCache);
      await _deleteIfExists(txtCache);
    }

    // 5. Online fetch (only when no local/cached lyrics exist, or on explicit
    //    manual refresh). Prefer duration-compatible word-level TTML, then
    //    synced LRCLIB LRC, then mismatched TTML fallback, then plain text.
    LyricsDocument? mismatchedTtmlFallback;
    String? mismatchedTtmlRaw;
    var contacted = false;

    if (allowOnline) {
      final ttmlResult = await _fetchBetterLyricsTtml(track);
      contacted = contacted || ttmlResult.contacted;
      final ttml = ttmlResult.ttml;
      if (ttml != null) {
        final parsed = parseTtml(ttml, source: 'BetterLyrics');
        if (parsed != null) {
          if (isTtmlDurationCompatible(ttml, parsed, track.durationMs)) {
            if (_storage.isCategoryDisabled(MediaCacheCategory.lyrics)) {
              return (document: parsed, contacted: true);
            }
            await _storage.saveDownloadedLyrics(ttmlCache, ttml);
            await _deleteIfExists(lrcCache);
            await _deleteIfExists(txtCache);
            return (document: parsed, contacted: true);
          }
          mismatchedTtmlFallback = parsed;
          mismatchedTtmlRaw = ttml;
        }
      }

      final lrclibResult = await _fetchFromLrclib(
        track,
        cacheDir,
        maxDurationDiffSec: mismatchedTtmlFallback != null ? 3 : null,
      );
      contacted = contacted || lrclibResult.contacted;
      final fetched = lrclibResult.document;
      if (fetched != null) {
        if (fetched.isSynced) {
          if (!_storage.isCategoryDisabled(MediaCacheCategory.lyrics)) {
            await _deleteIfExists(ttmlCache);
            await _deleteIfExists(txtCache);
          }
          return (document: fetched, contacted: true);
        }
        plainFallback ??= fetched;
      }
    }

    // If BetterLyrics had a word-synced TTML for another edit and LRCLIB had
    // no closer duration-matched synced lyrics, use the BetterLyrics TTML.
    if (mismatchedTtmlFallback != null) {
      if (mismatchedTtmlRaw != null) {
        await _storage.saveDownloadedLyrics(ttmlCache, mismatchedTtmlRaw);
        if (!_storage.isCategoryDisabled(MediaCacheCategory.lyrics)) {
          await _deleteIfExists(lrcCache);
          await _deleteIfExists(txtCache);
        }
      }
      return (document: mismatchedTtmlFallback, contacted: true);
    }

    // 6. Fallback to plain lyrics (or keep previously cached lyrics only when
    //    networking was disabled/blocked so offline refresh doesn't blank them).
    if (plainFallback != null) {
      return (document: plainFallback, contacted: true);
    }
    if (forceRefresh && (!allowOnline || !_storage.options.online)) {
      final cached = await readCachedLyrics();
      if (cached != null) return (document: cached, contacted: false);
    }
    return (document: null, contacted: contacted);
  }

  /// Returns all track IDs that already have a cached or user-saved lyrics file
  /// using a single directory listing so library auto-download skips them fast.
  Future<Set<String>> cachedLyricsTrackIds() async {
    final ids = <String>{};
    try {
      final dir = await _storage.lyricsCacheDir;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        const exts = ['.ttml', '.lrc', '.txt'];
        String? matchedExt;
        for (final ext in exts) {
          if (name.endsWith(ext)) {
            matchedExt = ext;
            break;
          }
        }
        if (matchedExt == null) continue;
        var stem = name.substring(0, name.length - matchedExt.length);
        if (stem.endsWith('.user')) {
          stem = stem.substring(0, stem.length - '.user'.length);
        }
        if (stem.isNotEmpty) ids.add(stem);
      }
    } catch (_) {}
    return ids;
  }

  /// Returns true when [track] already has local sidecar or embedded lyrics so
  /// background auto-download can skip it without making network requests.
  Future<bool> hasSidecarOrEmbeddedLyrics(AudioTrack track) async {
    final baseNoExt = p.join(
      p.dirname(track.filePath),
      p.basenameWithoutExtension(track.filePath),
    );
    for (final ext in const ['ttml', 'TTML', 'elrc', 'ELRC', 'lrc', 'LRC']) {
      if (await File('$baseNoExt.$ext').exists()) return true;
    }
    final embedded = await _readEmbeddedLyrics(track);
    return embedded != null && embedded.trim().isNotEmpty;
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        if (p.basename(file.path).contains('.user.')) {
          await file.delete();
        } else {
          await _storage.removeDownload(file);
        }
      }
    } catch (_) {}
  }

  /// Extracts the declared duration from `<body dur="...">` or `<tt dur="...">`.
  static Duration? extractTtmlDuration(String raw) {
    try {
      final doc = XmlDocument.parse(raw);
      for (final tag in const ['body', 'tt']) {
        final el = doc.descendants
            .whereType<XmlElement>()
            .where((e) => e.name.local == tag)
            .firstOrNull;
        final dur = _parseTtmlTime(el != null ? _attr(el, 'dur') : null);
        if (dur != null && dur > Duration.zero) return dur;
      }
    } catch (_) {}
    return null;
  }

  /// Checks whether a TTML lyric document plausibly matches the local audio
  /// file's length, preventing album-vs-radio-edit timing drift.
  static bool isTtmlDurationCompatible(
    String raw,
    LyricsDocument doc,
    int trackDurationMs, {
    int maxDiffSeconds = 6,
  }) {
    if (trackDurationMs <= 0) return true;
    final maxDiffMs = maxDiffSeconds * 1000;
    final declared = extractTtmlDuration(raw);
    if (declared != null) {
      return (declared.inMilliseconds - trackDurationMs).abs() <= maxDiffMs;
    }
    if (doc.lines.isNotEmpty) {
      final lastEndMs = doc.lines.last.end.inMilliseconds;
      if (lastEndMs > trackDurationMs + maxDiffMs) {
        return false;
      }
    }
    return true;
  }

  Future<LyricsDocument?> importLyricsForTrack(AudioTrack track) async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['lrc', 'elrc', 'ttml', 'txt'],
    );
    if (picked == null || picked.path == null) return null;

    final sourceFile = File(picked.path!);
    if (!await sourceFile.exists()) return null;

    final raw = await sourceFile.readAsString();
    final cacheDir = await _storage.lyricsCacheDir;
    final doc = parseAuto(raw, source: 'Imported');
    if (doc == null) return null;

    final ext = p.extension(sourceFile.path).toLowerCase();
    final looksTtml = ext == '.ttml' || raw.contains('<tt');
    final cacheExt = looksTtml ? 'ttml' : (doc.isSynced ? 'lrc' : 'txt');
    await clearCustomLyricsForTrack(track);
    await File(p.join(cacheDir.path, '${track.id}.user.$cacheExt'))
        .writeAsString(raw);
    return doc;
  }

  Future<bool> hasCustomLyricsForTrack(AudioTrack track) async {
    final cacheDir = await _storage.lyricsCacheDir;
    for (final ext in const ['ttml', 'lrc', 'txt']) {
      if (await File(p.join(cacheDir.path, '${track.id}.user.$ext')).exists()) {
        return true;
      }
    }
    return false;
  }

  Future<void> clearCustomLyricsForTrack(AudioTrack track) async {
    final cacheDir = await _storage.lyricsCacheDir;
    for (final ext in const ['ttml', 'lrc', 'txt']) {
      await _deleteIfExists(
        File(p.join(cacheDir.path, '${track.id}.user.$ext')),
      );
    }
  }

  Future<LyricsDocument?> saveCustomLyricsForTrack(
    AudioTrack track,
    String rawText,
  ) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      await clearCustomLyricsForTrack(track);
      return null;
    }
    final doc = parseAuto(trimmed, source: 'Custom');
    if (doc == null) return null;

    final cacheDir = await _storage.lyricsCacheDir;
    await clearCustomLyricsForTrack(track);

    final looksTtml =
        trimmed.contains('<tt') ||
        (trimmed.contains('<p') && trimmed.contains('begin='));
    final cacheExt = looksTtml ? 'ttml' : (doc.isSynced ? 'lrc' : 'txt');
    await File(p.join(cacheDir.path, '${track.id}.user.$cacheExt'))
        .writeAsString(trimmed, flush: true);
    return doc;
  }

  Future<String> loadRawLyricsForEditing(
    AudioTrack track, {
    LyricsDocument? currentDoc,
  }) async {
    final cacheDir = await _storage.lyricsCacheDir;
    File cacheFile(String name) => File(p.join(cacheDir.path, name));

    // 1. User-saved custom lyrics first (preserve exact raw text).
    for (final ext in const ['lrc', 'txt', 'ttml']) {
      final f = cacheFile('${track.id}.user.$ext');
      if (await f.exists()) {
        return f.readAsString();
      }
    }

    final embedded = await _readEmbeddedLyrics(track);
    if (embedded != null) return embedded;

    // Local sidecar lyrics.
    final baseNoExt = p.join(
      p.dirname(track.filePath),
      p.basenameWithoutExtension(track.filePath),
    );
    for (final ext in const ['ttml', 'TTML', 'elrc', 'ELRC', 'lrc', 'LRC']) {
      final sidecar = File('$baseNoExt.$ext');
      if (await sidecar.exists()) {
        return sidecar.readAsString();
      }
    }

    // 3. If the currently loaded lyrics have exact word-by-word timings
    //    (e.g. TTML or enhanced LRC), format them directly as enhanced LRC so
    //    the user sees and edits every word's timestamp.
    if (currentDoc != null &&
        currentDoc.isSynced &&
        currentDoc.hasExactWordTimings &&
        currentDoc.lines.isNotEmpty) {
      return formatDocumentForEditing(currentDoc);
    }

    // 4. Cached .lrc or .txt.
    for (final ext in const ['ttml', 'lrc', 'txt']) {
      final f = cacheFile('${track.id}.$ext');
      if (await f.exists()) {
        return f.readAsString();
      }
    }

    // Format currently displayed lyrics as line-synced LRC or plain text.
    if (currentDoc != null && currentDoc.lines.isNotEmpty) {
      return formatDocumentForEditing(currentDoc);
    }
    return '';
  }

  Future<String?> _readEmbeddedLyrics(AudioTrack track) async {
    try {
      final audioFile = File(track.filePath);
      if (!await audioFile.exists()) return null;
      final text = (await readEmbeddedLyrics(audioFile))?.trim();
      return text != null && text.isNotEmpty ? text : null;
    } catch (_) {
      return null;
    }
  }

  static String _formatClock(Duration d) {
    final totalMs = d.inMilliseconds < 0 ? 0 : d.inMilliseconds;
    final mins = (totalMs ~/ 60000).toString().padLeft(2, '0');
    final secs = ((totalMs % 60000) ~/ 1000).toString().padLeft(2, '0');
    final centis = ((totalMs % 1000) ~/ 10).toString().padLeft(2, '0');
    return '$mins:$secs.$centis';
  }

  static String formatLrcTimestamp(Duration d) => '[${_formatClock(d)}]';

  static String formatWordTimestamp(Duration d) => '<${_formatClock(d)}>';

  static String formatDocumentForEditing(LyricsDocument doc) {
    final buf = StringBuffer();
    for (var i = 0; i < doc.lines.length; i++) {
      final line = doc.lines[i];
      if (doc.isSynced && line.hasExactWordTimings && line.words.isNotEmpty) {
        buf.write('${formatLrcTimestamp(line.start)} ');
        for (final w in line.words) {
          buf.write('${formatWordTimestamp(w.start)}${w.text}');
        }
        if (line.bgWords.isNotEmpty) {
          buf.writeln();
          buf.write('${formatLrcTimestamp(line.bgWords.first.start)} ');
          for (final bw in line.bgWords) {
            buf.write('${formatWordTimestamp(bw.start)}${bw.text}');
          }
        }
      } else if (doc.isSynced) {
        buf.write('${formatLrcTimestamp(line.start)} ${line.text}');
      } else {
        buf.write(line.text);
      }
      if (i < doc.lines.length - 1) buf.writeln();
    }
    return buf.toString();
  }

  /// Removes "(feat. X)", "[Remastered]", " - Live" style noise from titles.
  static String cleanTitle(String title) {
    var t = title
        .replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), '')
        .replaceAll(
          RegExp(
            r'\s+-\s+(feat\.?|ft\.?|with|remaster|live|single|radio|\d{4}).*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (t.isEmpty) t = title.trim();
    return t;
  }

  /// Uses the main artist when the tag lists several ("A; B", "A & B").
  static String primaryArtist(String artist) {
    final first = artist
        .split(
          RegExp(
            r'\s*(?:;|/|,|&|\sx\s|\sfeat\.?\s|\sft\.?\s|\swith\s)\s*',
            caseSensitive: false,
          ),
        )
        .first
        .trim();
    return first.isEmpty ? artist.trim() : first;
  }

  /// Word-level, Apple Music style TTML served by the BetterLyrics API.
  /// Tries several cleaned-up spellings because the service is strict.
  Future<({String? ttml, bool contacted})> _fetchBetterLyricsTtml(
    AudioTrack track,
  ) async {
    final artist = track.artist == 'Unknown Artist' ? '' : track.artist.trim();
    if (artist.isEmpty) return (ttml: null, contacted: false);
    final album = track.album == 'Unknown Album' ? '' : track.album.trim();
    final durValue = track.durationMs > 0
        ? '${(track.durationMs / 1000).round()}'
        : null;
    final albumValue = album.isNotEmpty ? album : null;

    final title = cleanTitle(track.title);
    final mainArtist = primaryArtist(artist);

    final attempts = <Map<String, String>>[
      {'s': title, 'a': mainArtist, 'al': ?albumValue, 'd': ?durValue},
      {'s': title, 'a': mainArtist, 'd': ?durValue},
      {'s': track.title, 'a': artist, 'd': ?durValue},
      {'s': title, 'a': mainArtist},
    ];

    final seen = <String>{};
    var contacted = false;
    for (final params in attempts) {
      final uri = Uri.https('lyrics-api.boidu.dev', '/getLyrics', params);
      if (!seen.add(uri.toString())) continue;
      try {
        final res = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (res.statusCode < 500 && res.statusCode != 429) {
          contacted = true;
        }
        if (res.statusCode == 429) break;
        if (res.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          final ttml = decoded['ttml'];
          if (ttml is String && ttml.trim().isNotEmpty) {
            return (ttml: ttml, contacted: true);
          }
        }
      } catch (_) {
        continue;
      }
    }
    return (ttml: null, contacted: contacted);
  }

  Future<({LyricsDocument? document, bool contacted})> _fetchFromLrclib(
    AudioTrack track,
    Directory cacheDir, {
    int? maxDurationDiffSec,
  }) async {
    final durationSec = track.durationMs > 0
        ? (track.durationMs / 1000).round()
        : null;
    final cleanArtist = track.artist == 'Unknown Artist'
        ? ''
        : track.artist.trim();
    final mainArtist = primaryArtist(cleanArtist);
    final cleanedTitle = cleanTitle(track.title);
    final cleanAlbum = track.album == 'Unknown Album' ? '' : track.album.trim();
    var contacted = false;

    try {
      if (cleanArtist.isNotEmpty) {
        final getAttempts = <Map<String, String>>[
          {
            'track_name': track.title,
            'artist_name': cleanArtist,
            if (cleanAlbum.isNotEmpty) 'album_name': cleanAlbum,
            if (durationSec != null && durationSec > 0)
              'duration': '$durationSec',
          },
          if (cleanedTitle != track.title || mainArtist != cleanArtist)
            {
              'track_name': cleanedTitle,
              'artist_name': mainArtist,
              if (cleanAlbum.isNotEmpty) 'album_name': cleanAlbum,
              if (durationSec != null && durationSec > 0)
                'duration': '$durationSec',
            },
        ];

        for (final queryParams in getAttempts) {
          final res = await _client
              .get(
                Uri.https('lrclib.net', '/api/get', queryParams),
                headers: _headers,
              )
              .timeout(const Duration(seconds: 8));
          if (res.statusCode < 500 && res.statusCode != 429) {
            contacted = true;
          }
          if (res.statusCode == 429) {
            return (document: null, contacted: false);
          }
          if (res.statusCode == 200) {
            final map =
                jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
            final dur = (map['duration'] as num?)?.round();
            final limit = maxDurationDiffSec ?? 6;
            if (durationSec != null &&
                dur != null &&
                (dur - durationSec).abs() > limit) {
              continue;
            }
            final doc = await _handleLrclibJson(map, track.id, cacheDir);
            if (doc != null && (maxDurationDiffSec == null || doc.isSynced)) {
              return (document: doc, contacted: true);
            }
          }
        }
      }

      final query = mainArtist.isNotEmpty
          ? '$cleanedTitle $mainArtist'
          : cleanedTitle;
      final searchRes = await _client
          .get(
            Uri.https('lrclib.net', '/api/search', {'q': query}),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 8));
      if (searchRes.statusCode < 500 && searchRes.statusCode != 429) {
        contacted = true;
      }
      if (searchRes.statusCode == 200) {
        final list =
            jsonDecode(utf8.decode(searchRes.bodyBytes)) as List<dynamic>;
        if (list.isNotEmpty) {
          final best = pickBestLrclibMatch(
            list,
            title: cleanedTitle,
            artist: mainArtist,
            album: cleanAlbum,
            targetDurationSec: durationSec,
            maxDurationDiffSec: maxDurationDiffSec,
          );
          if (best != null) {
            final doc = await _handleLrclibJson(best, track.id, cacheDir);
            return (document: doc, contacted: true);
          }
        }
      }
    } catch (_) {
      return (document: null, contacted: contacted);
    }
    return (document: null, contacted: contacted);
  }

  static String _normMatch(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Map<String, dynamic>? pickBestLrclibMatch(
    List<dynamic> list, {
    required String title,
    required String artist,
    String? album,
    int? targetDurationSec,
    int? maxDurationDiffSec,
  }) {
    final normTitle = _normMatch(cleanTitle(title));
    final normArtist = _normMatch(primaryArtist(artist));
    final normAlbum = album != null && album.isNotEmpty
        ? _normMatch(album)
        : '';

    Map<String, dynamic>? best;
    var bestScore = -100000;

    for (final item in list) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final synced = map['syncedLyrics'] as String?;
      final plain = map['plainLyrics'] as String?;
      final hasSynced = synced != null && synced.trim().isNotEmpty;
      final hasPlain = plain != null && plain.trim().isNotEmpty;
      if (!hasSynced && !hasPlain) continue;

      final dur = (map['duration'] as num?)?.round();
      if (maxDurationDiffSec != null) {
        if (!hasSynced) continue;
        if (targetDurationSec != null &&
            dur != null &&
            (dur - targetDurationSec).abs() > maxDurationDiffSec) {
          continue;
        }
      }

      var score = hasSynced ? 1000 : 100;
      if (targetDurationSec != null && dur != null) {
        final diff = (dur - targetDurationSec).abs();
        if (diff == 0) {
          score += 500;
        } else if (diff <= 1) {
          score += 450;
        } else if (diff <= 2) {
          score += 400;
        } else if (diff <= 3) {
          score += 300;
        } else if (diff <= 5) {
          score += 150;
        } else {
          score -= diff * 25;
        }
      }

      final candTitle = _normMatch(
        cleanTitle(map['trackName'] as String? ?? ''),
      );
      if (normTitle.isNotEmpty && candTitle.isNotEmpty) {
        if (candTitle == normTitle) {
          score += 140;
        } else if (candTitle.contains(normTitle) ||
            normTitle.contains(candTitle)) {
          score += 60;
        }
      }

      final candArtist = _normMatch(
        primaryArtist(map['artistName'] as String? ?? ''),
      );
      if (normArtist.isNotEmpty && candArtist.isNotEmpty) {
        if (candArtist == normArtist) {
          score += 120;
        } else if (candArtist.contains(normArtist) ||
            normArtist.contains(candArtist)) {
          score += 50;
        }
      }

      final candAlbum = _normMatch(map['albumName'] as String? ?? '');
      if (normAlbum.isNotEmpty && candAlbum.isNotEmpty) {
        if (candAlbum == normAlbum) {
          score += 40;
        } else if (candAlbum.contains(normAlbum) ||
            normAlbum.contains(candAlbum)) {
          score += 20;
        }
      }

      if (score > bestScore) {
        bestScore = score;
        best = map;
      }
    }
    return best;
  }

  Future<LyricsDocument?> _handleLrclibJson(
    Map<String, dynamic> map,
    String trackId,
    Directory cacheDir,
  ) async {
    final synced = map['syncedLyrics'] as String?;
    if (synced != null && synced.trim().isNotEmpty) {
      final parsed = parseLrc(synced, source: 'LRCLIB');
      if (parsed != null) {
        await _storage.saveDownloadedLyrics(
          File(p.join(cacheDir.path, '$trackId.lrc')),
          synced,
        );
        return parsed;
      }
    }

    final plain = map['plainLyrics'] as String?;
    if (plain != null && plain.trim().isNotEmpty) {
      final parsed = parsePlainText(plain, source: 'LRCLIB');
      if (parsed != null) {
        await _storage.saveDownloadedLyrics(
          File(p.join(cacheDir.path, '$trackId.txt')),
          plain,
        );
        return parsed;
      }
    }
    return null;
  }

  static LyricsDocument? parseAuto(String raw, {String source = 'Local'}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains('<tt') ||
        (trimmed.contains('<p') && trimmed.contains('begin='))) {
      final ttml = parseTtml(trimmed, source: source);
      if (ttml != null) return ttml;
    }
    if (_lineTagRegex.hasMatch(trimmed)) {
      final lrc = parseLrc(trimmed, source: source);
      if (lrc != null) return lrc;
    }
    return parsePlainText(trimmed, source: source);
  }

  static LyricsDocument? parsePlainText(String raw, {String source = 'Plain'}) {
    final cleanLines = raw
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (cleanLines.isEmpty) return null;

    final lines = cleanLines
        .map(
          (text) => LyricLine(
            start: Duration.zero,
            end: Duration.zero,
            text: text,
            words: [
              LyricWord(text: text, start: Duration.zero, end: Duration.zero),
            ],
            hasExactWordTimings: false,
          ),
        )
        .toList();

    return LyricsDocument(
      lines: lines,
      isSynced: false,
      hasExactWordTimings: false,
      source: source,
      plainText: cleanLines.join('\n'),
    );
  }

  static LyricsDocument? parseLrc(String raw, {String source = 'LRC'}) {
    final normalized = raw.replaceAll('\r\n', '\n');
    int offsetMs = 0;
    final offsetMatch = _offsetRegex.firstMatch(normalized);
    if (offsetMatch != null) {
      offsetMs = int.tryParse(offsetMatch.group(1) ?? '0') ?? 0;
    }

    final entries = <_RawLrcEntry>[];
    var anyWordTags = false;

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trimLeft();
      final matches = <RegExpMatch>[];
      var tagEnd = 0;
      for (final match in _lineTagRegex.allMatches(line)) {
        if (line.substring(tagEnd, match.start).trim().isNotEmpty) break;
        matches.add(match);
        tagEnd = match.end;
      }
      if (matches.isEmpty) continue;

      final afterTags = line.substring(tagEnd).trim();
      final wordMatches = _wordTagRegex.allMatches(afterTags).toList();
      if (wordMatches.isNotEmpty) anyWordTags = true;

      for (final m in matches) {
        entries.add(
          _RawLrcEntry(
            start: _parseLrcTimestamp(m, offsetMs),
            rawContent: afterTags,
            hasWordTags: wordMatches.isNotEmpty,
          ),
        );
      }
    }

    if (entries.isEmpty) return null;
    entries.sort((a, b) => a.start.compareTo(b.start));

    final lines = <LyricLine>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final nextStart = i + 1 < entries.length
          ? entries[i + 1].start
          : entry.start + const Duration(seconds: 4);
      final lineEnd = nextStart > entry.start
          ? nextStart
          : entry.start + const Duration(seconds: 3);

      if (entry.hasWordTags) {
        final words = _parseEnhancedWords(
          entry.rawContent,
          entry.start,
          lineEnd,
          offsetMs,
        );
        lines.add(
          LyricLine(
            start: entry.start,
            end: words.isNotEmpty ? words.last.end : lineEnd,
            text: words.map((w) => w.text).join().trim(),
            words: words,
            hasExactWordTimings: true,
          ),
        );
      } else {
        final split = _splitBackgroundFromText(entry.rawContent.trim());
        if (split.isBgOnly) {
          lines.add(
            LyricLine(
              start: entry.start,
              end: lineEnd,
              text: split.mainText,
              words: _interpolateWords(split.mainText, entry.start, lineEnd),
              hasExactWordTimings: false,
              hasInferredEnd: true,
              isBackgroundOnly: true,
            ),
          );
        } else if (split.bgText != null) {
          final totalMs = (lineEnd - entry.start).inMilliseconds;
          final mainEnd =
              entry.start + Duration(milliseconds: (totalMs * 0.65).round());
          lines.add(
            LyricLine(
              start: entry.start,
              end: lineEnd,
              text: split.mainText,
              words: _interpolateWords(split.mainText, entry.start, mainEnd),
              hasExactWordTimings: false,
              hasInferredEnd: true,
              bgText: split.bgText,
              bgWords: _interpolateWords(split.bgText!, mainEnd, lineEnd),
            ),
          );
        } else {
          lines.add(
            LyricLine(
              start: entry.start,
              end: lineEnd,
              text: split.mainText,
              words: _interpolateWords(split.mainText, entry.start, lineEnd),
              hasExactWordTimings: false,
              hasInferredEnd: true,
            ),
          );
        }
      }
    }

    return LyricsDocument(
      lines: lines,
      isSynced: true,
      hasExactWordTimings: anyWordTags,
      source: source,
    );
  }

  /// Parses Apple Music style TTML (as served by BetterLyrics), including
  /// syllable-level spans, background vocals and whitespace between words.
  static LyricsDocument? parseTtml(String raw, {String source = 'TTML'}) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(raw);
    } catch (_) {
      return null;
    }

    final paragraphs = doc.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == 'p')
        .toList();
    if (paragraphs.isEmpty) return null;

    final lines = <LyricLine>[];
    var anyExactWords = false;

    // Group agents (choirs) are centered/left; person agents alternate
    // left/right in order of first appearance, like Apple Music duets.
    final groupAgents = <String>{};
    for (final a in doc.descendants.whereType<XmlElement>()) {
      if (a.name.local == 'agent' && _attr(a, 'type') == 'group') {
        final id = _attr(a, 'id');
        if (id != null) groupAgents.add(id);
      }
    }
    final agentOrder = <String>[];

    for (final para in paragraphs) {
      final pBegin = _parseTtmlTime(_attr(para, 'begin'));
      final pEnd = _parseTtmlTime(_attr(para, 'end'));

      var alignRight = false;
      final agent = _attr(para, 'agent');
      if (agent != null && !groupAgents.contains(agent)) {
        if (!agentOrder.contains(agent)) agentOrder.add(agent);
        alignRight = agentOrder.indexOf(agent).isOdd;
      }

      final mainWords = <LyricWord>[];
      final bgWords = <LyricWord>[];
      final firstCue =
          pBegin ??
          para.descendants
              .whereType<XmlElement>()
              .map((span) => _parseTtmlTime(_attr(span, 'begin')))
              .whereType<Duration>()
              .firstOrNull;
      final hasSpans = _collectTtmlWords(
        para,
        mainWords,
        bgWords,
        firstCue,
        pEnd,
      );
      final normalizedBg = _normalizeBgWords(bgWords);

      if (hasSpans && (mainWords.isNotEmpty || normalizedBg.isNotEmpty)) {
        anyExactWords = true;
        final isBgOnly = mainWords.isEmpty && normalizedBg.isNotEmpty;
        final primaryWords = isBgOnly ? normalizedBg : mainWords;
        final secondaryWords = isBgOnly ? const <LyricWord>[] : normalizedBg;

        final start = pBegin ?? primaryWords.first.start;
        var end = pEnd ?? primaryWords.last.end;
        if (primaryWords.last.end > end) end = primaryWords.last.end;
        if (secondaryWords.isNotEmpty && secondaryWords.last.end > end) {
          end = secondaryWords.last.end;
        }

        lines.add(
          LyricLine(
            start: start,
            end: end > start ? end : start + const Duration(seconds: 3),
            text: primaryWords.map((w) => w.text).join().trim(),
            words: primaryWords,
            hasExactWordTimings: true,
            alignRight: alignRight,
            bgWords: secondaryWords,
            bgText: secondaryWords.isNotEmpty
                ? secondaryWords.map((w) => w.text).join().trim()
                : null,
            isBackgroundOnly: isBgOnly,
          ),
        );
        continue;
      }

      // Line-level paragraph without timed spans.
      final plain = para.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (plain.isEmpty || pBegin == null) continue;
      final end = pEnd ?? (pBegin + const Duration(seconds: 4));
      final split = _splitBackgroundFromText(plain);
      lines.add(
        LyricLine(
          start: pBegin,
          end: end > pBegin ? end : pBegin + const Duration(seconds: 3),
          text: split.mainText,
          words: _interpolateWords(split.mainText, pBegin, end),
          hasExactWordTimings: false,
          hasInferredEnd: pEnd == null || pEnd <= pBegin,
          alignRight: alignRight,
          bgText: split.bgText,
          bgWords: split.bgText != null
              ? _interpolateWords(split.bgText!, pBegin, end)
              : const [],
          isBackgroundOnly: split.isBgOnly,
        ),
      );
    }

    if (lines.isEmpty) return null;
    lines.sort((a, b) => a.start.compareTo(b.start));

    return LyricsDocument(
      lines: lines,
      isSynced: true,
      hasExactWordTimings: anyExactWords,
      source: source,
    );
  }

  static bool _collectTtmlWords(
    XmlElement parent,
    List<LyricWord> targetWords,
    List<LyricWord> bgWords,
    Duration? fallbackStart,
    Duration? fallbackEnd,
  ) {
    var hasSpans = false;
    for (final child in parent.children) {
      if (child is XmlText || child is XmlCDATA) {
        _appendTtmlText(child.value ?? '', targetWords, fallbackStart);
        continue;
      }
      if (child is! XmlElement) continue;
      if (child.name.local == 'br') {
        _appendTtmlText(' ', targetWords, fallbackStart);
        continue;
      }
      if (child.name.local != 'span') continue;

      final role = _attr(child, 'role');
      if (role == 'x-translation' || role == 'x-roman') continue;

      final nextTarget = role == 'x-bg' ? bgWords : targetWords;
      final start = _parseTtmlTime(_attr(child, 'begin')) ?? fallbackStart;
      final end = _parseTtmlTime(_attr(child, 'end')) ?? fallbackEnd;
      final hasChildSpans = child.children.whereType<XmlElement>().any(
        (e) => e.name.local == 'span',
      );

      if (hasChildSpans) {
        if (_collectTtmlWords(child, nextTarget, bgWords, start, end)) {
          hasSpans = true;
        }
        continue;
      }

      final text = child.innerText;
      if (text.trim().isEmpty) continue;

      final wordStart = start ?? Duration.zero;
      final wordEnd = end ?? (wordStart + const Duration(milliseconds: 450));

      nextTarget.add(
        LyricWord(
          text: text.replaceAll(RegExp(r'\s+'), ' '),
          start: wordStart,
          end: wordEnd > wordStart
              ? wordEnd
              : wordStart + const Duration(milliseconds: 250),
        ),
      );
      hasSpans = true;
    }
    return hasSpans;
  }

  static void _appendTtmlText(
    String raw,
    List<LyricWord> words,
    Duration? fallbackStart,
  ) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) return;
    if (words.isEmpty) {
      if (text.trim().isEmpty) return;
      final start = fallbackStart ?? Duration.zero;
      words.add(LyricWord(text: text, start: start, end: start));
    } else {
      final last = words.last;
      final suffix = last.text.endsWith(' ') && text.startsWith(' ')
          ? text.substring(1)
          : text;
      if (suffix.isEmpty) return;
      words[words.length - 1] = LyricWord(
        text: '${last.text}$suffix',
        start: last.start,
        end: last.end,
      );
    }
  }

  /// Strips surrounding parentheses from word-synced TTML background vocals so
  /// they render cleanly without `(...)` wrappers.
  static List<LyricWord> _normalizeBgWords(List<LyricWord> rawWords) {
    if (rawWords.isEmpty) return const [];
    final words = List<LyricWord>.from(rawWords);

    // Strip leading `(` characters from the beginning of the phrase.
    while (words.isNotEmpty) {
      final first = words.first;
      var firstText = first.text.trimLeft();
      while (firstText.startsWith('(')) {
        firstText = firstText.substring(1).trimLeft();
      }
      if (firstText.isEmpty) {
        words.removeAt(0);
        continue;
      }
      words[0] = LyricWord(text: firstText, start: first.start, end: first.end);
      break;
    }

    // Strip trailing `)` characters from the end of the phrase.
    while (words.isNotEmpty) {
      final lastIdx = words.length - 1;
      final last = words[lastIdx];
      final trailingSpace = last.text.endsWith(' ');
      var body = last.text.trimRight();
      while (body.endsWith(')')) {
        body = body.substring(0, body.length - 1).trimRight();
      }
      if (body.isEmpty) {
        words.removeAt(lastIdx);
        continue;
      }
      words[lastIdx] = LyricWord(
        text: trailingSpace ? '$body ' : body,
        start: last.start,
        end: last.end,
      );
      break;
    }

    return words;
  }

  static ({String mainText, String? bgText, bool isBgOnly})
  _splitBackgroundFromText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return (mainText: '', bgText: null, isBgOnly: false);
    }

    // Whole line wrapped in `((...))` -> clean `(...)` background-only line.
    if (trimmed.startsWith('((') && trimmed.endsWith('))')) {
      var clean = trimmed;
      while (clean.startsWith('((') && clean.endsWith('))')) {
        clean = clean.substring(1, clean.length - 1).trim();
      }
      if (!clean.startsWith('(')) clean = '($clean)';
      return (mainText: clean, bgText: null, isBgOnly: true);
    }

    // Trailing `((...))` inside a main lyric line -> split underneath.
    final trailingDouble = RegExp(r'\s*\(\((.+?)\)\)\s*$').firstMatch(trimmed);
    if (trailingDouble != null) {
      final mainPart = trimmed.substring(0, trailingDouble.start).trim();
      final bgInner = trailingDouble.group(1)!.trim();
      if (mainPart.isNotEmpty && bgInner.isNotEmpty) {
        return (mainText: mainPart, bgText: '($bgInner)', isBgOnly: false);
      }
    }

    return (mainText: trimmed, bgText: null, isBgOnly: false);
  }

  static String? _attr(XmlElement el, String localName) {
    for (final a in el.attributes) {
      if (a.name.local == localName) return a.value;
    }
    return null;
  }

  static Duration _parseLrcTimestamp(Match m, int offsetMs) {
    final min = int.tryParse(m.group(1) ?? '0') ?? 0;
    final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
    final fracStr = m.group(3) ?? '0';
    var ms = 0;
    if (fracStr.length == 1) {
      ms = (int.tryParse(fracStr) ?? 0) * 100;
    } else if (fracStr.length == 2) {
      ms = (int.tryParse(fracStr) ?? 0) * 10;
    } else {
      ms = int.tryParse(fracStr.substring(0, 3)) ?? 0;
    }
    final totalMs = (min * 60000) + (sec * 1000) + ms - offsetMs;
    return Duration(milliseconds: totalMs < 0 ? 0 : totalMs);
  }

  static List<LyricWord> _parseEnhancedWords(
    String rawContent,
    Duration lineStart,
    Duration lineEnd,
    int offsetMs,
  ) {
    final matches = _wordTagRegex.allMatches(rawContent).toList();
    if (matches.isEmpty) {
      return _interpolateWords(rawContent.trim(), lineStart, lineEnd);
    }

    final words = <LyricWord>[];
    final prefix = rawContent.substring(0, matches.first.start);
    if (prefix.trim().isNotEmpty) {
      final firstStart = _parseLrcTimestamp(matches.first, offsetMs);
      words.add(
        LyricWord(
          text: prefix,
          start: lineStart,
          end: firstStart > lineStart ? firstStart : lineStart,
        ),
      );
    }
    for (var i = 0; i < matches.length; i++) {
      final current = matches[i];
      final wStart = _parseLrcTimestamp(current, offsetMs);
      final textEnd = i + 1 < matches.length
          ? matches[i + 1].start
          : rawContent.length;
      final token = rawContent.substring(current.end, textEnd);
      if (token.isEmpty) continue;

      final wEnd = i + 1 < matches.length
          ? _parseLrcTimestamp(matches[i + 1], offsetMs)
          : lineEnd;

      words.add(
        LyricWord(
          text: token,
          start: wStart,
          end: wEnd > wStart
              ? wEnd
              : wStart + const Duration(milliseconds: 350),
        ),
      );
    }
    return words;
  }

  /// Fallback for line-synced sources: spreads words across the line,
  /// weighted by length, leaving a short tail before the next line.
  static List<LyricWord> _interpolateWords(
    String text,
    Duration start,
    Duration end,
  ) {
    if (text.trim().isEmpty) return const [];
    final tokens = RegExp(r'\S+\s*')
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toList();
    if (tokens.isEmpty) return const [];

    final totalMs = (end - start).inMilliseconds.clamp(400, 12000);
    final activeMs = (totalMs * 0.88).round();
    final totalChars = tokens.fold<int>(
      0,
      (sum, t) => sum + t.trim().length.clamp(1, 30),
    );
    if (totalChars <= 0) return const [];

    final words = <LyricWord>[];
    var cursorMs = 0.0;
    for (final token in tokens) {
      final weight = token.trim().length.clamp(1, 30) / totalChars;
      cursorMs += activeMs * weight;
      final wStart =
          start +
          Duration(milliseconds: (cursorMs - activeMs * weight).round());
      final wEnd = start + Duration(milliseconds: cursorMs.round());
      words.add(
        LyricWord(
          text: token,
          start: wStart,
          end: wEnd > wStart
              ? wEnd
              : wStart + const Duration(milliseconds: 120),
        ),
      );
    }
    return words;
  }

  static Duration? _parseTtmlTime(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final val = raw.trim();
    if (val.endsWith('ms') && !val.contains(':')) {
      final ms = double.tryParse(val.substring(0, val.length - 2));
      if (ms == null) return null;
      return Duration(milliseconds: ms.round());
    }
    if (val.endsWith('s') && !val.contains(':')) {
      final secs = double.tryParse(val.substring(0, val.length - 1));
      if (secs == null) return null;
      return Duration(milliseconds: (secs * 1000).round());
    }
    final parts = val.split(':');
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = double.tryParse(parts[2]) ?? 0.0;
      return Duration(
        milliseconds: (h * 3600000) + (m * 60000) + (s * 1000).round(),
      );
    }
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = double.tryParse(parts[1]) ?? 0.0;
      return Duration(milliseconds: (m * 60000) + (s * 1000).round());
    }
    final secs = double.tryParse(val);
    if (secs != null) {
      return Duration(milliseconds: (secs * 1000).round());
    }
    return null;
  }
}

class _RawLrcEntry {
  const _RawLrcEntry({
    required this.start,
    required this.rawContent,
    required this.hasWordTags,
  });

  final Duration start;
  final String rawContent;
  final bool hasWordTags;
}
