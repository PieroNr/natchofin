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

  test('les rangées de circonstance sont traduites d\'après leur type', () {
    expect(holyArrsRowTitle('household', 'For the late hours'), 'Populaire chez vous');
    expect(holyArrsRowTitle('hidden', "New Year's comedy"), 'Pépites méconnues');
    expect(
      holyArrsRowTitle('genre', 'Ring in the year with action', subtitle: 'Adventure picks for you'),
      'Sélection aventure pour vous',
    );
    expect(holyArrsRowTitle('decade', 'The 2020s called'), 'Les années 2020');
    expect(holyArrsRowTitle('np_top_shows', 'Top 10 new shows'), 'Top 10 des nouvelles séries');
  });

  test('les noms propres sont gardés', () {
    expect(holyArrsRowTitle('person', 'More from Denis Villeneuve'), 'Plus de titres avec Denis Villeneuve');
    expect(holyArrsRowTitle('because_asked', 'Because you asked for Dune'), 'Parce que vous avez demandé Dune');
    expect(holyArrsRowTitle('popular_genre', 'Popular comedy'), 'Populaire en comédie');
  });

  test('un genre sans sous-titre reconnaissable garde le titre du serveur', () {
    expect(holyArrsRowTitle('genre', 'Something odd'), 'Something odd');
  });
}
