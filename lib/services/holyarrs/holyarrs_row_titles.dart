import '../../i18n/strings.g.dart';

/// Titre d'une rangée de l'Explorateur HolyArrs dans la langue de l'app.
///
/// HolyArrs renvoie ses titres en anglais ; les rangées fixes sont traduites
/// d'après leur `type`. Les rangées de circonstance (week-end, soirée,
/// personne, décennie) gardent le titre du serveur.
String holyArrsRowTitle(String type, String serverTitle) {
  final rows = t.holyarrs.rows;
  switch (type) {
    case 'top_picks':
      return rows.topPicks;
    case 'trending':
      return rows.trending;
    case 'best':
      return rows.best;
    case 'top_services':
      return rows.topServices;
    case 'np_top_movies':
      return rows.npTopMovies;
    case 'np_acclaimed':
      return rows.npAcclaimed;
    case 'np_picks':
      return rows.npPicks;
    case 'np_series':
      return rows.npSeries;
    case 'because_have':
      const prefix = 'Because you have ';
      if (serverTitle.startsWith(prefix)) return rows.becauseHave(title: serverTitle.substring(prefix.length));
      return serverTitle;
    default:
      return serverTitle;
  }
}
