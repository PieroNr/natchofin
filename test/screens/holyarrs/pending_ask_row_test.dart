import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/screens/holyarrs/pending_ask_row.dart';
import 'package:natchofin/services/holyarrs/holyarrs_asks.dart';

void main() {
  setUpAll(() => LocaleSettings.setLocale(AppLocale.fr));

  HolyArrsPendingAsk parse(Map<String, dynamic> json) => HolyArrsPendingAsk.fromJson({
    'id': 17,
    'name': 'Dune',
    'kind': 'movie',
    'state': 'asked',
    'year': 2021,
    'asked_by': {'id': 8, 'name': 'Popeye'},
    'people': [
      {'id': 8, 'name': 'Popeye'},
    ],
    ...json,
  })!;

  test('a movie: who, what and the quality', () {
    expect(pendingAskDetails(parse({'four_k': true})), 'Popeye · Film · 4K');
    expect(pendingAskDetails(parse({'quality': 'standard'})), 'Popeye · Film · Standard');
  });

  test('a show names the seasons, and joined people are counted', () {
    final ask = parse({
      'kind': 'show',
      'seasons': [1, 2],
      'people': [
        {'id': 8},
        {'id': 3},
      ],
    });
    expect(pendingAskDetails(ask), 'Popeye (+1) · Série, saisons 1, 2 · Standard');
    expect(pendingAskDetails(parse({'kind': 'show'})), 'Popeye · Série, série entière · Standard');
    expect(
      pendingAskDetails(
        parse({
          'kind': 'show',
          'seasons': [3],
        }),
      ),
      'Popeye · Série, saison 3 · Standard',
    );
  });

  test('only waiting movie and show requests are kept', () {
    expect(HolyArrsPendingAsk.fromJson({'id': 1, 'name': 'X', 'kind': 'movie', 'state': 'approved'}), isNull);
    expect(HolyArrsPendingAsk.fromJson({'id': 1, 'name': 'X', 'kind': 'artist', 'state': 'asked'}), isNull);
    expect(parse({'note': '  merci  '}).note, 'merci');
    expect(parse({'poster': ''}).poster, isNull);
  });
}
