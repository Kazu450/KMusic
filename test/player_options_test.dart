import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/models/audio_track.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:kazu_music/services/player_options.dart';
import 'package:kazu_music/services/playlist_exchange.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService(
      await SharedPreferences.getInstance(),
      Directory.systemTemp,
    );
  });
  test('transfer settings only accepts known values and limits', () async {
    final o = storage.options;
    expect(o.number('fade'), 0);
    expect(o.flag('disconnect'), true);
    expect(o.flag('resume'), false);
    expect(o.flag('startup'), true);
    expect(o.flag('wifi'), true);
    await o.set('fade', 12);
    await o.set('mono', true);
    await storage.saveHiddenAlbums({'hidden'});
    await storage.saveEqBands([1, 1, 1, 1, 1]);
    final portable = storage.portableSettings();
    await o.set('fade', 0);
    await o.set('mono', false);
    await storage.saveHiddenAlbums({'other'});
    await storage.restoreSettings({
      ...portable,
      'opt_balance': 999,
      'opt_rate': 44100,
      'opt_notification': 1,
      'kazu_user_avatar_path': 'invalid',
    });
    expect(o.flag('mono'), true);
    expect(o.number('fade'), 12);
    for (final key in ['opt_balance', 'opt_rate', 'opt_notification']) {
      expect(o.prefs.containsKey(key), false);
    }
    expect(storage.loadHiddenAlbums(), {'hidden', 'other'});
    expect(storage.loadEqBands(), [1, 1, 1, 1, 1]);
    expect(o.prefs.containsKey('kazu_user_avatar_path'), false);
  });
  test('Wi-Fi only is enabled by default and blocks requests when not on Wi-Fi', () async {
    var calls = 0;
    final options = storage.options;
    expect(options.flag('wifi'), true);
    options.wifi = false;
    final client = DownloadClient(
      options,
      MockClient((request) async {
        calls++;
        return http.Response('ok', 200);
      }),
    );
    final url = Uri.https('example.org', '/');
    await expectLater(client.get(url), throwsA(isA<http.ClientException>()));
    expect(calls, 0);
    options.wifi = true;
    expect((await client.get(url)).body, 'ok');
    expect(calls, 1);
    await options.set('wifi', false);
    options.wifi = false;
    expect((await client.get(url)).body, 'ok');
    expect(calls, 2);
  });
  test('playlist round trip keeps Unicode, order and repeated songs', () {
    final path = Directory.systemTemp.path;
    AudioTrack track(String name, String id) => AudioTrack(
      id: id,
      filePath: '$path/$name.mp3',
      title: name,
      artist: 'Artist',
      album: 'Album',
      durationMs: 30000,
      format: 'MP3',
      fileSizeBytes: 1,
      folderPath: path,
      dateAdded: DateTime(2026),
    );
    final tracks = [track('café', '1'), track('two', '2')];
    expect(
      PlaylistExchange.decode(
        PlaylistExchange.encode([tracks.last, ...tracks]),
        tracks,
        path,
      ),
      ['2', '1', '2'],
    );
    expect(
      PlaylistExchange.decode(
        '#EXTM3U\ncafé.mp3\nhttps://example.org/two.mp3\n',
        tracks,
        path,
      ),
      ['1'],
    );
    expect(
      PlaylistExchange.decode('two.mp3', [
        ...tracks,
        track('sub/two', '3'),
      ], '$path/other'),
      isEmpty,
    );
    expect(
      PlayerOptions.hidden('$path/media/file.mp3', 30000, ['$path/media'], 30),
      true,
    );
    expect(
      PlayerOptions.hidden('$path/media2/file.mp3', 30000, ['$path/media'], 30),
      false,
    );
  });
}
