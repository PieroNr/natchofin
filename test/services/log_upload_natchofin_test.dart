import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:natchofin/services/log_upload_service.dart';
import 'package:natchofin/utils/media_server_http_client.dart';

void main() {
  test('diagnostics never leave for the Natchofin log relay', () async {
    var requests = 0;
    final client = MediaServerHttpClient(
      client: MockClient((request) async {
        requests++;
        return http.Response('{"id":"x"}', 200, headers: {'content-type': 'application/json'});
      }),
    );

    await expectLater(uploadDiagnosticText('payload', client: client), throwsStateError);
    expect(requests, 0);
  });
}
