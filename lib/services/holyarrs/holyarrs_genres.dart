import '../../i18n/strings.g.dart';

/// Noms français des genres TMDB, que HolyArrs donne en anglais.
const _frenchGenres = <String, String>{
  'Action': 'Action',
  'Adventure': 'Aventure',
  'Animation': 'Animation',
  'Comedy': 'Comédie',
  'Crime': 'Crime',
  'Documentary': 'Documentaire',
  'Drama': 'Drame',
  'Family': 'Familial',
  'Fantasy': 'Fantastique',
  'History': 'Histoire',
  'Horror': 'Horreur',
  'Music': 'Musique',
  'Mystery': 'Mystère',
  'Romance': 'Romance',
  'Science Fiction': 'Science-Fiction',
  'TV Movie': 'Téléfilm',
  'Thriller': 'Thriller',
  'War': 'Guerre',
  'Western': 'Western',
  'Action & Adventure': 'Action & Aventure',
  'Kids': 'Enfants',
  'News': 'Actualités',
  'Reality': 'Téléréalité',
  'Sci-Fi & Fantasy': 'Science-Fiction & Fantastique',
  'Soap': 'Feuilleton',
  'Talk': 'Talk-show',
  'War & Politics': 'Guerre & Politique',
};

/// Vrai quand l'app parle anglais, la seule langue des textes de HolyArrs.
bool get holyArrsTextsReadable => LocaleSettings.currentLocale.languageCode == 'en';

/// Un genre HolyArrs dans la langue de l'app ; un genre inconnu reste tel quel.
String holyArrsGenre(String genre) =>
    LocaleSettings.currentLocale.languageCode == 'fr' ? _frenchGenres[genre] ?? genre : genre;
