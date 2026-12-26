import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../widgets/artwork_box.dart';
import '../widgets/swipe_track_action.dart';

class ListeningHistoryScreen extends StatelessWidget {
  const ListeningHistoryScreen({super.key});

  static const _visiblePlayLimit = 100;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<MusicController>();
    final sortedHistory = controller.playHistory.toList()
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    final history = sortedHistory
        .take(_visiblePlayLimit)
        .toList(growable: false);
    final tracks = <String, AudioTrack>{
      for (final track in controller.allTracks) track.id: track,
    };
    final localizations = MaterialLocalizations.of(context);
    final use24HourTime = MediaQuery.alwaysUse24HourFormatOf(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Listening History')),
      body: history.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Songs you listen to will appear here.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: history.length,
              itemBuilder: (context, index) {
                final event = history[index];
                final playedAt = event.playedAt.toLocal();
                final previous = index == 0
                    ? null
                    : history[index - 1].playedAt.toLocal();
                final track = tracks[event.trackId];
                final time = localizations.formatTimeOfDay(
                  TimeOfDay.fromDateTime(playedAt),
                  alwaysUse24HourFormat: use24HourTime,
                );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!DateUtils.isSameDay(playedAt, previous))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                        child: Semantics(
                          header: true,
                          child: Text(
                            localizations.formatFullDate(playedAt),
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ),
                    Builder(
                      builder: (context) {
                        final tile = ListTile(
                          leading: ArtworkBox(artworkPath: track?.artworkPath),
                          title: Text(
                            event.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            track == null
                                ? '${event.artist} · Unavailable'
                                : event.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Text(time),
                          onTap: track == null
                              ? null
                              : () => controller.playSmartRadio(
                                  track,
                                  source: const PlaybackSource(
                                    label: 'PLAYING FROM',
                                    title: 'Listening History',
                                  ),
                                ),
                        );
                        if (track == null) return tile;
                        return SwipeTrackAction(
                          swipeKey: ValueKey(
                            'history_track_${event.trackId}_$index',
                          ),
                          track: track,
                          borderRadius: 0,
                          child: tile,
                        );
                      },
                    ),
                  ],
                );
              },
            ),
    );
  }
}
