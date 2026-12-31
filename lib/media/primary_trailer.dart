import 'package:collection/collection.dart';

import 'media_item.dart';

/// The first of the [extras] of [parent] classified as a trailer. Null when
/// none is.
MediaItem? primaryTrailer(MediaItem parent, List<MediaItem> extras) {
  return extras.firstWhereOrNull(_isTrailerExtra);
}

bool _isTrailerExtra(MediaItem extra) {
  final raw = extra.raw;
  final extraType = raw?['ExtraType'] as String?;
  final type = raw?['Type'] as String?;
  return extraType?.toLowerCase() == 'trailer' || type?.toLowerCase() == 'trailer';
}
