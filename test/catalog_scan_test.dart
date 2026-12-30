import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/services/catalog_scan_service.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('previously cached mixtapes load as albums', () {
    expect(
      AlbumScanResult.fromJson({'releaseType': 'Mixtape'}).releaseType,
      'Album',
    );
  });

  test('artist photos reject partial names and unrelated album sections', () {
    const artist = 'Grand Theft Auto VI';
    expect(
      CatalogScanService.parseItunesArtistMatch(
        '{"results":[{"artistName":"Grand","artistLinkUrl":"https://example.com/artist"}]}',
        artist: artist,
      ).artistLinkUrls,
      isEmpty,
    );
    expect(
      CatalogScanService.parseDeezerArtistImageUrl(
        '{"data":[{"name":"VI","picture_xl":"https://example.com/photo.jpg"}]}',
        artist: artist,
      ),
      isNull,
    );
    expect(
      CatalogScanService.extractAppleMusicArtistImageCandidates(
        '<script id="serialized-server-data">{"data":[{"data":{"sections":['
        '{"id":"artist-header","items":[{"title":"Grand Theft Auto VI"}]},'
        '{"id":"albums","items":[{"artwork":{"url":"https://example.com/album.jpg"}}]}'
        ']}}]}</script>',
        artist: artist,
      ),
      isEmpty,
    );
  });

  test('old catalog entries remain eligible for a release type refresh', () {
    final cached = AlbumScanResult.fromJson({
      'releaseType': 'Album',
      'releaseDate': '2020-01-01',
      'animatedArtworkVersion': 5,
    });
    expect(cached.releaseTypeScanVersion, 0);
    final refreshed = cached.copyWith(
      releaseType: 'Live',
      releaseTypeScanVersion: CatalogScanService.currentReleaseTypeScanVersion,
    );
    final restored = AlbumScanResult.fromJson(refreshed.toJson());
    expect(restored.releaseType, 'Live');
    expect(
      restored.releaseTypeScanVersion,
      CatalogScanService.currentReleaseTypeScanVersion,
    );
    expect(restored.animatedArtworkVersion, 5);
  });

  test('catalog preserves specific release types', () {
    for (final (primary, secondary, expected) in [
      ('Album', '"Live"', 'Live'),
      ('Album', '"Soundtrack"', 'Soundtrack'),
      ('Album', '"Mixtape/Street"', 'Album'),
      ('Broadcast', '', 'Broadcast'),
    ]) {
      final result = CatalogScanService.parseMusicBrainzReleaseGroupResponse(
        '{"release-groups":[{"title":"Example","primary-type":"$primary",'
        '"secondary-types":[$secondary]}]}',
        album: 'Example',
        artist: '',
      );
      expect(result?.releaseType, expected);
    }
  });

  Future<({StorageService storage, Directory dir})> makeStorage() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final dir = await Directory.systemTemp.createTemp('kazu_catalog_test_');
    return (storage: StorageService(prefs, dir), dir: dir);
  }

  group('CatalogScanService', () {
    test('symbol album searches keep artist and edition checks', () {
      const url = 'https://music.apple.com/us/album/deluxe/1193701079';
      final body = jsonEncode({
        'results': [
          {
            'collectionName': '÷ (Deluxe)',
            'artistName': 'Ed Sheeran',
            'trackCount': 16,
            'collectionViewUrl': url,
          },
        ],
      });
      List<String> match(String album, {String artist = 'Ed Sheeran'}) =>
          CatalogScanService.parseItunesAlbumCollectionUrls(
            body,
            album: album,
            artist: artist,
          );
      for (final name in ['÷ (Deluxe)', 'Divide (Deluxe)', 'Devide (Deluxe)']) {
        expect(match(name), [url]);
      }
      expect(match('Divide'), isEmpty);
      expect(match('= (Deluxe)'), isEmpty);
      expect(match('Divide (Deluxe)', artist: 'Other'), isEmpty);
      for (final pair in {
        '+': 'Plus',
        '−': 'Subtract',
        '=': 'Equals',
        '×': 'Multiply',
        '÷': 'Divide',
      }.entries) {
        final data = jsonEncode({
          'results': [
            {
              'collectionName': pair.key,
              'artistName': 'Ed Sheeran',
              'trackCount': 12,
              'collectionViewUrl':
                  'https://music.apple.com/us/album/example/123456789',
            },
          ],
        });
        expect(
          CatalogScanService.parseItunesAlbumCollectionUrls(
            data,
            album: pair.value,
            artist: 'Ed Sheeran',
          ),
          hasLength(1),
        );
      }
    });
    test('only retry old symbol misses once', () async {
      final setup = await makeStorage();
      addTearDown(() => setup.dir.delete(recursive: true));
      final miss = AlbumScanResult(
        releaseType: 'Album',
        source: 'itunes',
        scannedAt: DateTime(2026),
        animatedArtworkChecked: true,
        animatedArtworkVersion:
            CatalogScanService.currentAnimatedArtworkVersion,
      );
      await setup.storage.saveCatalogScanCache({
        'albums': {
          '÷ (deluxe)::ed sheeran': miss.toJson(),
          'divide::other': miss.toJson(),
          'plus::ed sheeran': miss
              .copyWith(animatedArtworkStreamUrl: 'https://example.org/a.m3u8')
              .toJson(),
        },
      });
      final service = CatalogScanService(setup.storage);
      await service.loadCache();
      expect(
        service
            .getCachedAlbum('÷ (Deluxe)', 'Ed Sheeran')!
            .animatedArtworkChecked,
        isFalse,
      );
      expect(
        service.getCachedAlbum('Divide', 'Other')!.animatedArtworkChecked,
        isTrue,
      );
      expect(
        service.getCachedAlbum('Plus', 'Ed Sheeran')!.animatedArtworkChecked,
        isTrue,
      );
      await service.clearAlbumAnimatedArtwork('÷ (Deluxe)', 'Ed Sheeran');
      final reloaded = CatalogScanService(setup.storage);
      await reloaded.loadCache();
      expect(
        reloaded
            .getCachedAlbum('÷ (Deluxe)', 'Ed Sheeran')!
            .animatedArtworkChecked,
        isTrue,
      );
    });
    test(
      'removed motion stays blocked across forced scans and cache reload',
      () async {
        final setup = await makeStorage();
        addTearDown(() => setup.dir.delete(recursive: true));
        await CatalogScanService(setup.storage)
            .clearAlbumAnimatedArtwork('Test', 'Artist');
        var calls = 0;
        final service = CatalogScanService(
          setup.storage,
          client: MockClient((request) async {
            calls++;
            return http.Response('{}', 404);
          }),
        );
        Future<String?> scan() => service.scanAppleMusicAnimatedArtwork(
          album: 'test',
          artist: 'Artist',
          forceRefresh: true,
        );
        expect(await scan(), isNull);
        expect(calls, 0);
        await setup.storage.setMotionRemoved(
          CatalogScanService.albumKey('Test', 'Artist'),
          false,
        );
        await scan();
        expect(calls, greaterThan(0));
      },
    );
    test('detects Single and genre from iTunes album response', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': 'Blinding Lights - Single',
                  'artistName': 'The Weeknd',
                  'trackCount': 1,
                  'primaryGenreName': 'Pop',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final result = await service.scanAlbum(
        album: 'Blinding Lights',
        artist: 'The Weeknd',
      );

      expect(result, isNotNull);
      expect(result!.releaseType, 'Single');
      expect(result.genre, 'Pop');
      expect(result.trackCount, 1);
      expect(result.source, 'itunes');
      expect(
        service.getCachedAlbum('Blinding Lights', 'The Weeknd')?.releaseType,
        'Single',
      );
    });

    test('detects real Album and genre from iTunes album response', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': 'After Hours',
                  'artistName': 'The Weeknd',
                  'trackCount': 14,
                  'primaryGenreName': 'R&B/Soul',
                  'releaseDate': '2020-03-20T07:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final result = await service.scanAlbum(
        album: 'After Hours',
        artist: 'The Weeknd',
      );

      expect(result, isNotNull);
      expect(result!.releaseType, 'Album');
      expect(result.genre, 'R&B/Soul');
      expect(result.trackCount, 14);
      expect(result.releaseDate?.year, 2020);
      expect(result.releaseDate?.month, 3);
      expect(CatalogScanService.parseReleaseDate('2021')?.year, 2021);
      expect(CatalogScanService.parseReleaseDate('2021-11')?.month, 11);
    });

    test('detects EP from iTunes title and trackCount', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': 'My Dear Melancholy, - EP',
                  'artistName': 'The Weeknd',
                  'trackCount': 6,
                  'primaryGenreName': 'R&B/Soul',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final result = await service.scanAlbum(
        album: 'My Dear Melancholy,',
        artist: 'The Weeknd',
      );

      expect(result, isNotNull);
      expect(result!.releaseType, 'EP');
      expect(result.genre, 'R&B/Soul');
    });

    test('prefers full Album over same-title EP/Single and keeps non-EP 5-track albums as Album', () async {
      final body = jsonEncode({
        'resultCount': 2,
        'results': [
          {
            'collectionName': 'After Hours - EP',
            'artistName': 'The Weeknd',
            'trackCount': 5,
            'primaryGenreName': 'R&B/Soul',
          },
          {
            'collectionName': 'After Hours',
            'artistName': 'The Weeknd',
            'trackCount': 14,
            'primaryGenreName': 'R&B/Soul',
          },
        ],
      });

      final picked = CatalogScanService.parseItunesAlbumResponse(
        body,
        album: 'After Hours',
        artist: 'The Weeknd',
      );
      expect(picked, isNotNull);
      expect(picked!.releaseType, 'Album');
      expect(picked.trackCount, 14);

      expect(
        CatalogScanService.classifyReleaseType(
          collectionName: 'Wish You Were Here',
          trackCount: 5,
        ),
        'Album',
      );
      expect(
        CatalogScanService.classifyReleaseType(
          collectionName: 'My Dear Melancholy, - EP',
          trackCount: 6,
        ),
        'EP',
      );

      final reissueBody = jsonEncode({
        'resultCount': 2,
        'results': [
          {
            'collectionName': 'good kid, m.A.A.d city (Deluxe)',
            'artistName': 'Kendrick Lamar',
            'trackCount': 17,
            'primaryGenreName': 'Hip-Hop/Rap',
            'releaseDate': '2022-10-21T07:00:00Z',
          },
          {
            'collectionName': 'good kid, m.A.A.d city',
            'artistName': 'Kendrick Lamar',
            'trackCount': 12,
            'primaryGenreName': 'Hip-Hop/Rap',
            'releaseDate': '2012-10-22T07:00:00Z',
          },
        ],
      });
      final originalDateMatch = CatalogScanService.parseItunesAlbumResponse(
        reissueBody,
        album: 'good kid, m.A.A.d city',
        artist: 'Kendrick Lamar',
      );
      expect(originalDateMatch, isNotNull);
      expect(originalDateMatch!.releaseDate?.year, 2012);
    });

    test(
      'falls back to MusicBrainz release-group when iTunes returns 0 results',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com') {
            return http.Response(
              jsonEncode({'resultCount': 0, 'results': []}),
              200,
            );
          }
          if (request.url.host == 'musicbrainz.org') {
            return http.Response(
              jsonEncode({
                'release-groups': [
                  {
                    'title': 'Brave Shine',
                    'primary-type': 'Single',
                    'count': 2,
                    'artist-credit': [
                      {'name': 'Aimer'},
                    ],
                    'tags': [
                      {'name': 'anime', 'count': 1},
                      {'name': 'j-pop', 'count': 5},
                    ],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final result = await service.scanAlbum(
          album: 'Brave Shine',
          artist: 'Aimer',
        );

        expect(result, isNotNull);
        expect(result!.releaseType, 'Single');
        expect(result.genre, 'J-Pop');
        expect(result.source, 'musicbrainz');
      },
    );

    test('scans artist genre from iTunes musicArtist entity', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'musicArtist') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {'artistName': 'Aimer', 'primaryGenreName': 'J-Pop'},
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final result = await service.scanArtistGenre(artist: 'Aimer');

      expect(result, isNotNull);
      expect(result!.genres, ['J-Pop']);
      expect(service.getCachedArtist('Aimer')?.genres, ['J-Pop']);
    });

    test('auto-fetches and caches artist portrait from Deezer', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeJpeg = List<int>.filled(2048, 0xFF);
      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'musicArtist') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {'artistName': 'The Weeknd', 'primaryGenreName': 'R&B/Soul'},
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'api.deezer.com') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'The Weeknd',
                  'picture_xl': 'https://cdn.example.com/weeknd_1000.jpg',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'cdn.example.com') {
          return http.Response.bytes(fakeJpeg, 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final result = await service.scanArtistProfile(artist: 'The Weeknd');

      expect(result, isNotNull);
      expect(result!.genres, ['R&B/Soul']);
      expect(result.imageSource, 'deezer');
      expect(result.imagePath, isNotNull);
      expect(File(result.imagePath!).existsSync(), isTrue);
    });

    test(
      'prefers Apple Music og:image over Deezer when both are available',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final fakeJpeg = List<int>.filled(2048, 0xAA);
        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com' &&
              request.url.queryParameters['entity'] == 'musicArtist') {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'artistName': 'Aimer',
                    'primaryGenreName': 'J-Pop',
                    'artistLinkUrl':
                        'https://music.apple.com/us/artist/aimer/1',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'api.deezer.com') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'name': 'Aimer',
                    'picture_xl': 'https://cdn.example.com/aimer_deezer.jpg',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'music.apple.com') {
            return http.Response(
              '<html><head><meta property="og:image" content="https://is1-ssl.mzstatic.com/image/thumb/Features/123/1200x630cw.png"></head></html>',
              200,
            );
          }
          if (request.url.host == 'is1-ssl.mzstatic.com') {
            expect(request.url.path, contains('1000x1000bb.jpg'));
            return http.Response.bytes(fakeJpeg, 200);
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final result = await service.scanArtistProfile(artist: 'Aimer');

        expect(result, isNotNull);
        expect(result!.imageSource, 'apple_music');
        expect(result.imagePath, isNotNull);
        expect(File(result.imagePath!).existsSync(), isTrue);
      },
    );

    test('scans Apple Music album page for 1:1 H.264 animated MP4 canvas', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeMp4 = List<int>.filled(8192, 0x55);
      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'album') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': 'After Hours',
                  'artistName': 'The Weeknd',
                  'trackCount': 14,
                  'primaryGenreName': 'R&B/Soul',
                  'collectionViewUrl':
                      'https://music.apple.com/us/album/after-hours/1499385848',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'music.apple.com') {
          return http.Response(
            '<html><script id="serialized-server-data" type="application/json">{"video":"https://mvod.itunes.apple.com/test/square_default.m3u8"}</script></html>',
            200,
          );
        }
        if (request.url.path == '/test/square_default.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=30000000,CODECS="hvc1.2",RESOLUTION=2160x2160
https://mvod.itunes.apple.com/test/4k_hevc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=768x768
https://mvod.itunes.apple.com/test/768_avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.64001f",RESOLUTION=720x960
https://mvod.itunes.apple.com/test/tall_avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1000000,CODECS="avc1.64001f",RESOLUTION=480x480
https://mvod.itunes.apple.com/test/480_avc.m3u8
''', 200);
        }
        if (request.url.path == '/test/tall_avc.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="motion_720x960-.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
motion_720x960-.mp4
#EXT-X-ENDLIST
''', 200);
        }
        if (request.url.path == '/test/motion_720x960-.mp4') {
          return http.Response.bytes(fakeMp4, 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final path = await service.scanAppleMusicAnimatedArtwork(
        album: 'After Hours',
        artist: 'The Weeknd',
      );

      expect(path, isNotNull);
      expect(path!.endsWith('.m3u8'), isTrue);
      expect(File(path).existsSync(), isTrue);
      final mp4Companion = path.replaceAll(RegExp(r'\.m3u8$'), '.mp4');
      expect(File(mp4Companion).existsSync(), isTrue);
      final m3u8Text = await File(path).readAsString();
      expect(m3u8Text, contains('am_tall_'));
      expect(m3u8Text, isNot(contains('motion_720x960-.mp4')));

      final cached = service.getCachedAlbum('After Hours', 'The Weeknd');
      expect(cached?.animatedArtworkChecked, isTrue);
      expect(cached?.animatedArtworkPath, isNull);
      expect(cached?.tallAnimatedArtworkPath, path);
      expect(
        cached?.tallAnimatedArtworkStreamUrl,
        'https://mvod.itunes.apple.com/test/tall_avc.m3u8',
      );
      expect(
        cached?.animatedArtworkVersion,
        CatalogScanService.currentAnimatedArtworkVersion,
      );
      expect(CatalogScanService.needsAnimatedArtworkRefresh(cached), isFalse);

      expect(cached!.animatedArtworkQuality, 1080);
      for (final oldQuality in [480, 720]) {
        final legacy = cached.copyWith(animatedArtworkQuality: oldQuality);
        expect(CatalogScanService.needsAnimatedArtworkRefresh(legacy), isTrue);
      }
      expect(
        CatalogScanService.rankMotionVariantUrls('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=30000000,RESOLUTION=2160x2160
4k.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1440x1440
1440.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1080x1080
1080.m3u8
'''),
        ['1080.m3u8'],
      );
    });

    test(
      'upgrades stale v0 cache and resolves featured artist via song fallback',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final staleKey = CatalogScanService.albumKey(
          'After Hours',
          'The Weeknd feat. Ariana Grande',
        );
        await setup.storage.saveCatalogScanCache({
          'albums': {
            staleKey: AlbumScanResult(
              releaseType: 'Album',
              source: 'itunes',
              scannedAt: DateTime(2025, 1, 1),
              animatedArtworkChecked: true,
              animatedArtworkVersion: 0,
            ).toJson(),
          },
          'artists': {},
        });

        final fakeMp4 = List<int>.filled(8192, 0x22);
        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com') {
            if (request.url.queryParameters['entity'] == 'song' &&
                (request.url.queryParameters['term'] ?? '') ==
                    'The Weeknd Save Your Tears') {
              return http.Response(
                jsonEncode({
                  'resultCount': 1,
                  'results': [
                    {
                      'trackName': 'Save Your Tears',
                      'collectionName': 'After Hours',
                      'artistName': 'The Weeknd',
                      'trackCount': 14,
                      'primaryGenreName': 'R&B/Soul',
                      'collectionViewUrl': 'https://music.apple.com/us/album/after-hours/1499385848',
                    },
                  ],
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({'resultCount': 0, 'results': []}),
              200,
            );
          }
          if (request.url.host == 'music.apple.com') {
            return http.Response(
              '<html>{"video":"https://mvod.itunes.apple.com/test/square_default.m3u8"}</html>',
              200,
            );
          }
          if (request.url.path == '/test/square_default.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=720x960
https://mvod.itunes.apple.com/test/tall_avc.m3u8
''', 200);
          }
          if (request.url.path == '/test/tall_avc.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="motion.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
motion.mp4
#EXT-X-ENDLIST
''', 200);
          }
          if (request.url.path == '/test/motion.mp4') {
            return http.Response.bytes(fakeMp4, 200);
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        await service.loadCache();
        expect(
          CatalogScanService.needsAnimatedArtworkRefresh(
            service.getCachedAlbum(
              'After Hours',
              'The Weeknd feat. Ariana Grande',
            ),
          ),
          isTrue,
        );

        final path = await service.scanAppleMusicAnimatedArtwork(
          album: 'After Hours',
          artist: 'The Weeknd feat. Ariana Grande',
          sampleTrackTitle: 'Save Your Tears',
        );
        expect(path, isNotNull);
        expect(path!.endsWith('.m3u8'), isTrue);
        expect(File(path).existsSync(), isTrue);
      },
    );

    test(
      'returns null cleanly when Apple Music album has no motion artwork',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com') {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'collectionName': 'Static Album',
                    'artistName': 'Artist',
                    'trackCount': 10,
                    'primaryGenreName': 'Pop',
                    'collectionViewUrl':
                        'https://music.apple.com/us/album/static/123',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'music.apple.com') {
            return http.Response(
              '<html><body>No video here</body></html>',
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final path = await service.scanAppleMusicAnimatedArtwork(
          album: 'Static Album',
          artist: 'Artist',
        );

        expect(path, isNull);
        expect(
          service
              .getCachedAlbum('Static Album', 'Artist')
              ?.animatedArtworkChecked,
          isTrue,
        );
      },
    );

    test(
      'does not use Deluxe animated artwork for a non-Deluxe album',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final fakeMp4 = List<int>.filled(8192, 0x33);
        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com') {
            return http.Response(
              jsonEncode({
                'resultCount': 2,
                'results': [
                  {
                    'collectionName': 'Test Album',
                    'artistName': 'Test Artist',
                    'trackCount': 10,
                    'collectionExplicitness': 'cleaned',
                    'primaryGenreName': 'Pop',
                    'collectionViewUrl':
                        'https://music.apple.com/us/album/test-clean/111111',
                  },
                  {
                    'collectionName': 'Test Album (Deluxe)',
                    'artistName': 'Test Artist',
                    'trackCount': 14,
                    'collectionExplicitness': 'explicit',
                    'primaryGenreName': 'Pop',
                    'collectionViewUrl':
                        'https://music.apple.com/us/album/test-deluxe/222222',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.contains('111111')) {
            return http.Response('<html>no motion here</html>', 200);
          }
          if (request.url.path.contains('222222')) {
            return http.Response(
              r'{"url":"https:\u002F\u002Fmvod.itunes.apple.com\u002Ftest\u002Fmotion_square.m3u8"}',
              200,
            );
          }
          if (request.url.path == '/test/motion_square.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.64001f",RESOLUTION=720x960
https://mvod.itunes.apple.com/test/tall_avc.m3u8
''', 200);
          }
          if (request.url.path == '/test/tall_avc.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-MAP:BYTERANGE="896@0",URI="motion.mp4"
#EXT-X-BYTERANGE:4000@896
motion.mp4
#EXT-X-ENDLIST
''', 200);
          }
          if (request.url.path == '/test/motion.mp4') {
            return http.Response.bytes(fakeMp4, 200);
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final standardPath = await service.scanAppleMusicAnimatedArtwork(
          album: 'Test Album',
          artist: 'Test Artist',
        );
        expect(standardPath, isNull);
        expect(
          service
              .getCachedAlbum('Test Album', 'Test Artist')
              ?.collectionViewUrl,
          isNot(contains('222222')),
        );

        // Deluxe album DOES match and download the Deluxe animated cover.
        final deluxePath = await service.scanAppleMusicAnimatedArtwork(
          album: 'Test Album (Deluxe)',
          artist: 'Test Artist',
        );
        expect(deluxePath, isNotNull);
        expect(deluxePath!.endsWith('.m3u8'), isTrue);
        expect(File(deluxePath).existsSync(), isTrue);
        expect(
          service
              .getCachedAlbum('Test Album (Deluxe)', 'Test Artist')
              ?.collectionViewUrl,
          contains('222222'),
        );

        final collabLookup = service.findCachedAlbumForMotion(
          'Test Album (Deluxe)',
          'Featured Guest',
          candidateArtists: const ['Test Artist', 'Featured Guest'],
        );
        expect(collabLookup?.tallAnimatedArtworkPath, deluxePath);
      },
    );

    test(
      'uses earlier MusicBrainz original release date over iTunes reissue date',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com') {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'collectionName': 'Blonde',
                    'artistName': 'Frank Ocean',
                    'trackCount': 17,
                    'primaryGenreName': 'R&B/Soul',
                    // Simulated later streaming reissue date
                    'releaseDate': '2022-08-20T07:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'musicbrainz.org') {
            return http.Response(
              jsonEncode({
                'release-groups': [
                  {
                    'title': 'Blonde',
                    'primary-type': 'Album',
                    'first-release-date': '2016-08-20',
                    'artist-credit': [
                      {'name': 'Frank Ocean'},
                    ],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final result = await service.scanAlbum(
          album: 'Blonde',
          artist: 'Frank Ocean',
        );
        expect(result, isNotNull);
        expect(result!.releaseDate?.year, 2016);
        expect(result.releaseDate?.month, 8);
        expect(result.releaseDate?.day, 20);
      },
    );

    test('rejects wrong artist, wrong variant, wrong release type, and wrong year for animated artwork', () {
      // 1. Different artist with identical album title must be rejected.
      final wrongArtistBody = jsonEncode({
        'resultCount': 1,
        'results': [
          {
            'collectionName': 'Midnight',
            'artistName': 'Famous Artist B',
            'trackCount': 12,
            'releaseDate': '2022-10-21T07:00:00Z',
            'collectionViewUrl':
                'https://music.apple.com/us/album/midnight/999001',
          },
        ],
      });
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          wrongArtistBody,
          album: 'Midnight',
          artist: 'Indie Artist A',
          releaseType: 'Album',
          releaseYear: 2022,
        ),
        isEmpty,
      );

      // 2. Variant / re-recording / substring title mismatch must be rejected.
      final variantsBody = jsonEncode({
        'resultCount': 4,
        'results': [
          {
            'collectionName': "Fearless (Taylor's Version)",
            'artistName': 'Taylor Swift',
            'trackCount': 26,
            'releaseDate': '2021-04-09T07:00:00Z',
            'collectionViewUrl': 'https://music.apple.com/us/album/fearless-taylors-version/1552791073',
          },
          {
            'collectionName': 'Fearless (Live)',
            'artistName': 'Taylor Swift',
            'trackCount': 13,
            'releaseDate': '2008-11-11T07:00:00Z',
            'collectionViewUrl':
                'https://music.apple.com/us/album/fearless-live/1552791074',
          },
          {
            'collectionName': 'Fearless Remixes',
            'artistName': 'Taylor Swift',
            'trackCount': 13,
            'releaseDate': '2008-11-11T07:00:00Z',
            'collectionViewUrl':
                'https://music.apple.com/us/album/fearless-remixes/1552791075',
          },
          {
            'collectionName': 'Fearless Nights',
            'artistName': 'Taylor Swift',
            'trackCount': 13,
            'releaseDate': '2008-11-11T07:00:00Z',
            'collectionViewUrl':
                'https://music.apple.com/us/album/fearless-nights/1552791076',
          },
        ],
      });
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          variantsBody,
          album: 'Fearless',
          artist: 'Taylor Swift',
          releaseType: 'Album',
          releaseYear: 2008,
          localTrackCount: 13,
          expectedTrackTotal: 13,
        ),
        isEmpty,
      );

      // 3. Single must NOT inherit full Album's animated cover (and vice versa).
      final singleVsAlbumBody = jsonEncode({
        'resultCount': 2,
        'results': [
          {
            'collectionName': 'Blinding Lights',
            'artistName': 'The Weeknd',
            'trackCount': 14,
            'releaseDate': '2020-03-20T07:00:00Z',
            'collectionViewUrl':
                'https://music.apple.com/us/album/blinding-lights-lp/111001',
          },
          {
            'collectionName': 'Blinding Lights - Single',
            'artistName': 'The Weeknd',
            'trackCount': 1,
            'releaseDate': '2019-11-29T07:00:00Z',
            'collectionViewUrl': 'https://music.apple.com/us/album/blinding-lights-single/111002',
          },
        ],
      });
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          singleVsAlbumBody,
          album: 'Blinding Lights',
          artist: 'The Weeknd',
          releaseType: 'Single',
          localTrackCount: 1,
          expectedTrackTotal: 1,
        ),
        ['https://music.apple.com/us/album/blinding-lights-single/111002'],
      );
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          singleVsAlbumBody,
          album: 'Blinding Lights',
          artist: 'The Weeknd',
          releaseType: 'Album',
          localTrackCount: 12,
          expectedTrackTotal: 14,
        ),
        ['https://music.apple.com/us/album/blinding-lights-lp/111001'],
      );

      // 4. Song fallback must NOT return a different album's collection URL.
      final songFallbackBody = jsonEncode({
        'resultCount': 1,
        'results': [
          {
            'trackName': 'Blinding Lights',
            'collectionName': 'After Hours',
            'artistName': 'The Weeknd',
            'trackCount': 14,
            'collectionViewUrl':
                'https://music.apple.com/us/album/after-hours/1499385848',
          },
        ],
      });
      expect(
        CatalogScanService.parseItunesSongResponse(
          songFallbackBody,
          trackTitle: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'Blinding Lights',
          releaseType: 'Single',
        ),
        isNull,
      );

      // 5. Wrong release year rejected when no tracklist verification exists.
      final wrongYearBody = jsonEncode({
        'resultCount': 1,
        'results': [
          {
            'collectionName': 'Echoes',
            'artistName': 'Same Artist',
            'trackCount': 10,
            'releaseDate': '2024-05-01T07:00:00Z',
            'collectionViewUrl':
                'https://music.apple.com/us/album/echoes/555001',
          },
        ],
      });
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          wrongYearBody,
          album: 'Echoes',
          artist: 'Same Artist',
          releaseType: 'Album',
          releaseYear: 2012,
          allowReissueYearDrift: false,
        ),
        isEmpty,
      );
    });

    test('ignores related-shelf motion videos on structured Apple Music pages without primary animated art', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final structuredNoPrimaryMotionHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1444221395',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': 'Kiss Land',
                          'subtitleLinks': [
                            {'title': 'The Weeknd'},
                          ],
                          'quaternaryTitle': 'R&B/Soul · 2013',
                          'trackCount': 10,
                          'videoArtwork': null,
                          'tallVideoArtwork': null,
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1444221395',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'Professional'},
                        {'title': 'The Town'},
                        {'title': 'Adaptation'},
                      ],
                    },
                    {
                      'id': 'more-by-artist - more-by-artist',
                      'itemKind': 'squareLockup',
                      'items': [
                        {
                          'title': 'After Hours',
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailSquare': {'video': 'https://mvod.itunes.apple.com/other/after_hours_square.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      expect(
        CatalogScanService.extractAppleMusicMotionPlaylistUrls(
          structuredNoPrimaryMotionHtml,
        ),
        isEmpty,
      );

      // Seed a stale v5 false-positive cache with local files on disk and
      // confirm v6 re-scan deletes the stale files and clears the cache.
      final dir = await setup.storage.canvasCacheDir;
      final staleM3u8 = File('${dir.path}/am_stale_1080.m3u8');
      final staleMp4 = File('${dir.path}/am_stale_1080.mp4');
      await staleM3u8.writeAsString('#EXTM3U\nam_stale_1080.mp4\n');
      await staleMp4.writeAsBytes(List<int>.filled(1024, 1));
      await setup.storage.saveCatalogScanCache({
        'albums': {
          CatalogScanService.albumKey(
            'Kiss Land',
            'The Weeknd',
          ): AlbumScanResult(
            releaseType: 'Album',
            source: 'itunes',
            scannedAt: DateTime(2025, 1, 1),
            collectionViewUrl:
                'https://music.apple.com/us/album/wrong-deluxe/999999',
            animatedArtworkPath: staleM3u8.path,
            animatedArtworkStreamUrl:
                'https://mvod.itunes.apple.com/wrong/stream.m3u8',
            animatedArtworkChecked: true,
            animatedArtworkVersion: 5,
          ).toJson(),
        },
        'artists': {},
      });

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': 'Kiss Land',
                  'artistName': 'The Weeknd',
                  'trackCount': 10,
                  'releaseDate': '2013-09-10T07:00:00Z',
                  'collectionViewUrl':
                      'https://music.apple.com/us/album/kiss-land/1444221395',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.contains('1444221395')) {
          return http.Response(structuredNoPrimaryMotionHtml, 200);
        }
        fail('Should never fetch stale v5 URL: ${request.url}');
      });

      final service = CatalogScanService(setup.storage, client: client);
      final res = await service.scanAppleMusicAnimatedArtwork(
        album: 'Kiss Land',
        artist: 'The Weeknd',
        releaseType: 'Album',
        releaseYear: 2013,
        localTrackCount: 10,
        trackTitles: const ['Professional', 'The Town', 'Adaptation'],
      );
      expect(res, isNull);
      expect(staleM3u8.existsSync(), isFalse);
      expect(staleMp4.existsSync(), isFalse);
      final cached = service.getCachedAlbum('Kiss Land', 'The Weeknd')!;
      expect(cached.animatedArtworkPath, isNull);
      expect(cached.animatedArtworkStreamUrl, isNull);
      expect(cached.collectionViewUrl, isNull);
      expect(
        cached.animatedArtworkVersion,
        CatalogScanService.currentAnimatedArtworkVersion,
      );
    });

    test('verifies structured Apple Music page tracklist and extracts only primary header motion art', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final structuredWithMotionHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1499385848',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': 'After Hours',
                          'subtitleLinks': [
                            {'title': 'The Weeknd'},
                          ],
                          'quaternaryTitle': 'R&B/Soul · 2020',
                          'trackCount': 14,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailSquare': {'video': 'https://mvod.itunes.apple.com/primary/after_hours_sq.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1499385848',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'Alone Again'},
                        {'title': 'Heartless'},
                        {'title': 'Blinding Lights'},
                      ],
                    },
                    {
                      'id': 'you-might-also-like - you-might-also-like',
                      'itemKind': 'squareLockup',
                      'items': [
                        {
                          'title': 'Dawn FM',
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailSquare': {'video': 'https://mvod.itunes.apple.com/related/dawn_fm_sq.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final parsed = CatalogScanService.parseAppleMusicAlbumPage(
        structuredWithMotionHtml,
      );
      expect(parsed.isStructuredPage, isTrue);
      expect(parsed.motionPlaylistUrls, [
        'https://mvod.itunes.apple.com/primary/after_hours_sq.m3u8',
      ]);

      // Matching tracklist passes verification.
      expect(
        CatalogScanService.verifyAppleMusicAlbumPage(
          parsed,
          album: 'After Hours',
          artist: 'The Weeknd',
          releaseType: 'Album',
          releaseYear: 2020,
          localTrackCount: 14,
          trackTitles: const ['Alone Again', 'Blinding Lights'],
        ),
        isTrue,
      );

      // Completely different tracklist fails verification even with same title/artist.
      expect(
        CatalogScanService.verifyAppleMusicAlbumPage(
          parsed,
          album: 'After Hours',
          artist: 'The Weeknd',
          releaseType: 'Album',
          releaseYear: 2020,
          localTrackCount: 14,
          trackTitles: const [
            'Completely Different Track',
            'Another Unrelated Track',
          ],
        ),
        isFalse,
      );

      // findCachedAlbumForMotion does not cross-match substring artist names ("Jo" vs "Joji").
      await setup.storage.saveCatalogScanCache({
        'albums': {
          CatalogScanService.albumKey('Nectar', 'Joji'): AlbumScanResult(
            releaseType: 'Album',
            source: 'itunes',
            scannedAt: DateTime(2026, 1, 1),
            animatedArtworkStreamUrl:
                'https://mvod.itunes.apple.com/joji/nectar.m3u8',
            animatedArtworkChecked: true,
            animatedArtworkVersion:
                CatalogScanService.currentAnimatedArtworkVersion,
          ).toJson(),
        },
        'artists': {},
      });
      final service = CatalogScanService(setup.storage);
      await service.loadCache();
      expect(service.findCachedAlbumForMotion('Nectar', 'Jo'), isNull);
      expect(
        service
            .findCachedAlbumForMotion('Nectar', 'Joji')
            ?.animatedArtworkStreamUrl,
        'https://mvod.itunes.apple.com/joji/nectar.m3u8',
      );
    });

    test('decodes UTF-8 Apple Music HTML without charset header (e.g. Man’s Best Friend curly apostrophe)', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeMp4 = List<int>.filled(8192, 0x44);
      final utf8Html =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1819861154',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': 'Man\u2019s Best Friend',
                          'subtitleLinks': [
                            {'title': 'Sabrina Carpenter'},
                          ],
                          'quaternaryTitle': 'Pop \u00b7 2025',
                          'trackCount': 12,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailTall': {'video': 'https://mvod.itunes.apple.com/mbf/tall.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1819861154',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'Manchild'},
                        {'title': 'Tears'},
                        {'title': 'My Man on Willpower'},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'collectionName': 'Man\u2019s Best Friend',
                    'artistName': 'Sabrina Carpenter',
                    'trackCount': 12,
                    'releaseDate': '2025-08-29T07:00:00Z',
                    'collectionExplicitness': 'explicit',
                    'collectionViewUrl': 'https://music.apple.com/us/album/mans-best-friend/1819861154',
                  },
                ],
              }),
            ),
            200,
            headers: const {'content-type': 'text/javascript'},
          );
        }
        if (request.url.host == 'music.apple.com') {
          // Mirror Apple Music's real response header (text/html without charset).
          return http.Response.bytes(
            utf8.encode(utf8Html),
            200,
            headers: const {'content-type': 'text/html'},
          );
        }
        if (request.url.path == '/mbf/tall.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=720x960
https://mvod.itunes.apple.com/mbf/720x960.m3u8
''', 200);
        }
        if (request.url.path == '/mbf/720x960.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="mbf.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
mbf.mp4
#EXT-X-ENDLIST
''', 200);
        }
        if (request.url.path == '/mbf/mbf.mp4') {
          return http.Response.bytes(fakeMp4, 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final path = await service.scanAppleMusicAnimatedArtwork(
        album: "Man's Best Friend",
        artist: 'Sabrina Carpenter',
        releaseType: 'Album',
        releaseYear: 2025,
        localTrackCount: 12,
        trackTitles: const ['Manchild', 'Tears'],
      );
      expect(path, isNotNull);
      expect(File(path!).existsSync(), isTrue);
    });

    test('follows verified explicit twin in other-versions when Clean edition lacks motion art (e.g. UTOPIA)', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeMp4 = List<int>.filled(8192, 0x66);
      final cleanHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1708274558',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': 'UTOPIA',
                          'subtitleLinks': [
                            {'title': 'Travis Scott'},
                          ],
                          'quaternaryTitle': 'Hip-Hop/Rap · 2023',
                          'trackCount': 19,
                          'videoArtwork': null,
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1708274558',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'HYAENA'},
                        {'title': 'FE!N'},
                      ],
                    },
                    {
                      'id': 'other-versions - other-versions',
                      'itemKind': 'squareLockup',
                      'items': [
                        {
                          'titleLinks': [
                            {'title': 'UTOPIA (Deluxe)'},
                          ],
                          'trackCount': 24,
                          'showExplicitBadge': true,
                          'contentDescriptor': {'url': 'https://music.apple.com/us/album/utopia-deluxe/9999999'},
                        },
                        {
                          'titleLinks': [
                            {'title': 'UTOPIA'},
                          ],
                          'trackCount': 19,
                          'showExplicitBadge': true,
                          'contentDescriptor': {'url': 'https://music.apple.com/us/album/utopia/1699712635'},
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';
      final explicitHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1699712635',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': 'UTOPIA',
                          'subtitleLinks': [
                            {'title': 'Travis Scott'},
                          ],
                          'quaternaryTitle': 'Hip-Hop/Rap · 2023',
                          'trackCount': 19,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailTall': {'video': 'https://mvod.itunes.apple.com/utopia/tall.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1699712635',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'HYAENA'},
                        {'title': 'FE!N'},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'album') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': 'UTOPIA',
                  'artistName': 'Travis Scott',
                  'trackCount': 19,
                  'releaseDate': '2023-07-28T07:00:00Z',
                  'collectionExplicitness': 'cleaned',
                  'collectionViewUrl':
                      'https://music.apple.com/us/album/utopia/1708274558?uo=4',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({'resultCount': 0, 'results': []}),
            200,
          );
        }
        if (request.url.path.contains('1708274558')) {
          return http.Response.bytes(utf8.encode(cleanHtml), 200);
        }
        if (request.url.path.contains('1699712635')) {
          return http.Response.bytes(utf8.encode(explicitHtml), 200);
        }
        if (request.url.path.contains('9999999')) {
          fail('Must never follow Deluxe edition in other-versions');
        }
        if (request.url.path == '/utopia/tall.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=720x960
https://mvod.itunes.apple.com/utopia/720x960.m3u8
''', 200);
        }
        if (request.url.path == '/utopia/720x960.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="utopia.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
utopia.mp4
#EXT-X-ENDLIST
''', 200);
        }
        if (request.url.path == '/utopia/utopia.mp4') {
          return http.Response.bytes(fakeMp4, 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final path = await service.scanAppleMusicAnimatedArtwork(
        album: 'UTOPIA',
        artist: 'Travis Scott',
        releaseType: 'Album',
        releaseYear: 2023,
        localTrackCount: 19,
        trackTitles: const ['HYAENA', 'FE!N'],
      );
      expect(path, isNotNull);
      expect(File(path!).existsSync(), isTrue);
      expect(
        service.getCachedAlbum('UTOPIA', 'Travis Scott')?.collectionViewUrl,
        contains('1699712635'),
      );
    });

    test('discovers explicit-only albums via entity=song album query when entity=album hides them (e.g. BRAT)', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeMp4 = List<int>.filled(8192, 0x77);
      final bratHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1739079974',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': 'BRAT',
                          'subtitleLinks': [
                            {'title': 'Charli xcx'},
                          ],
                          'quaternaryTitle': 'Pop · 2024',
                          'trackCount': 15,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailTall': {'video': 'https://mvod.itunes.apple.com/brat/tall.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1739079974',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': '360'},
                        {'title': 'Club classics'},
                        {'title': 'Apple'},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'album') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': "how i'm feeling now",
                  'artistName': 'Charli xcx',
                  'trackCount': 11,
                  'collectionViewUrl': 'https://music.apple.com/us/album/how-im-feeling-now/1513162098',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'song') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'trackName': 'Club classics',
                  'collectionName': 'BRAT',
                  'artistName': 'Charli xcx',
                  'trackCount': 15,
                  'releaseDate': '2024-06-07T07:00:00Z',
                  'collectionExplicitness': 'explicit',
                  'collectionViewUrl': 'https://music.apple.com/us/album/club-classics/1739079974?i=1739080339&uo=4',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.contains('1739079974')) {
          return http.Response.bytes(utf8.encode(bratHtml), 200);
        }
        if (request.url.path == '/brat/tall.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=720x960
https://mvod.itunes.apple.com/brat/720x960.m3u8
''', 200);
        }
        if (request.url.path == '/brat/720x960.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="brat.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
brat.mp4
#EXT-X-ENDLIST
''', 200);
        }
        if (request.url.path == '/brat/brat.mp4') {
          return http.Response.bytes(fakeMp4, 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final path = await service.scanAppleMusicAnimatedArtwork(
        album: 'BRAT',
        artist: 'Charli xcx',
        releaseType: 'Album',
        releaseYear: 2024,
        localTrackCount: 15,
        trackTitles: const ['360', 'Apple'],
      );
      expect(path, isNotNull);
      expect(File(path!).existsSync(), isTrue);
    });

    test('extracts and caches official collab albumArtists from iTunes and MusicBrainz', () {
      final itunesBody = jsonEncode({
        'resultCount': 1,
        'results': [
          {
            'collectionName': "WE STILL DON'T TRUST YOU",
            'artistName': 'Future & Metro Boomin',
            'trackCount': 25,
            'primaryGenreName': 'Hip-Hop/Rap',
            'releaseDate': '2024-04-12T07:00:00Z',
          },
        ],
      });
      final itunes = CatalogScanService.parseItunesAlbumResponse(
        itunesBody,
        album: "WE STILL DON'T TRUST YOU",
        artist: 'Future',
      );
      expect(itunes, isNotNull);
      expect(itunes!.albumArtists, ['Future', 'Metro Boomin']);
      final restored = AlbumScanResult.fromJson(itunes.toJson());
      expect(restored.albumArtists, ['Future', 'Metro Boomin']);

      final mbBody = jsonEncode({
        'release-groups': [
          {
            'title': "WE STILL DON'T TRUST YOU",
            'primary-type': 'Album',
            'first-release-date': '2024-04-12',
            'artist-credit': [
              {'name': 'Future'},
              {'name': 'Metro Boomin'},
            ],
          },
        ],
      });
      final mb = CatalogScanService.parseMusicBrainzReleaseGroupResponse(
        mbBody,
        album: "WE STILL DON'T TRUST YOU",
        artist: 'Future',
      );
      expect(mb, isNotNull);
      expect(mb!.albumArtists, ['Future', 'Metro Boomin']);
    });

    test('artist profile scanner uses Apple Music serialized-server-data portrait first and retries transient failures without falling back to Deezer', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeJpeg = List<int>.filled(2048, 0xBB);
      var appleAttempts = 0;
      var deezerCalled = false;

      final appleArtistHtml =
          '''<html><head><meta property="og:image" content="https://music.apple.com/assets/meta/apple-music.png"></head><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'artist-header',
                      'items': [
                        {
                          'title': 'Future',
                          'artwork': {
                            'dictionary': {'url': 'https://is1-ssl.mzstatic.com/image/thumb/AMCArtistImages211/v4/test/portrait.png/{w}x{h}{c}.{f}'},
                          },
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'musicArtist') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'artistName': 'Future',
                  'primaryGenreName': 'Hip-Hop/Rap',
                  'artistLinkUrl':
                      'https://music.apple.com/us/artist/future/128050210?uo=4',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'music.apple.com') {
          appleAttempts++;
          if (appleAttempts == 1) {
            throw const SocketException('Transient timeout');
          }
          return http.Response.bytes(utf8.encode(appleArtistHtml), 200);
        }
        if (request.url.host == 'is1-ssl.mzstatic.com') {
          expect(request.url.path, endsWith('/1000x1000bb.jpg'));
          return http.Response.bytes(fakeJpeg, 200);
        }
        if (request.url.host == 'api.deezer.com') {
          deezerCalled = true;
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'Future',
                  'picture_xl': 'https://cdn.example.com/future_deezer.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final res = await service.scanArtistProfile(artist: 'Future');
      expect(res, isNotNull);
      expect(res!.imageSource, 'apple_music');
      expect(res.imageVersion, CatalogScanService.currentArtistImageVersion);
      expect(appleAttempts, 2);
      expect(deezerCalled, isFalse);
    });

    test('artist profile scanner falls back to Deezer only when Apple Music confirms no portrait exists', () async {
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final fakeJpeg = List<int>.filled(2048, 0xCC);
      final noPortraitAppleHtml =
          '''<html><head><meta property="og:image" content="https://music.apple.com/assets/meta/apple-music.png"></head><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'artist-header',
                      'items': [
                        {'title': 'Indie Artist', 'artwork': null},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com' &&
            request.url.queryParameters['entity'] == 'musicArtist') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'artistName': 'Indie Artist',
                  'primaryGenreName': 'Indie',
                  'artistLinkUrl':
                      'https://music.apple.com/us/artist/indie-artist/999000',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'music.apple.com') {
          return http.Response.bytes(utf8.encode(noPortraitAppleHtml), 200);
        }
        if (request.url.host == 'api.deezer.com') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'Indie Artist',
                  'picture_xl': 'https://cdn.example.com/indie_deezer.jpg',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'cdn.example.com') {
          return http.Response.bytes(fakeJpeg, 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final res = await service.scanArtistProfile(artist: 'Indie Artist');
      expect(res, isNotNull);
      expect(res!.imageSource, 'deezer');
      expect(res.imagePath, isNotNull);
      expect(File(res.imagePath!).existsSync(), isTrue);
    });

    test('matches multi-disc Taylor\'s Version, named Deluxe editions, and discovers hidden Deluxe via other-versions bridge', () async {
      // 1. Multi-disc Taylor's Version with "(+ A Message from Taylor)" suffix
      //    and per-disc expectedTrackTotal=16 vs Apple Music trackCount=31.
      final redTvBody = jsonEncode({
        'resultCount': 2,
        'results': [
          {
            'collectionName':
                'Red (Taylor’s Version) (+ A Message from Taylor)',
            'artistName': 'Taylor Swift',
            'trackCount': 31,
            'releaseDate': '2021-11-12T08:00:00Z',
            'collectionExplicitness': 'explicit',
            'collectionViewUrl': 'https://music.apple.com/us/album/red-taylors-version-a-message-from-taylor/1590368448?uo=4',
          },
          {
            'collectionName': 'Red',
            'artistName': 'Taylor Swift',
            'trackCount': 16,
            'releaseDate': '2012-10-22T07:00:00Z',
            'collectionExplicitness': 'notExplicit',
            'collectionViewUrl':
                'https://music.apple.com/us/album/red/1440935340?uo=4',
          },
        ],
      });
      final redUrls = CatalogScanService.parseItunesAlbumCollectionUrls(
        redTvBody,
        album: "Red (Taylor's Version)",
        artist: 'Taylor Swift',
        releaseType: 'Album',
        releaseYear: 2021,
        localTrackCount: 16,
        expectedTrackTotal: 16,
      );
      expect(redUrls, [
        'https://music.apple.com/us/album/red-taylors-version-a-message-from-taylor/1590368448?uo=4',
      ]);

      // 2. Named Deluxe edition ("SOS Deluxe: LANA") matches local "SOS (Deluxe)"
      //    but NEVER matches non-Deluxe "SOS".
      final sosBody = jsonEncode({
        'resultCount': 2,
        'results': [
          {
            'collectionName': 'SOS Deluxe: LANA',
            'artistName': 'SZA',
            'trackCount': 42,
            'releaseDate': '2024-12-20T08:00:00Z',
            'collectionExplicitness': 'explicit',
            'collectionViewUrl': 'https://music.apple.com/us/album/sos-deluxe-lana/1794644675?uo=4',
          },
          {
            'collectionName': 'SOS',
            'artistName': 'SZA',
            'trackCount': 23,
            'releaseDate': '2022-12-09T08:00:00Z',
            'collectionExplicitness': 'explicit',
            'collectionViewUrl':
                'https://music.apple.com/us/album/sos/1658650093?uo=4',
          },
        ],
      });
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          sosBody,
          album: 'SOS (Deluxe)',
          artist: 'SZA',
          releaseType: 'Album',
          expectedTrackTotal: 23,
        ),
        ['https://music.apple.com/us/album/sos-deluxe-lana/1794644675?uo=4'],
      );
      expect(
        CatalogScanService.parseItunesAlbumCollectionUrls(
          sosBody,
          album: 'SOS',
          artist: 'SZA',
          releaseType: 'Album',
          expectedTrackTotal: 23,
        ),
        ['https://music.apple.com/us/album/sos/1658650093?uo=4'],
      );

      // 3. Explicit-only Deluxe edition hidden from iTunes search is
      //    discovered via the standard edition's `other-versions` bridge and
      //    uses ONLY the Deluxe edition's own animated artwork.
      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final standardBridgeHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1752214909',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': "Short n' Sweet",
                          'subtitleLinks': [
                            {'title': 'Sabrina Carpenter'},
                          ],
                          'quaternaryTitle': 'Pop · 2024',
                          'trackCount': 12,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailSquare': {'video': 'https://mvod.itunes.apple.com/std/master.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'other-versions - 1752214909',
                      'items': [
                        {
                          'title': "Short n' Sweet (Deluxe)",
                          'showExplicitBadge': true,
                          'trackCount': 17,
                          'contentDescriptor': {'url': 'https://music.apple.com/us/album/short-n-sweet-deluxe/1795512297'},
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      final deluxePageHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1795512297',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': "Short n' Sweet (Deluxe)",
                          'subtitleLinks': [
                            {'title': 'Sabrina Carpenter'},
                          ],
                          'quaternaryTitle': 'Pop · 2025',
                          'trackCount': 17,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailTall': {'video': 'https://mvod.itunes.apple.com/dlx/master.m3u8'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1795512297',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'Taste'},
                        {'title': '15 Minutes'},
                        {'title': 'Busy Woman'},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      const dlxMasterM3u8 = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1800000,RESOLUTION=1080x1440,CODECS="avc1.640028"
dlx_1080.m3u8
''';
      const dlxVariantM3u8 = '''#EXTM3U
#EXT-X-MAP:URI="dlx_1080.mp4",BYTERANGE="512@0"
#EXTINF:5.000,
#EXT-X-BYTERANGE:1024@512
dlx_1080.mp4
#EXT-X-ENDLIST
''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          if (request.url.queryParameters['entity'] == 'album') {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'collectionName': "Short n' Sweet",
                    'artistName': 'Sabrina Carpenter',
                    'trackCount': 12,
                    'releaseDate': '2024-08-23T07:00:00Z',
                    'collectionExplicitness': 'cleaned',
                    'collectionViewUrl': 'https://music.apple.com/us/album/short-n-sweet/1752214909?uo=4',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'resultCount': 0, 'results': []}),
            200,
          );
        }
        if (request.url.toString().contains('/1752214909')) {
          return http.Response.bytes(utf8.encode(standardBridgeHtml), 200);
        }
        if (request.url.toString().contains('/1795512297')) {
          return http.Response.bytes(utf8.encode(deluxePageHtml), 200);
        }
        if (request.url.toString() ==
            'https://mvod.itunes.apple.com/dlx/master.m3u8') {
          return http.Response(dlxMasterM3u8, 200);
        }
        if (request.url.toString() ==
            'https://mvod.itunes.apple.com/dlx/dlx_1080.m3u8') {
          return http.Response(dlxVariantM3u8, 200);
        }
        if (request.url.toString() ==
            'https://mvod.itunes.apple.com/dlx/dlx_1080.mp4') {
          return http.Response.bytes(List<int>.filled(2048, 7), 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final path = await service.scanAppleMusicAnimatedArtwork(
        album: "Short n' Sweet (Deluxe)",
        artist: 'Sabrina Carpenter',
        releaseType: 'Album',
        releaseYear: 2025,
        localTrackCount: 17,
        expectedTrackTotal: 17,
        trackTitles: const ['Taste', '15 Minutes', 'Busy Woman'],
      );
      expect(path, isNotNull);
      final cached = service.getCachedAlbum(
        "Short n' Sweet (Deluxe)",
        'Sabrina Carpenter',
      );
      expect(
        cached?.tallAnimatedArtworkStreamUrl,
        'https://mvod.itunes.apple.com/dlx/dlx_1080.m3u8',
      );
      expect(
        cached?.collectionViewUrl,
        'https://music.apple.com/us/album/short-n-sweet-deluxe/1795512297',
      );
    });

    test('extracts, ranks, and caches official Apple Music 3:4 tall animated artwork alongside square', () async {
      const tallMasterM3u8 = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=486x648,CODECS="avc1.64001f"
tall_480.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=664x886,CODECS="avc1.64001f"
tall_720.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3500000,RESOLUTION=1080x1440,CODECS="hvc1.2.20000000.L123.B0"
tall_1080_hevc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=4200000,RESOLUTION=1080x1440,CODECS="avc1.640028"
tall_1080_avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=14000000,RESOLUTION=2048x2732,CODECS="hvc1.2.20000000.H150.B0"
tall_4k.m3u8
''';
      final base = Uri.parse('https://mvod.itunes.apple.com/tall/master.m3u8');
      final ranked1080 = CatalogScanService.rankMotionVariantUrls(
        tallMasterM3u8,
        baseUri: base,
        quality: 1080,
        preferTall: true,
      );
      expect(
        ranked1080.first,
        'https://mvod.itunes.apple.com/tall/tall_1080_avc.m3u8',
      );
      expect(ranked1080.any((u) => u.contains('tall_4k')), isFalse);

      final ranked720 = CatalogScanService.rankMotionVariantUrls(
        tallMasterM3u8,
        baseUri: base,
        quality: 720,
        preferTall: true,
      );
      expect(
        ranked720.first,
        'https://mvod.itunes.apple.com/tall/tall_720.m3u8',
      );

      final ranked480 = CatalogScanService.rankMotionVariantUrls(
        tallMasterM3u8,
        baseUri: base,
        quality: 480,
        preferTall: true,
      );
      expect(
        ranked480.first,
        'https://mvod.itunes.apple.com/tall/tall_480.m3u8',
      );

      final setup = await makeStorage();
      addTearDown(() async {
        if (await setup.dir.exists()) {
          await setup.dir.delete(recursive: true);
        }
      });

      final albumPageHtml =
          '''<html><script id="serialized-server-data" type="application/json">${jsonEncode({
            'data': [
              {
                'data': {
                  'sections': [
                    {
                      'id': 'album-detail-header-section - 1750307020',
                      'itemKind': 'containerDetailHeaderLockup',
                      'items': [
                        {
                          'title': "Short n' Sweet",
                          'subtitleLinks': [
                            {'title': 'Sabrina Carpenter'},
                          ],
                          'quaternaryTitle': 'Pop · 2024',
                          'trackCount': 12,
                          'videoArtwork': {
                            'dictionary': {
                              'motionDetailSquare': {
                                'previewFrame': {'bgColor': '201008'},
                                'video': 'https://mvod.itunes.apple.com/sq/master.m3u8',
                              },
                            },
                          },
                          'tallVideoArtwork': {
                            'dictionary': {
                              'motionDetailTall': {
                                'previewFrame': {'bgColor': '1a0904'},
                                'video': 'https://mvod.itunes.apple.com/tall/master.m3u8',
                              },
                            },
                          },
                        },
                      ],
                    },
                    {
                      'id': 'track-list - 1750307020',
                      'itemKind': 'trackLockup',
                      'items': [
                        {'title': 'Taste'},
                        {'title': 'Please Please Please'},
                        {'title': 'Espresso'},
                      ],
                    },
                  ],
                },
              },
            ],
          })}</script></html>''';

      const tallVariantM3u8 = '''#EXTM3U
#EXT-X-MAP:URI="tall_1080_avc.mp4",BYTERANGE="512@0"
#EXTINF:5.000,
#EXT-X-BYTERANGE:1024@512
tall_1080_avc.mp4
#EXT-X-ENDLIST
''';

      final client = MockClient((request) async {
        if (request.url.host == 'itunes.apple.com') {
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'collectionName': "Short n' Sweet",
                  'artistName': 'Sabrina Carpenter',
                  'trackCount': 12,
                  'releaseDate': '2024-08-23T07:00:00Z',
                  'collectionExplicitness': 'explicit',
                  'collectionViewUrl': 'https://music.apple.com/us/album/short-n-sweet/1750307020?uo=4',
                },
              ],
            }),
            200,
          );
        }
        final u = request.url.toString();
        if (u.contains('/1750307020')) {
          return http.Response.bytes(utf8.encode(albumPageHtml), 200);
        }
        if (u == 'https://mvod.itunes.apple.com/sq/master.m3u8' ||
            u == 'https://mvod.itunes.apple.com/sq/sq_1080.m3u8' ||
            u == 'https://mvod.itunes.apple.com/sq/sq_1080.mp4') {
          fail('Square animated cover must not be fetched in tall-only mode: $u');
        }
        if (u == 'https://mvod.itunes.apple.com/tall/master.m3u8') {
          return http.Response(tallMasterM3u8, 200);
        }
        if (u == 'https://mvod.itunes.apple.com/tall/tall_1080_avc.m3u8') {
          return http.Response(tallVariantM3u8, 200);
        }
        if (u == 'https://mvod.itunes.apple.com/tall/tall_1080_avc.mp4') {
          return http.Response.bytes(List<int>.filled(6000, 2), 200);
        }
        return http.Response('{}', 404);
      });

      final service = CatalogScanService(setup.storage, client: client);
      final path = await service.scanAppleMusicAnimatedArtwork(
        album: "Short n' Sweet",
        artist: 'Sabrina Carpenter',
        releaseType: 'Album',
        releaseYear: 2024,
        localTrackCount: 12,
        expectedTrackTotal: 12,
        trackTitles: const ['Taste', 'Please Please Please', 'Espresso'],
      );
      expect(path, isNotNull);
      final cached = service.getCachedAlbum(
        "Short n' Sweet",
        'Sabrina Carpenter',
      );
      expect(cached?.animatedArtworkPath, isNull);
      expect(cached?.animatedArtworkStreamUrl, isNull);
      expect(cached?.tallAnimatedArtworkPath, isNotNull);
      expect(File(cached!.tallAnimatedArtworkPath!).existsSync(), isTrue);
      expect(cached.tallAnimatedArtworkPath, contains('am_tall_'));
      expect(
        cached.tallAnimatedArtworkStreamUrl,
        'https://mvod.itunes.apple.com/tall/tall_1080_avc.m3u8',
      );
      expect(cached.tallAnimatedArtworkBgColor, '1a0904');

      // Verify legacy square am_*.mp4/.m3u8 files are automatically purged on
      // trimDownloads while preserving tall am_tall_* animated covers.
      final canvasDir = await setup.storage.canvasCacheDir;
      final legacySqMp4 = File('${canvasDir.path}/am_deadbeef_1080.mp4')
        ..writeAsBytesSync(List<int>.filled(4096, 3));
      final legacySqM3u8 = File('${canvasDir.path}/am_deadbeef_1080.m3u8')
        ..writeAsStringSync('#EXTM3U\nam_deadbeef_1080.mp4\n');
      await setup.storage.trimDownloads({});
      expect(legacySqMp4.existsSync(), isFalse);
      expect(legacySqM3u8.existsSync(), isFalse);
      expect(File(cached.tallAnimatedArtworkPath!).existsSync(), isTrue);
    });

    test(
      'extractAppleMusicArtistVideoCandidates extracts only primary artist header video and rejects mismatches or album leaks',
      () {
        final withVideoHtml =
            '''<html><script id="serialized-server-data">${jsonEncode({
              'data': [
                {
                  'data': {
                    'sections': [
                      {
                        'id':
                            'artists_1065981054_default.marker.ArtistDetailHeader-ArtistDetailHeader',
                        'itemKind': 'artistDetailHeader',
                        'items': [
                          {
                            'title': 'Billie Eilish',
                            'videoArtwork': {
                              'dictionary': {
                                'motionArtistSquare1x1': {
                                  'video':
                                      'https://mvod.itunes.apple.com/artist/billie_sq.m3u8',
                                },
                              },
                            },
                            'wideVideoArtwork': {
                              'dictionary': {
                                'motionArtistWide16x9': {
                                  'video':
                                      'https://mvod.itunes.apple.com/artist/billie_wide.m3u8',
                                },
                                'motionArtistFullscreen16x9': {
                                  'video':
                                      'https://mvod.itunes.apple.com/artist/billie_fs.m3u8',
                                },
                              },
                            },
                          },
                        ],
                      },
                      {
                        'id': 'latest-release-section',
                        'itemKind': 'lockup',
                        'items': [
                          {
                            'title': 'Some Album',
                            'videoArtwork': {
                              'video':
                                  'https://mvod.itunes.apple.com/album/leak.m3u8',
                            },
                          },
                        ],
                      },
                    ],
                  },
                },
              ],
            })}</script></html>''';

        final extracted =
            CatalogScanService.extractAppleMusicArtistVideoCandidates(
              withVideoHtml,
              artist: 'Billie Eilish',
            );
        expect(extracted.artistMatched, isTrue);
        expect(extracted.squareMasterUrls, [
          'https://mvod.itunes.apple.com/artist/billie_sq.m3u8',
        ]);
        expect(extracted.wideMasterUrls, [
          'https://mvod.itunes.apple.com/artist/billie_fs.m3u8',
          'https://mvod.itunes.apple.com/artist/billie_wide.m3u8',
        ]);

        // Wrong artist name (homonym safety) must be rejected.
        final wrongArtist =
            CatalogScanService.extractAppleMusicArtistVideoCandidates(
              withVideoHtml,
              artist: 'Different Artist',
            );
        expect(wrongArtist.artistMatched, isFalse);
        expect(wrongArtist.squareMasterUrls, isEmpty);
        expect(wrongArtist.wideMasterUrls, isEmpty);

        // Artist with videoArtwork: null must NOT leak album motion URLs from
        // lower sections on the page.
        final noVideoHtml =
            '''<html><script id="serialized-server-data">${jsonEncode({
              'data': [
                {
                  'data': {
                    'sections': [
                      {
                        'id':
                            'artists_159260351_default.marker.ArtistDetailHeader-ArtistDetailHeader',
                        'itemKind': 'artistDetailHeader',
                        'items': [
                          {
                            'title': 'Taylor Swift',
                            'videoArtwork': null,
                            'wideVideoArtwork': null,
                          },
                        ],
                      },
                      {
                        'id': 'essential-albums',
                        'itemKind': 'albumLockup',
                        'items': [
                          {
                            'videoArtwork': {
                              'video':
                                  'https://mvod.itunes.apple.com/album/lover_cover.m3u8',
                            },
                          },
                        ],
                      },
                    ],
                  },
                },
              ],
            })}</script></html>''';

        final noVideo =
            CatalogScanService.extractAppleMusicArtistVideoCandidates(
              noVideoHtml,
              artist: 'Taylor Swift',
            );
        expect(noVideo.artistMatched, isTrue);
        expect(noVideo.squareMasterUrls, isEmpty);
        expect(noVideo.wideMasterUrls, isEmpty);
      },
    );

    test(
      'rankArtistVideoVariantUrls picks 1080p SDR AVC moderate-bitrate variant for square and wide',
      () {
        const squareMaster = '''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=5119450,VIDEO-RANGE=SDR,CODECS="avc1.640020",RESOLUTION=1080x1080
sq_1080_hi.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=3913082,VIDEO-RANGE=SDR,CODECS="avc1.640020",RESOLUTION=1080x1080
sq_1080_mid.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=2800000,VIDEO-RANGE=PQ,CODECS="avc1.640020",RESOLUTION=1080x1080
sq_1080_hdr.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=2100000,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.L123.B0",RESOLUTION=1080x1080
sq_1080_hevc.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=2867534,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=960x960
sq_960.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=12000000,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.H150.B0",RESOLUTION=2160x2160
sq_4k.m3u8
''';
        final rankedSq = CatalogScanService.rankArtistVideoVariantUrls(
          squareMaster,
          baseUri: Uri.parse('https://mvod.itunes.apple.com/a/master.m3u8'),
          preferWide: false,
        );
        expect(
          rankedSq.first,
          'https://mvod.itunes.apple.com/a/sq_1080_mid.m3u8',
        );
        expect(rankedSq, isNot(contains(endsWith('sq_4k.m3u8'))));

        const wideMaster = '''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=10003623,VIDEO-RANGE=SDR,CODECS="avc1.640028",RESOLUTION=1920x1080
w_1080_hi.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=3912133,VIDEO-RANGE=SDR,CODECS="avc1.640028",RESOLUTION=1920x1080
w_1080_mid.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=2953350,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=1280x720
w_720.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=20708502,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.H150.B0",RESOLUTION=3840x2160
w_4k.m3u8
''';
        final rankedWide = CatalogScanService.rankArtistVideoVariantUrls(
          wideMaster,
          baseUri: Uri.parse('https://mvod.itunes.apple.com/w/master.m3u8'),
          preferWide: true,
        );
        expect(
          rankedWide.first,
          'https://mvod.itunes.apple.com/w/w_1080_mid.m3u8',
        );
        expect(rankedWide, isNot(contains(endsWith('w_4k.m3u8'))));

        // Strict 1080p hard cap: master playlists offering ONLY >1080p streams
        // (1440p / 4K) must return empty rather than exceeding 1080p.
        const above1080Only = '''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=12000000,VIDEO-RANGE=SDR,CODECS="avc1.640028",RESOLUTION=2560x1440
w_1440.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=20000000,VIDEO-RANGE=SDR,CODECS="hvc1.2.20000000.H150.B0",RESOLUTION=3840x2160
w_4k.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=15000000,VIDEO-RANGE=SDR,CODECS="avc1.640028",RESOLUTION=2160x2160
sq_4k.m3u8
''';
        expect(
          CatalogScanService.rankArtistVideoVariantUrls(
            above1080Only,
            preferWide: false,
          ),
          isEmpty,
        );
        expect(
          CatalogScanService.rankArtistVideoVariantUrls(
            above1080Only,
            preferWide: true,
          ),
          isEmpty,
        );
      },
    );

    test(
      'scanArtistVideoProfile streams only, never saves video files to storage, and works with cache disabled',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });
        // Even with offline media cache disabled, stream-only URL discovery
        // must succeed without writing any media bytes to disk.
        await setup.storage.saveCacheLimit(-1);

        final artistHtml =
            '''<html><script id="serialized-server-data">${jsonEncode({
              'data': [
                {
                  'data': {
                    'sections': [
                      {
                        'id':
                            'artists_1065981054_default.marker.ArtistDetailHeader-ArtistDetailHeader',
                        'itemKind': 'artistDetailHeader',
                        'items': [
                          {
                            'title': 'Billie Eilish',
                            'videoArtwork': {
                              'dictionary': {
                                'motionArtistSquare1x1': {
                                  'video':
                                      'https://mvod.itunes.apple.com/artist/sq_master.m3u8',
                                },
                              },
                            },
                            'wideVideoArtwork': {
                              'dictionary': {
                                'motionArtistFullscreen16x9': {
                                  'video':
                                      'https://mvod.itunes.apple.com/artist/wide_master.m3u8',
                                },
                              },
                            },
                          },
                        ],
                      },
                    ],
                  },
                },
              ],
            })}</script></html>''';

        var httpRequests = 0;
        final client = MockClient((request) async {
          httpRequests++;
          final u = request.url.toString();
          if (u.endsWith('.mp4')) {
            fail('Artist video profile must NEVER download .mp4 media: $u');
          }
          if (request.url.host == 'itunes.apple.com') {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'artistName': 'Billie Eilish',
                    'primaryGenreName': 'Alternative',
                    'artistLinkUrl':
                        'https://music.apple.com/us/artist/billie-eilish/1065981054?uo=4',
                  },
                ],
              }),
              200,
            );
          }
          if (u.contains('/1065981054')) {
            return http.Response.bytes(utf8.encode(artistHtml), 200);
          }
          if (u == 'https://mvod.itunes.apple.com/artist/sq_master.m3u8') {
            return http.Response('''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=3900000,VIDEO-RANGE=SDR,CODECS="avc1.640020",RESOLUTION=1080x1080
sq_1080.m3u8
''', 200);
          }
          if (u == 'https://mvod.itunes.apple.com/artist/sq_1080.m3u8') {
            return http.Response('''#EXTM3U
#EXT-X-MAP:URI="sq_1080.mp4",BYTERANGE="512@0"
#EXTINF:3.5,
sq_1080.mp4
#EXT-X-ENDLIST
''', 200);
          }
          if (u == 'https://mvod.itunes.apple.com/artist/wide_master.m3u8') {
            return http.Response('''#EXTM3U
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=3900000,VIDEO-RANGE=SDR,CODECS="avc1.640028",RESOLUTION=1920x1080
wide_1080.m3u8
''', 200);
          }
          if (u == 'https://mvod.itunes.apple.com/artist/wide_1080.m3u8') {
            return http.Response('''#EXTM3U
#EXT-X-MAP:URI="wide_1080.mp4",BYTERANGE="512@0"
#EXTINF:3.5,
wide_1080.mp4
#EXT-X-ENDLIST
''', 200);
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final res = await service.scanArtistVideoProfile(
          artist: 'Billie Eilish',
        );
        expect(res, isNotNull);
        expect(res!.videoProfileChecked, isTrue);
        expect(
          res.videoProfileStreamUrl,
          'https://mvod.itunes.apple.com/artist/sq_1080.m3u8',
        );
        expect(
          res.videoProfileWideStreamUrl,
          'https://mvod.itunes.apple.com/artist/wide_1080.m3u8',
        );

        // Zero video media files may exist anywhere under app documents dir.
        final savedMediaFiles = setup.dir
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) => f.path.endsWith('.mp4') || f.path.endsWith('.m3u8'),
            )
            .toList();
        expect(savedMediaFiles, isEmpty);

        // Second call hits JSON cache without issuing any network requests.
        final countAfterFirst = httpRequests;
        final cachedAgain = await service.scanArtistVideoProfile(
          artist: 'Billie Eilish',
        );
        expect(httpRequests, countAfterFirst);
        expect(
          cachedAgain?.videoProfileStreamUrl,
          'https://mvod.itunes.apple.com/artist/sq_1080.m3u8',
        );

        // JSON sanitization rejects any non-https local file path.
        final sanitized = ArtistGenreResult.fromJson({
          ...res.toJson(),
          'videoProfileStreamUrl': '/data/local/artist.mp4',
          'videoProfileWideStreamUrl': 'file:///tmp/wide.m3u8',
        });
        expect(sanitized.videoProfileStreamUrl, isNull);
        expect(sanitized.videoProfileWideStreamUrl, isNull);
      },
    );
  });
}
