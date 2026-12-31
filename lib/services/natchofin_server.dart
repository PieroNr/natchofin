/// Base URL of the Natchofin server: the tracker OAuth proxy (`/auth`), log
/// uploads (`/logs`) and Discord posters (`/posters`). Watch Together rooms
/// run on Open Watch Party relays, not here.
///
/// Natchofin : jamais appelé, les points d'entrée sont masqués tant que
/// `upstreamHostedServicesEnabled` (lib/branding.dart) est faux.
const String natchofinServerBaseUrl = 'https://ice.plezy.app';
