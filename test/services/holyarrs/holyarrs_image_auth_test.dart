import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/services/holyarrs/holyarrs_catalog_mapper.dart';
import 'package:natchofin/services/holyarrs/holyarrs_image_auth.dart';

void main() {
  tearDown(HolyArrsImageAuth.clear);

  test('the session cookie goes to HolyArrs images only', () {
    HolyArrsImageAuth.update(baseUrl: 'https://media.invalid:8443', cookieName: 'holyarrs_session_8443', cookie: 'abc');

    expect(HolyArrsImageAuth.headersFor('https://media.invalid:8443/api/v1/artwork/x.jpg'), {
      'Cookie': 'holyarrs_session_8443=abc',
    });
    expect(HolyArrsImageAuth.headersFor('https://image.tmdb.org/t/p/w342/x.jpg'), isEmpty);
    expect(HolyArrsImageAuth.headersFor('https://media.invalid/api/v1/artwork/x.jpg'), isEmpty);
    expect(HolyArrsImageAuth.headersFor('https://media.invalid:8443.evil.test/api/v1/artwork/x.jpg'), isEmpty);
  });

  test('no cookie once signed out', () {
    HolyArrsImageAuth.update(baseUrl: 'https://media.invalid:8443', cookieName: 'holyarrs_session', cookie: 'abc');
    HolyArrsImageAuth.clear();
    expect(HolyArrsImageAuth.headersFor('https://media.invalid:8443/api/v1/artwork/x.jpg'), isEmpty);
  });

  test('relative HolyArrs artwork becomes an absolute address', () {
    final item = holyArrsItem({
      'tmdb_id': '6',
      'kind': 'movie',
      'name': 'Dune: Part Three',
      'poster': '/api/v1/artwork/3f31.jpg',
    }, baseUrl: 'https://media.invalid:8443');
    expect(item!.posterUrl, 'https://media.invalid:8443/api/v1/artwork/3f31.jpg');

    final suggest = holyArrsSuggestItem({
      'kind': 'movie',
      'name': 'Dune: Part Three',
      'tmdb': '6',
      'art': '/api/v1/artwork/3f31.jpg',
    }, baseUrl: 'https://media.invalid:8443');
    expect(suggest!.posterUrl, 'https://media.invalid:8443/api/v1/artwork/3f31.jpg');
  });
}
