import 'audio_track.dart';

enum ReplayPeriod {
  thisMonth('Month'),
  thisYear('Year'),
  allTime('All Time');

  const ReplayPeriod(this.label);
  final String label;
}

class PlayEvent {
  const PlayEvent({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.listenedMs,
    required this.playedAt,
    this.genre,
    this.artists = const [],
  });

  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String? genre;
  final List<String> artists;
  final int durationMs;
  final int listenedMs;
  final DateTime playedAt;

  String get dedupeKey => '${playedAt.millisecondsSinceEpoch}::$trackId';

  PlayEvent copyWith({int? listenedMs}) {
    return PlayEvent(
      trackId: trackId,
      title: title,
      artist: artist,
      album: album,
      genre: genre,
      artists: artists,
      durationMs: durationMs,
      listenedMs: listenedMs ?? this.listenedMs,
      playedAt: playedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'trackId': trackId,
      'title': title,
      'artist': artist,
      'album': album,
      'genre': genre,
      if (artists.isNotEmpty) 'artists': artists,
      'durationMs': durationMs,
      'listenedMs': listenedMs,
      'playedAt': playedAt.toIso8601String(),
    };
  }

  factory PlayEvent.fromJson(Map<String, dynamic> json) {
    final rawArtists = json['artists'];
    final parsedArtists = rawArtists is List
        ? rawArtists.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
        : const <String>[];
    return PlayEvent(
      trackId: json['trackId'] as String? ?? '',
      title: json['title'] as String? ?? 'Unknown Track',
      artist: json['artist'] as String? ?? 'Unknown Artist',
      album: json['album'] as String? ?? 'Unknown Album',
      genre: json['genre'] as String?,
      artists: parsedArtists,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      listenedMs: (json['listenedMs'] as num?)?.toInt() ?? 0,
      playedAt: DateTime.tryParse(json['playedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

class ReplayAlbumInfo {
  const ReplayAlbumInfo({
    required this.key,
    required this.name,
    required this.artist,
    this.artists = const [],
    this.artworkPath,
  });

  final String key;
  final String name;
  final String artist;
  final List<String> artists;
  final String? artworkPath;
}

class RankedTrackStat {
  const RankedTrackStat({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.playCount,
    required this.listenedMs,
    this.artworkPath,
  });

  final String trackId;
  final String title;
  final String artist;
  final String album;
  final int playCount;
  final int listenedMs;
  final String? artworkPath;

  int get minutes => (listenedMs / 60000).round();
}

class RankedArtistStat {
  const RankedArtistStat({
    required this.name,
    required this.playCount,
    required this.listenedMs,
    this.artworkPath,
    this.artistId,
  });

  final String name;
  final String? artistId;
  final int playCount;
  final int listenedMs;
  final String? artworkPath;

  int get minutes => (listenedMs / 60000).round();
}

class RankedAlbumStat {
  const RankedAlbumStat({
    required this.name,
    required this.artist,
    required this.playCount,
    required this.listenedMs,
    this.artworkPath,
  });

  final String name;
  final String artist;
  final int playCount;
  final int listenedMs;
  final String? artworkPath;

  int get minutes => (listenedMs / 60000).round();
}

class RankedGenreStat {
  const RankedGenreStat({
    required this.name,
    required this.playCount,
    required this.listenedMs,
    required this.share,
  });

  final String name;
  final int playCount;
  final int listenedMs;
  final double share;

  int get minutes => (listenedMs / 60000).round();
}

class ReplayStats {
  const ReplayStats({
    required this.period,
    required this.periodTitle,
    required this.totalListenedMs,
    required this.totalPlays,
    required this.uniqueSongs,
    required this.uniqueArtists,
    required this.uniqueAlbums,
    required this.longestStreakDays,
    required this.peakHour,
    required this.topTracks,
    required this.topArtists,
    required this.topAlbums,
    required this.topGenres,
  });

  final ReplayPeriod period;
  final String periodTitle;
  final int totalListenedMs;
  final int totalPlays;
  final int uniqueSongs;
  final int uniqueArtists;
  final int uniqueAlbums;
  final int longestStreakDays;
  final int? peakHour;
  final List<RankedTrackStat> topTracks;
  final List<RankedArtistStat> topArtists;
  final List<RankedAlbumStat> topAlbums;
  final List<RankedGenreStat> topGenres;

  bool get isEmpty => totalPlays == 0;
  int get totalMinutes => (totalListenedMs / 60000).round();
  double get totalHours => totalListenedMs / 3600000.0;

  String get peakHourLabel {
    final h = peakHour;
    if (h == null) return '--';
    if (h == 0) return '12 AM';
    if (h < 12) return '$h AM';
    if (h == 12) return '12 PM';
    return '${h - 12} PM';
  }

  static const List<String> _monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static String monthName(int month) => _monthNames[month - 1];

  static String titleForPeriod(ReplayPeriod period, DateTime now) {
    switch (period) {
      case ReplayPeriod.thisMonth:
        return '${monthName(now.month)} ${now.year} Rewind';
      case ReplayPeriod.thisYear:
        return '${now.year} Rewind';
      case ReplayPeriod.allTime:
        return 'All-Time Rewind';
    }
  }

  static ReplayStats compute(
    List<PlayEvent> events, {
    required ReplayPeriod period,
    DateTime? now,
    Map<String, String?> trackArtById = const {},
    Map<String, String?> artistArtByKey = const {},
    Map<String, String?> albumArtByKey = const {},
    Map<String, String?> trackGenreById = const {},
    Map<String, List<String>> trackArtistsById = const {},
    Map<String, List<({String id, String name})>> trackArtistCreditsById = const {},
    Map<String, ReplayAlbumInfo> trackAlbumById = const {},
  }) {
    final ref = (now ?? DateTime.now()).toLocal();
    final filtered = events.where((e) {
      final date = e.playedAt.toLocal();
      switch (period) {
        case ReplayPeriod.thisMonth:
          return date.year == ref.year && date.month == ref.month;
        case ReplayPeriod.thisYear:
          return date.year == ref.year;
        case ReplayPeriod.allTime:
          return true;
      }
    }).toList();

    final title = titleForPeriod(period, ref);
    if (filtered.isEmpty) {
      return ReplayStats(
        period: period,
        periodTitle: title,
        totalListenedMs: 0,
        totalPlays: 0,
        uniqueSongs: 0,
        uniqueArtists: 0,
        uniqueAlbums: 0,
        longestStreakDays: 0,
        peakHour: null,
        topTracks: const [],
        topArtists: const [],
        topAlbums: const [],
        topGenres: const [],
      );
    }

    var totalMs = 0;
    final trackAgg = <String, _TrackAcc>{};
    final artistAgg = <String, _ArtistAcc>{};
    final albumAgg = <String, _AlbumAcc>{};
    final genreAgg = <String, _GenreAcc>{};
    final hourCounts = <int, int>{};
    final activeDaySet = <DateTime>{};

    for (final e in filtered) {
      final listened = e.listenedMs > 0 ? e.listenedMs : e.durationMs;
      totalMs += listened;

      final localTime = e.playedAt.toLocal();
      hourCounts[localTime.hour] = (hourCounts[localTime.hour] ?? 0) + 1;
      activeDaySet.add(DateTime(localTime.year, localTime.month, localTime.day));

      final rawEventArtists = (trackArtistsById[e.trackId]?.isNotEmpty ?? false)
          ? trackArtistsById[e.trackId]!
          : (e.artists.isNotEmpty
              ? e.artists
              : AudioTrack.extractAllArtists(artist: e.artist, title: e.title));
      final eventArtists = <String>[];
      final seenEventArtists = <String>{};
      for (final raw in rawEventArtists) {
        final clean = raw.trim();
        if (clean.isEmpty) continue;
        if (seenEventArtists.add(clean.toLowerCase())) {
          eventArtists.add(clean);
        }
      }
      if (eventArtists.isEmpty) {
        eventArtists.add(
          e.artist.trim().isEmpty ? 'Unknown Artist' : e.artist.trim(),
        );
      }

      final tKey = e.trackId.isNotEmpty
          ? e.trackId
          : '${e.title.toLowerCase()}::${e.artist.toLowerCase()}';
      final tAcc = trackAgg.putIfAbsent(
        tKey,
        () => _TrackAcc(
          trackId: e.trackId,
          title: e.title,
          artist: eventArtists.join(', '),
          album: e.album,
        ),
      );
      tAcc.plays += 1;
      tAcc.ms += listened;

      final artistCredits = trackArtistCreditsById[e.trackId] ??
          eventArtists.map((name) => (id: AudioTrack.legacyArtistId(name), name: name));
      for (final credit in artistCredits) {
        final aAcc = artistAgg.putIfAbsent(
          credit.id,
          () => _ArtistAcc(name: credit.name, id: credit.id),
        );
        aAcc.plays += 1;
        aAcc.ms += listened;
      }

      final canonicalAlbum = trackAlbumById[e.trackId];
      if (canonicalAlbum != null &&
          canonicalAlbum.name.trim().isNotEmpty &&
          canonicalAlbum.name.trim().toLowerCase() != 'unknown album') {
        final alAcc = albumAgg.putIfAbsent(
          canonicalAlbum.key,
          () => _AlbumAcc(
            key: canonicalAlbum.key,
            name: canonicalAlbum.name.trim(),
            canonicalArtist: canonicalAlbum.artist,
            artworkPath: canonicalAlbum.artworkPath,
            artistLowers: {
              ...canonicalAlbum.artists.map((a) => a.toLowerCase()),
              ...eventArtists.map((a) => a.toLowerCase()),
            },
          ),
        );
        alAcc.artistLowers.addAll(eventArtists.map((a) => a.toLowerCase()));
        alAcc.plays += 1;
        alAcc.ms += listened;
      } else if (e.album.trim().isNotEmpty &&
          e.album.trim().toLowerCase() != 'unknown album') {
        final albumName = e.album.trim();
        final albumLower = albumName.toLowerCase();
        final eventLowers = eventArtists.map((a) => a.toLowerCase()).toSet();
        final primaryTrackArtists = AudioTrack.extractAllArtists(
          artist: e.artist,
          title: '',
        );

        _AlbumAcc? matched;
        for (final existing in albumAgg.values) {
          if (existing.nameLower == albumLower &&
              existing.artistLowers.any(eventLowers.contains)) {
            matched = existing;
            break;
          }
        }

        if (matched != null) {
          matched.artistLowers.addAll(eventLowers);
          matched.addFallbackArtists(
            primaryTrackArtists.isNotEmpty ? primaryTrackArtists : eventArtists,
          );
          matched.plays += 1;
          matched.ms += listened;
        } else {
          final fallbackKey = '$albumLower::${eventArtists.first.toLowerCase()}';
          final alAcc = albumAgg.putIfAbsent(
            fallbackKey,
            () => _AlbumAcc(
              key: fallbackKey,
              name: albumName,
              artworkPath: trackArtById[e.trackId],
              artistLowers: Set<String>.from(eventLowers),
            )..addFallbackArtists(
                primaryTrackArtists.isNotEmpty
                    ? primaryTrackArtists
                    : eventArtists,
              ),
          );
          alAcc.plays += 1;
          alAcc.ms += listened;
        }
      }

      final resolvedGenre =
          (e.genre != null && e.genre!.trim().isNotEmpty)
              ? e.genre!.trim()
              : trackGenreById[e.trackId]?.trim();
      if (resolvedGenre != null && resolvedGenre.isNotEmpty) {
        final gKey = resolvedGenre.toLowerCase();
        final gAcc = genreAgg.putIfAbsent(
          gKey,
          () => _GenreAcc(name: resolvedGenre),
        );
        gAcc.plays += 1;
        gAcc.ms += listened;
      }
    }

    int? peakHour;
    var peakCount = -1;
    for (final entry in hourCounts.entries) {
      if (entry.value > peakCount) {
        peakCount = entry.value;
        peakHour = entry.key;
      }
    }

    final sortedDays = activeDaySet.toList()..sort();
    var longestStreak = 0;
    var currentRun = 0;
    DateTime? prevDay;
    for (final day in sortedDays) {
      if (prevDay != null && day.difference(prevDay).inDays == 1) {
        currentRun += 1;
      } else {
        currentRun = 1;
      }
      if (currentRun > longestStreak) longestStreak = currentRun;
      prevDay = day;
    }

    final topTracks = trackAgg.values.toList()
      ..sort((a, b) {
        final cmp = b.plays.compareTo(a.plays);
        return cmp != 0 ? cmp : b.ms.compareTo(a.ms);
      });

    final topArtists = artistAgg.values.toList()
      ..sort((a, b) {
        final cmp = b.ms.compareTo(a.ms);
        return cmp != 0 ? cmp : b.plays.compareTo(a.plays);
      });

    final topAlbums = albumAgg.values.toList()
      ..sort((a, b) {
        final cmp = b.ms.compareTo(a.ms);
        return cmp != 0 ? cmp : b.plays.compareTo(a.plays);
      });

    final totalGenreMs =
        genreAgg.values.fold<int>(0, (sum, g) => sum + g.ms);
    final topGenres = genreAgg.values.toList()
      ..sort((a, b) {
        final cmp = b.ms.compareTo(a.ms);
        return cmp != 0 ? cmp : b.plays.compareTo(a.plays);
      });

    return ReplayStats(
      period: period,
      periodTitle: title,
      totalListenedMs: totalMs,
      totalPlays: filtered.length,
      uniqueSongs: trackAgg.length,
      uniqueArtists: artistAgg.length,
      uniqueAlbums: albumAgg.length,
      longestStreakDays: longestStreak,
      peakHour: peakHour,
      topTracks: topTracks.take(10).map((t) {
        return RankedTrackStat(
          trackId: t.trackId,
          title: t.title,
          artist: t.artist,
          album: t.album,
          playCount: t.plays,
          listenedMs: t.ms,
          artworkPath: trackArtById[t.trackId],
        );
      }).toList(),
      topArtists: topArtists.take(10).map((a) {
        return RankedArtistStat(
          name: a.name,
          artistId: a.id,
          playCount: a.plays,
          listenedMs: a.ms,
          artworkPath: artistArtByKey[a.id] ??
              (AudioTrack.isLegacyArtistId(a.id) ? artistArtByKey[a.name.toLowerCase()] : null),
        );
      }).toList(),
      topAlbums: topAlbums.take(10).map((al) {
        final displayArtist = al.displayArtist;
        final lookupKey =
            '${al.name.toLowerCase()}::${displayArtist.toLowerCase()}';
        return RankedAlbumStat(
          name: al.name,
          artist: displayArtist,
          playCount: al.plays,
          listenedMs: al.ms,
          artworkPath:
              al.artworkPath ?? albumArtByKey[lookupKey] ?? albumArtByKey[al.key],
        );
      }).toList(),
      topGenres: topGenres.take(6).map((g) {
        return RankedGenreStat(
          name: g.name,
          playCount: g.plays,
          listenedMs: g.ms,
          share: totalGenreMs > 0 ? g.ms / totalGenreMs : 0.0,
        );
      }).toList(),
    );
  }

  /// Merges [incoming] events into [existing], deduplicating by timestamp+track.
  static List<PlayEvent> mergeEvents(
    List<PlayEvent> existing,
    List<PlayEvent> incoming,
  ) {
    final byKey = <String, PlayEvent>{};
    for (final e in existing) {
      byKey[e.dedupeKey] = e;
    }
    for (final e in incoming) {
      final prev = byKey[e.dedupeKey];
      if (prev == null || e.listenedMs > prev.listenedMs) {
        byKey[e.dedupeKey] = e;
      }
    }
    final merged = byKey.values.toList()
      ..sort((a, b) => a.playedAt.compareTo(b.playedAt));
    return merged;
  }

  /// Helper to build a track lookup map from library tracks.
  static Map<String, String?> buildTrackArtMap(List<AudioTrack> tracks) =>
      {for (final t in tracks) t.id: t.artworkPath};
}

class _TrackAcc {
  _TrackAcc({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
  });

  final String trackId;
  final String title;
  final String artist;
  final String album;
  int plays = 0;
  int ms = 0;
}

class _ArtistAcc {
  _ArtistAcc({required this.name, required this.id});
  final String name;
  final String id;
  int plays = 0;
  int ms = 0;
}

class _AlbumAcc {
  _AlbumAcc({
    required this.key,
    required this.name,
    this.canonicalArtist,
    this.artworkPath,
    required this.artistLowers,
  }) : nameLower = name.toLowerCase();

  final String key;
  final String name;
  final String nameLower;
  final String? canonicalArtist;
  final String? artworkPath;
  final Set<String> artistLowers;
  final List<String> _fallbackArtists = [];
  final Set<String> _fallbackSeen = {};
  int plays = 0;
  int ms = 0;

  void addFallbackArtists(Iterable<String> names) {
    for (final raw in names) {
      final clean = raw.trim();
      if (clean.isEmpty || clean.toLowerCase() == 'unknown artist') continue;
      if (_fallbackSeen.add(clean.toLowerCase())) {
        _fallbackArtists.add(clean);
      }
    }
  }

  String get displayArtist {
    final c = canonicalArtist?.trim();
    if (c != null && c.isNotEmpty) return c;
    if (_fallbackArtists.isNotEmpty) return _fallbackArtists.join(', ');
    return 'Unknown Artist';
  }
}

class _GenreAcc {
  _GenreAcc({required this.name});
  final String name;
  int plays = 0;
  int ms = 0;
}
