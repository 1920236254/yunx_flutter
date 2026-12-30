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
    expect(
      response.headers.value('content-disposition'),
      contains('attachment;'),
    );
    final downloaded = await response.fold<List<int>>(
      <int>[],
      (buffer, chunk) => buffer..addAll(chunk),
    );
    expect(downloaded, bytes);

    await server.stop();
    expect(server.isRunning, isFalse);
    await expectLater(
      client.getUrl(uri).then((request) => request.close()),
      throwsA(anyOf(isA<SocketException>(), isA<HttpException>())),
    );
  });
}
