import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class PlayerOptions {
  PlayerOptions(this.prefs);
  final SharedPreferences prefs;
  static const flags = {
    'mono': false,
    'disconnect': true,
    'resume': false,
    'startup': false,
    'wifi': true,
    'private': false,
    'tap': true,
    'extras': true,
  };
  static const ranges = {
    'fade': (0, 12, 0),
    'minimum': (0, 600, 0),
    'align': (0, 2, 0),
    'font': (16, 36, 25),
  };
  bool flag(String key) => prefs.getBool('opt_$key') ?? flags[key]!;
  int number(String key) => prefs.getInt('opt_$key') ?? ranges[key]!.$3;
  List<String> get excluded => prefs.getStringList('opt_excluded') ?? const [];
  Future<void> set(String key, Object value) async {
    if (flags.containsKey(key) && value is bool)
      await prefs.setBool('opt_$key', value);
    if (ranges.containsKey(key) && value is int) {
      final range = ranges[key]!;
      await prefs.setInt('opt_$key', value.clamp(range.$1, range.$2));
    }
    if (key == 'excluded' && value is List)
      await prefs.setStringList(
        'opt_excluded',
        value.whereType<String>().where(p.isAbsolute).toSet().toList(),
      );
  }

  static bool hidden(String path, int ms, List<String> folders, int minimum) =>
      (ms > 0 && ms < minimum * 1000) ||
      folders.any(
        (folder) => p.equals(folder, path) || p.isWithin(folder, path),
      );

  static const channel = MethodChannel('kmusic/wifi');
  bool wifi = !Platform.isAndroid;
  bool get online => !flag('wifi') || wifi;
  Future<void> monitor(void Function() changed) async {
    if (!Platform.isAndroid) return;
    channel.setMethodCallHandler((call) async {
      if (wifi == (call.arguments == true)) return;
      wifi = call.arguments == true;
      if (flag('wifi')) changed();
    });
    try {
      wifi = await channel.invokeMethod<bool>('wifi') ?? false;
    } on PlatformException {
      wifi = false;
    } on MissingPluginException {
      wifi = false;
    }
  }
}

class DownloadClient extends http.BaseClient {
  DownloadClient(this.options, this.inner);
  final PlayerOptions options;
  final http.Client inner;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!options.online) throw http.ClientException('Waiting for Wi-Fi');
    final response = await inner.send(request);
    if (!options.flag('wifi')) return response;
    return http.StreamedResponse(
      response.stream.map((chunk) {
        if (!options.online) throw http.ClientException('Wi-Fi disconnected');
        return chunk;
      }),
      response.statusCode,
      headers: response.headers,
      request: request,
      contentLength: response.contentLength,
    );
  }

  @override
  void close() => inner.close();
}
