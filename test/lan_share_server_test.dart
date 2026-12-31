import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yunx/data/download/lan_share_server.dart';

void main() {
  test('局域网文件服务可通过 HTTP 下载真实文件并在停止后关闭', () async {
    final temp = await Directory.systemTemp.createTemp('yunx-lan-share-test-');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final source = File(p.join(temp.path, '资料.apk'));
    final bytes = List<int>.generate(64 * 1024, (i) => i % 251);
    await source.writeAsBytes(bytes);

    final server = LanShareServer(bindAddress: InternetAddress.loopbackIPv4);
    final url = await server.start(path: source.path, fileName: '资料.apk');
    addTearDown(server.stop);
    expect(server.isRunning, isTrue);
    expect(url, startsWith('http://127.0.0.1:'));

    final uri = Uri.parse(url);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(uri);
    final response = await request.close();
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.contentLength, bytes.length);
    expect(response.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
    expect(
      response.headers.value('content-disposition'),
      contains('attachment;'),
    );
    final downloaded = await response.fold<List<int>>(
      <int>[],
      (buffer, chunk) => buffer..addAll(chunk),
    );
    expect(downloaded, bytes);

    final headReq = await client.headUrl(uri);
    final headResp = await headReq.close();
    await headResp.drain<void>();
    expect(headResp.statusCode, HttpStatus.ok);
    expect(headResp.headers.contentLength, bytes.length);

    await server.stop();
    expect(server.isRunning, isFalse);
    await expectLater(
      client.getUrl(uri).then((request) => request.close()),
      throwsA(anyOf(isA<SocketException>(), isA<HttpException>())),
    );
  });

  test('局域网文件服务支持 Range 206、后缀范围与 416', () async {
    final temp = await Directory.systemTemp.createTemp('yunx-lan-range-test-');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final source = File(p.join(temp.path, 'video.mp4'));
    final bytes = List<int>.generate(1000, (i) => i % 251);
    await source.writeAsBytes(bytes);

    final server = LanShareServer(bindAddress: InternetAddress.loopbackIPv4);
    final url = await server.start(path: source.path, fileName: 'video.mp4');
    addTearDown(server.stop);
    final uri = Uri.parse(url);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    Future<({HttpClientResponse response, List<int> body})> getRange(
      String range,
    ) async {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.rangeHeader, range);
      final response = await request.close();
      final body = await response.fold<List<int>>(
        <int>[],
        (buffer, chunk) => buffer..addAll(chunk),
      );
      return (response: response, body: body);
    }

    final middle = await getRange('bytes=100-199');
    expect(middle.response.statusCode, HttpStatus.partialContent);
    expect(middle.response.headers.contentLength, 100);
    expect(
      middle.response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 100-199/1000',
    );
    expect(middle.response.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
    expect(middle.body, bytes.sublist(100, 200));

    final suffix = await getRange('bytes=-10');
    expect(suffix.response.statusCode, HttpStatus.partialContent);
    expect(suffix.body, bytes.sublist(990));
    expect(
      suffix.response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 990-999/1000',
    );

    final openEnded = await getRange('bytes=980-');
    expect(openEnded.response.statusCode, HttpStatus.partialContent);
    expect(openEnded.body, bytes.sublist(980));
    expect(openEnded.response.headers.contentLength, 20);

    final clamped = await getRange('bytes=990-9999');
    expect(clamped.response.statusCode, HttpStatus.partialContent);
    expect(clamped.body, bytes.sublist(990));
    expect(
      clamped.response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 990-999/1000',
    );

    final invalid = await getRange('bytes=5000-6000');
    expect(invalid.response.statusCode, HttpStatus.requestedRangeNotSatisfiable);
    expect(
      invalid.response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes */1000',
    );
    expect(invalid.body, isEmpty);
  });
}