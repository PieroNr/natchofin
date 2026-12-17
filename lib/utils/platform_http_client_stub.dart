import 'package:http/http.dart' as http;

import 'managed_http_client.dart';

/// Client HTTP du navigateur, qui gère lui-même connexions, cookies et
/// certificats : [connectTimeout] n'a pas d'équivalent.
http.Client createPlatformClient({Duration connectTimeout = Duration.zero}) =>
    ManagedHttpClient(http.Client(), debugLabel: 'BrowserClient');
