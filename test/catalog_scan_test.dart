import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazu_music/services/catalog_scan_service.dart';
import 'package:kazu_music/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
              '<html><head><meta property="og:image" content="https://is1-ssl.mzstatic.com/image/thumb/Features/123/400x400bb.jpg"></head></html>',
              200,
            );
          }
          if (request.url.host == 'is1-ssl.mzstatic.com') {
            expect(request.url.path, contains('1000x1000cc.jpg'));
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
        if (request.url.path == '/test/480_avc.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="motion_selected.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
motion_selected.mp4
#EXT-X-ENDLIST
''', 200);
        }
        if (request.url.path == '/test/768_avc.m3u8') {
          return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="motion_768x768-.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
motion_768x768-.mp4
#EXT-X-ENDLIST
''', 200);
        }
        if (request.url.path == '/test/motion_768x768-.mp4' ||
            request.url.path == '/test/motion_selected.mp4') {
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
      expect(m3u8Text, contains('am_'));
      expect(m3u8Text, isNot(contains('motion_768x768-.mp4')));

      final cached = service.getCachedAlbum('After Hours', 'The Weeknd');
      expect(cached?.animatedArtworkChecked, isTrue);
      expect(cached?.animatedArtworkPath, path);
      expect(
        cached?.animatedArtworkStreamUrl,
        'https://mvod.itunes.apple.com/test/768_avc.m3u8',
      );
      expect(
        cached?.animatedArtworkVersion,
        CatalogScanService.currentAnimatedArtworkVersion,
      );
      expect(CatalogScanService.needsAnimatedArtworkRefresh(cached), isFalse);

      for (final (quality, variant) in [(480, '480_avc'), (720, '480_avc')]) {
        await setup.storage.saveAnimatedArtworkQuality(quality);
        final updatedPath = await service.scanAppleMusicAnimatedArtwork(
          album: 'After Hours',
          artist: 'The Weeknd',
        );
        expect(updatedPath, isNotNull);
        expect(updatedPath, isNot(path));
        final updated = service.getCachedAlbum('After Hours', 'The Weeknd')!;
        expect(updated.animatedArtworkQuality, quality);
        expect(updated.animatedArtworkStreamUrl, endsWith('/$variant.m3u8'));
        expect(
          CatalogScanService.needsAnimatedArtworkRefresh(
            updated,
            quality: quality,
          ),
          isFalse,
        );
        expect(
          AlbumScanResult.fromJson(updated.toJson()).animatedArtworkQuality,
          quality,
        );
      }
      await setup.storage.saveAnimatedArtworkQuality(2160);
      expect(setup.storage.loadAnimatedArtworkQuality(), 1080);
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
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=768x768
https://mvod.itunes.apple.com/test/768_avc.m3u8
''', 200);
          }
          if (request.url.path == '/test/768_avc.m3u8') {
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
        expect(collabLookup?.animatedArtworkPath, deluxePath);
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

    test('selects 3:4 tall motion variant when preferTall is enabled and 1:1 when disabled',
        () {
      const html = '''
        <script>
          {"sq":"https://mvod.itunes.apple.com/test/1x1_square.m3u8",
           "tall":"https://mvod.itunes.apple.com/test/3x4_tall.m3u8"}
        </script>
      ''';
      final squareOrder = CatalogScanService.extractAppleMusicMotionPlaylistUrls(
        html,
        preferTall: false,
      );
      final tallOrder = CatalogScanService.extractAppleMusicMotionPlaylistUrls(
        html,
        preferTall: true,
      );
      expect(squareOrder.first, contains('1x1_square'));
      expect(tallOrder.first, contains('3x4_tall'));

      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=1080x1080
https://mvod.itunes.apple.com/test/square_1080.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,CODECS="avc1.64001f",RESOLUTION=1080x1440
https://mvod.itunes.apple.com/test/tall_1080x1440.m3u8
''';
      final sqRanked = CatalogScanService.rankMotionVariantUrls(
        master,
        preferTall: false,
      );
      final tallRanked = CatalogScanService.rankMotionVariantUrls(
        master,
        preferTall: true,
      );
      expect(sqRanked.first, contains('square_1080'));
      expect(tallRanked.first, contains('tall_1080x1440'));
    });

    test(
      'scans opaque UUID motionDetailTall 3:4 stream instead of square when tallArtwork is enabled',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        await setup.storage.saveTallArtwork(true);
        await setup.storage.saveAnimatedArtworkQuality(1080);

        final fakeMp4 = List<int>.filled(8192, 0x42);
        String? requestedMp4Path;
        final client = MockClient((request) async {
          if (request.url.host == 'itunes.apple.com' &&
              request.url.queryParameters['entity'] == 'album') {
            return http.Response(
              jsonEncode({
                'resultCount': 1,
                'results': [
                  {
                    'collectionName': 'Blonde',
                    'artistName': 'Frank Ocean',
                    'trackCount': 17,
                    'primaryGenreName': 'R&B/Soul',
                    'collectionViewUrl':
                        'https://music.apple.com/us/album/blonde/1146195596',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'music.apple.com') {
            return http.Response(
              '<html><script>{"motionDetailSquare":{"video":"https://mvod.itunes.apple.com/uuid/aaaa1111.m3u8"},"motionDetailTall":{"video":"https://mvod.itunes.apple.com/uuid/bbbb2222.m3u8"}}</script></html>',
              200,
            );
          }
          if (request.url.path == '/uuid/aaaa1111.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001f",RESOLUTION=1080x1080
https://mvod.itunes.apple.com/uuid/sq_variant.m3u8
''', 200);
          }
          if (request.url.path == '/uuid/bbbb2222.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2800000,CODECS="avc1.64001f",RESOLUTION=1080x1440
https://mvod.itunes.apple.com/uuid/tall_variant.m3u8
''', 200);
          }
          if (request.url.path == '/uuid/sq_variant.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="sq_asset.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
sq_asset.mp4
#EXT-X-ENDLIST
''', 200);
          }
          if (request.url.path == '/uuid/tall_variant.m3u8') {
            return http.Response('''
#EXTM3U
#EXT-X-MAP:URI="tall_asset.mp4",BYTERANGE="896@0"
#EXT-X-BYTERANGE:4000@896
tall_asset.mp4
#EXT-X-ENDLIST
''', 200);
          }
          if (request.url.path.endsWith('.mp4')) {
            requestedMp4Path = request.url.path;
            return http.Response.bytes(fakeMp4, 200);
          }
          return http.Response('{}', 404);
        });

        final service = CatalogScanService(setup.storage, client: client);
        final path = await service.scanAppleMusicAnimatedArtwork(
          album: 'Blonde',
          artist: 'Frank Ocean',
        );

        expect(path, isNotNull);
        expect(path, contains('_tall.m3u8'));
        expect(requestedMp4Path, '/uuid/tall_asset.mp4');
      },
    );

    test(
      'rejects same-name albums from different artists, wrong release years, or wrong release types',
      () {
        final body = jsonEncode({
          'resultCount': 4,
          'results': [
            {
              'collectionName': '1989',
              'artistName': 'Other Artist',
              'trackCount': 13,
              'releaseDate': '2014-10-27T07:00:00Z',
              'collectionViewUrl': 'https://music.apple.com/us/album/1989/111',
            },
            {
              'collectionName': "1989 (Taylor's Version)",
              'artistName': 'Taylor Swift',
              'trackCount': 21,
              'releaseDate': '2023-10-27T07:00:00Z',
              'collectionViewUrl':
                  'https://music.apple.com/us/album/1989-taylors-version/222',
            },
            {
              'collectionName': '1989 - Single',
              'artistName': 'Taylor Swift',
              'trackCount': 1,
              'releaseDate': '2014-10-27T07:00:00Z',
              'collectionViewUrl':
                  'https://music.apple.com/us/album/1989-single/333',
            },
            {
              'collectionName': '1989',
              'artistName': 'Taylor Swift',
              'trackCount': 13,
              'releaseDate': '2014-10-27T07:00:00Z',
              'collectionViewUrl': 'https://music.apple.com/us/album/1989/444',
            },
          ],
        });

        final urls = CatalogScanService.parseItunesAlbumCollectionUrls(
          body,
          album: '1989',
          artist: 'Taylor Swift',
          releaseYear: 2014,
          releaseType: 'Album',
          trackCount: 13,
        );

        expect(urls, hasLength(1));
        expect(urls.single, endsWith('/444'));
      },
    );

    test(
      'clearAlbumAnimatedArtwork persists disabled state across layout and quality switches',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        await setup.storage.saveTallArtwork(false);
        await setup.storage.saveAnimatedArtworkQuality(1080);

        final service = CatalogScanService(
          setup.storage,
          client: MockClient((_) async => http.Response('', 500)),
        );

        await service.clearAlbumAnimatedArtwork('Blonde', 'Frank Ocean');

        final cached = service.getCachedAlbum('Blonde', 'Frank Ocean');
        expect(cached, isNotNull);
        expect(cached!.animatedArtworkDisabled, isTrue);

        // Switching layout (Standard <-> Minimal) or quality must NOT trigger a refresh.
        expect(
          CatalogScanService.needsAnimatedArtworkRefresh(
            cached,
            quality: 1080,
            tall: false,
          ),
          isFalse,
        );
        expect(
          CatalogScanService.needsAnimatedArtworkRefresh(
            cached,
            quality: 1080,
            tall: true,
          ),
          isFalse,
        );
        expect(
          CatalogScanService.needsAnimatedArtworkRefresh(
            cached,
            quality: 720,
            tall: true,
          ),
          isFalse,
        );

        // Background/auto scan respects the disabled flag.
        await setup.storage.saveTallArtwork(true);
        final autoRescan = await service.scanAppleMusicAnimatedArtwork(
          album: 'Blonde',
          artist: 'Frank Ocean',
          forceRefresh: true,
        );
        expect(autoRescan, isNull);
      },
    );

    test(
      'pruneUnusedAnimatedArtworkBundles and clearAllAnimatedArtworkCache free am_* files without touching custom canvases or disabled flags',
      () async {
        final setup = await makeStorage();
        addTearDown(() async {
          if (await setup.dir.exists()) {
            await setup.dir.delete(recursive: true);
          }
        });

        final service = CatalogScanService(
          setup.storage,
          client: MockClient((_) async => http.Response('', 500)),
        );

        final canvasDir = await setup.storage.canvasCacheDir;
        final sqFile = File('${canvasDir.path}/am_abc123_1080.mp4')
          ..writeAsBytesSync(List<int>.filled(4096, 1));
        final tallFile = File('${canvasDir.path}/am_abc123_1080_tall.mp4')
          ..writeAsBytesSync(List<int>.filled(8192, 2));
        final customFile = File('${canvasDir.path}/custom_album_1.mp4')
          ..writeAsBytesSync(List<int>.filled(2048, 3));

        // Switching to tall 1080p prunes square am_* file, keeps tall + custom.
        final pruned = await service.pruneUnusedAnimatedArtworkBundles(
          quality: 1080,
          tall: true,
        );
        expect(pruned, 4096);
        expect(sqFile.existsSync(), isFalse);
        expect(tallFile.existsSync(), isTrue);
        expect(customFile.existsSync(), isTrue);

        // Disabled album stays disabled even after clearing cache.
        await service.clearAlbumAnimatedArtwork('Blonde', 'Frank Ocean');
        final freed = await service.clearAllAnimatedArtworkCache();
        expect(freed, 8192);
        expect(tallFile.existsSync(), isFalse);
        expect(customFile.existsSync(), isTrue);
        expect(
          service.getCachedAlbum('Blonde', 'Frank Ocean')?.animatedArtworkDisabled,
          isTrue,
        );
      },
    );
  });
}
