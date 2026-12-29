import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/services/artwork_palette_service.dart';
import 'package:kazu_music/services/catalog_scan_service.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const stream = 'https://example.org/album/tall.m3u8';
  const channel = MethodChannel('com.kazu.music/motion_frame');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('disabled cache selects the same MP4 and computes the v1.3.0 blend without saving video', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('km_blend');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(await SharedPreferences.getInstance(), dir);
    await storage.saveCacheLimit(-1);
    const manifest = '''#EXTM3U
#EXT-X-MAP:URI="cover.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4096@896
cover.mp4''';
    final catalog = CatalogScanService(
      storage,
      client: MockClient((req) async {
        expect(req.url.toString(), stream);
        return http.Response(manifest, 200);
      }),
    );
    final asset = await catalog.motionFrameSource(stream);
    expect(asset, Uri.parse('https://example.org/album/cover.mp4'));
    final pixels = Uint8List.fromList([
      for (var y = 0; y < 64; y++)
        for (var x = 0; x < 48; x++) ...[x * 5, y * 3, 240 - x * 4, 255],
    ]);
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      expect(call.method, 'extractVideoFrameRgba');
      expect(call.arguments['path'], asset.toString());
      return {'width': 48, 'height': 64, 'rgba': pixels};
    });
    final service = ArtworkPaletteService();
    final expected = ArtworkPaletteService.edgeBlendPaletteFromRgba(
      pixels,
      48,
      64,
    );
    expect(await service.streamBlend(stream, asset!), expected);
    expect(await service.streamBlend(stream, asset), expected);
    expect(calls, 1);
    expect(dir.listSync(), isEmpty);
  });

  test('opening while a sample is loading shares work and retries failures', () async {
    final service = ArtworkPaletteService();
    var attempts = 0;
    Future<Uri?> resolve() async {
      attempts++;
      return null;
    }
    final next = service.prepareSample(stream, resolve);
    final current = service.prepareSample(stream, resolve);
    expect(identical(next,current), isTrue);
    expect(await current, isNull);
    expect(attempts, 1);
    await service.prepareSample(stream,resolve);
    expect(attempts, 2);
  });

  test('missing video frame leaves the original fallback available', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    final service = ArtworkPaletteService();
    expect(
      await service.streamBlend(
        stream,
        Uri.parse('https://example.org/cover.mp4'),
      ),
      isNull,
    );
    expect(service.getCachedEdgeBlendPalette(stream), isNull);
  });
}
