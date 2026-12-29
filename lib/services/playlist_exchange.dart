import 'dart:convert';

import 'package:path/path.dart' as p;

import '../models/audio_track.dart';

class PlaylistExchange {
  static String encode(List<AudioTrack> tracks) {
    final out = StringBuffer('#EXTM3U\n');
    for (final t in tracks) {
      if (t.filePath.contains(RegExp(r'[\r\n]'))) continue;
      final title = '${t.artist} - ${t.title}'.replaceAll(
        RegExp(r'[\r\n]'),
        ' ',
      );
      out.writeln('#EXTINF:${t.durationMs ~/ 1000},$title');
      out.writeln(t.filePath);
    }
    return out.toString();
  }

  static List<String> decode(
    String text,
    List<AudioTrack> tracks,
    String directory,
  ) {
    final paths = {for (final t in tracks) p.normalize(t.filePath): t.id};
    final names = <String, String?>{};
    for (final t in tracks) {
      final name = p.basename(t.filePath).toLowerCase();
      names[name] = names.containsKey(name) ? null : t.id;
    }
    final ids = <String>[];
    for (var line in const LineSplitter().convert(
      text.replaceFirst('\ufeff', ''),
    )) {
      line = line.trim().replaceAll('\\', '/');
      if (line.isEmpty || line.startsWith('#')) continue;
      final uri = Uri.tryParse(line);
      if (uri != null && uri.hasScheme && uri.scheme.length > 1) {
        if (uri.scheme != 'file') continue;
        try {
          line = uri.toFilePath(windows: false);
        } catch (_) {
          continue;
        }
      }
      final id =
          paths[p.normalize(
            p.isAbsolute(line) ? line : p.join(directory, line),
          )] ??
          names[p.basename(line).toLowerCase()];
      if (id != null) ids.add(id);
    }
    return ids;
  }
}
