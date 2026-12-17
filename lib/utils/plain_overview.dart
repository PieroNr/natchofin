final _tag = RegExp(r'</?(br|p|i|b|em|strong|u|span|div|a)(\s[^>]*)?/?>', caseSensitive: false);
final _break = RegExp(r'\s*<(br\s*/?|/p)>', caseSensitive: false);

/// Certains résumés arrivent avec des balises HTML (AniList, AniDB). Les rend en
/// texte simple ; un résumé sans balise est rendu tel quel.
String? plainOverview(String? overview) {
  if (overview == null || !_tag.hasMatch(overview)) return overview;
  return overview
      .replaceAll(_break, '\n')
      .replaceAll(_tag, '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&')
      .trim();
}
