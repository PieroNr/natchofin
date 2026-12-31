import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/services/holyarrs/holyarrs_row_titles.dart';

void main() {
  setUp(() => LocaleSettings.setLocale(AppLocale.fr));
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));

  test('known rows are translated', () {
    expect(holyArrsRowTitle('trending', 'Trending this week everywhere'), 'Tendances de la semaine');
    expect(holyArrsRowTitle('np_top_movies', 'Top 10 new movies'), 'Top 10 des nouveaux films');
  });

  test('a row about one title keeps that title', () {
    expect(holyArrsRowTitle('because_have', 'Because you have Together'), 'Parce que vous avez Together');
  });

  test('an unknown row keeps the server title', () {
    expect(holyArrsRowTitle('something_new', 'Something new'), 'Something new');
  });
}
