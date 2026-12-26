import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dsh_app/eva/eva_splash_catalog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Bundle extends CachingAssetBundle {
  _Bundle(this.body);

  final String body;

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(Uint8List.fromList(utf8.encode(body)));
}

void main() {
  group('parseEvaSplashManifest', () {
    test('keeps bundled animations and https mirrors, skips invalid entries', () {
      final list = parseEvaSplashManifest(
        jsonEncode({
          'version': 1,
          'items': [
            {'id': 'builtin', 'title': '内置动图', 'asset': 'assets/eva/a.gif', 'preview': 'assets/eva/a.jpg'},
            {
              'id': 'online',
              'title': '在线资源',
              'kind': 'image',
              'urls': ['https://a.example/x.jpg', 'http://b.example/x.jpg', 'https://a.example/x.jpg'],
            },
            {
              'id': 'insecure',
              'title': 'bad',
              'urls': ['http://insecure.example/x.gif'],
            },
            {'id': 'builtin', 'title': '重复 id', 'asset': 'assets/eva/b.gif'},
            {'id': 'escape', 'title': '越界资源', 'asset': 'assets/../x.gif'},
            {'id': 'Bad_Id', 'title': '非法 id', 'asset': 'assets/eva/e.gif'},
          ],
        }),
      );
      expect(list.map((e) => e.id), ['builtin', 'online']);
      expect(list[0].builtIn, isTrue);
      expect(list[0].kind, EvaSplashKind.animation);
      expect(list[0].previewSource, 'assets/eva/a.jpg');
      expect(list[1].builtIn, isFalse);
      expect(list[1].kind, EvaSplashKind.image);
      expect(list[1].urls.single.toString(), 'https://a.example/x.jpg');
    });

    test('rejects a bad document', () {
      expect(() => parseEvaSplashManifest('not json'), throwsFormatException);
      expect(() => parseEvaSplashManifest(jsonEncode({'version': 2, 'items': []})), throwsFormatException);
      expect(() => parseEvaSplashManifest(jsonEncode({'version': 1})), throwsFormatException);
    });
  });

  group('EvaSplashCatalog', () {
    const remote = '{"version":1,"items":[{"id":"remote","title":"远端","urls":["https://a.example/x.gif"]}]}';
    const bundled = '{"version":1,"items":[{"id":"bundled","title":"内置","asset":"assets/eva/a.gif"}]}';
    const json = {'content-type': 'application/json; charset=utf-8'};

    test('uses the remote feed when it answers', () async {
      final catalog = EvaSplashCatalog(
        feeds: [Uri.parse('https://feed.example/eva-splash.json')],
        clientFactory: () => MockClient((_) async => http.Response(remote, 200, headers: json)),
        bundle: _Bundle(bundled),
      );
      final list = await catalog.load();
      expect(list.single.id, 'remote');
    });

    test('falls back to the bundled copy when every feed fails or is empty', () async {
      final failing = EvaSplashCatalog(
        feeds: [Uri.parse('https://feed.example/eva-splash.json')],
        clientFactory: () => MockClient((_) async => http.Response('nope', 503)),
        bundle: _Bundle(bundled),
      );
      expect((await failing.load()).single.id, 'bundled');

      final empty = EvaSplashCatalog(
        feeds: [Uri.parse('https://feed.example/eva-splash.json')],
        clientFactory: () => MockClient((_) async => http.Response('{"version":1,"items":[]}', 200, headers: json)),
        bundle: _Bundle(bundled),
      );
      expect((await empty.load()).single.id, 'bundled');
    });
  });

  group('downloadEvaSplashResource', () {
    final payload = List<int>.generate(64, (i) => i);
    final digest = crypto.sha256.convert(payload).toString();
    late HttpServer server;
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('eva_splash_test');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (request.uri.path == '/good') {
          request.response.add(payload);
        } else if (request.uri.path == '/bad') {
          request.response.statusCode = 500;
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (temp.existsSync()) await temp.delete(recursive: true);
    });

    Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

    test('verifies size and sha256, then leaves cleanup to the caller', () async {
      final resource = EvaSplashResource(
        id: 'test',
        title: '测试',
        urls: [url('/good')],
        bytes: payload.length,
        sha256: digest,
      );
      var progress = 0;
      final file = await downloadEvaSplashResource(
        resource: resource,
        directory: temp,
        onProgress: (received, _) => progress = received,
      );
      expect(await file.readAsBytes(), payload);
      expect(progress, payload.length);
      await file.delete();
    });

    test('tries the next mirror after a failed one', () async {
      final resource = EvaSplashResource(id: 'test', title: '测试', urls: [url('/bad'), url('/good')]);
      final file = await downloadEvaSplashResource(resource: resource, directory: temp);
      expect(await file.readAsBytes(), payload);
      await file.delete();
    });

    test('rejects a hash or size mismatch and removes the temporary file', () async {
      final hashBad = EvaSplashResource(
        id: 'test',
        title: '测试',
        urls: [url('/good')],
        sha256: List.filled(64, '0').join(),
      );
      await expectLater(
        downloadEvaSplashResource(resource: hashBad, directory: temp),
        throwsA(isA<EvaSplashDownloadException>().having((e) => e.code, 'code', 'hash')),
      );
      final sizeBad = EvaSplashResource(id: 'test', title: '测试', urls: [url('/good')], bytes: 1);
      await expectLater(
        downloadEvaSplashResource(resource: sizeBad, directory: temp),
        throwsA(isA<EvaSplashDownloadException>().having((e) => e.code, 'code', 'size')),
      );
      expect(temp.listSync(), isEmpty);
    });
  });
}
