import 'audio_track.dart';
import 'listening_history.dart';

enum MixKind { repeat, time, rediscover }

String dayPart(int hour) => switch (hour) {
  >= 5 && < 12 => 'Morning',
  >= 12 && < 17 => 'Afternoon',
  >= 17 && < 22 => 'Evening',
  _ => 'Night',
};

class PersonalMix {
  const PersonalMix(
    this.kind,
    this.title,
    this.subtitle,
    this.ids,
    this.period,
  );
  final MixKind kind;
  final String title, subtitle, period;
  final List<String> ids;
}

List<PersonalMix> personalMixes(
  List<AudioTrack> tracks,
  List<PlayEvent> history,
  DateTime now,
) {
  if (tracks.isEmpty) return const [];
  final period = dayPart(now.hour);
  final library = {for (final t in tracks) t.id: t};
  final plays = <String, int>{}, week = <String, int>{}, time = <String, int>{};
  final last = <String, DateTime>{};
  for (final e in history) {
    final id = e.trackId;
    if (!library.containsKey(id) || e.playedAt.isAfter(now)) continue;
    plays[id] = (plays[id] ?? 0) + 1;
    if (last[id] == null || e.playedAt.isAfter(last[id]!))
      last[id] = e.playedAt;
    if (now.difference(e.playedAt).inDays < 7) week[id] = (week[id] ?? 0) + 1;
    if (dayPart(e.playedAt.toLocal().hour) == period)
      time[id] = (time[id] ?? 0) + 1;
  }
  List<String> ranked(Map<String, int> counts) {
    return counts.keys.toList()..sort((a, b) {
      final score = counts[b]!.compareTo(counts[a]!);
      if (score != 0) return score;
      final recent = last[b]!.compareTo(last[a]!);
      return recent != 0 ? recent : a.compareTo(b);
    });
  }

  final old = ranked({
    for (final e in plays.entries)
      if (now.difference(last[e.key]!).inDays >= 30) e.key: e.value,
  });
  PersonalMix make(
    MixKind kind,
    String name,
    String description,
    Iterable<String> ids,
  ) => PersonalMix(
    kind,
    name,
    description,
    ids.take(30).toList(growable: false),
    period,
  );
  return [
    make(
      MixKind.repeat,
      'On Repeat',
      week.isEmpty
          ? 'Play a song to get started. Your most played songs from the last 7 days will appear here.'
          : 'Your most played songs from the last 7 days',
      ranked(week),
    ),
    make(
      MixKind.time,
      '$period Mix',
      time.isEmpty
          ? 'Play music at this time of day to start this mix. It fills up as you listen.'
          : 'Songs you play most often at this time of day',
      ranked(time),
    ),
    make(
      MixKind.rediscover,
      'Rediscover',
      old.isEmpty
          ? 'Songs you’ve played will appear here after 30 days without a replay.'
          : 'Songs you last played at least 30 days ago',
      old,
    ),
  ];
}
