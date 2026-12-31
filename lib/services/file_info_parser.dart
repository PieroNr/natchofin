import '../media/media_file_info.dart';
import '../media/media_source_info.dart';
import '../media/media_version.dart' show bitrateKbpsFromBps;
import '../utils/json_utils.dart';

/// Stream-array walker. The per-source stream list (video/audio/subtitle
/// entries) is a `List<dynamic>`; the per-backend [FileInfoStreamReader]
/// implementations encapsulate the naming differences so the call sites in
/// each client can hand a streams array straight to [walkStreams].
enum FileInfoStreamType { video, audio, subtitle }

/// Normalised projection of a single entry in Jellyfin's `MediaStreams` array.
/// Callers build their own typed output from this shared extraction so the
/// field-name parsing only lives in one place.
typedef JellyfinStreamFields = ({
  String? type,
  int index,
  String? codec,
  String? language,
  String? languageCode,
  String? title,
  String? displayTitle,
  bool isDefault,
  bool isForced,
  bool isExternalFile,
  bool usesExternalDelivery,
  bool isExternal,
  String? deliveryUrl,
  int? channels,
  double? frameRate,
});

JellyfinStreamFields parseJellyfinStreamFields(Map<String, dynamic> s, {int fallbackIndex = 0}) {
  final deliveryMethod = (s['DeliveryMethod'] as String?)?.toLowerCase();
  final isExternalFile = s['IsExternal'] == true;
  final usesExternalDelivery = deliveryMethod == 'external';
  return (
    type: (s['Type'] as String?)?.toLowerCase(),
    index: flexibleInt(s['Index']) ?? fallbackIndex,
    codec: s['Codec'] as String?,
    language: s['DisplayLanguage'] as String? ?? s['Language'] as String?,
    languageCode: s['Language'] as String?,
    title: s['Title'] as String?,
    displayTitle: s['DisplayTitle'] as String?,
    isDefault: flexibleBool(s['IsDefault']),
    isForced: flexibleBool(s['IsForced']),
    isExternalFile: isExternalFile,
    usesExternalDelivery: usesExternalDelivery,
    isExternal: isExternalFile || usesExternalDelivery,
    deliveryUrl: s['DeliveryUrl'] as String?,
    channels: flexibleInt(s['Channels']),
    frameRate: flexibleDouble(s['RealFrameRate']) ?? flexibleDouble(s['AverageFrameRate']),
  );
}

/// Single-pass result of walking a streams array. Keeps the raw
/// `videoStream` map pointer (for callers that need to dig out keys the
/// parsed track classes don't carry — e.g. `colorSpace`, `BitDepth`,
/// `BitRate`) and the parsed neutral track lists.
class FileInfoStreams {
  final Map<String, dynamic>? videoStream;
  final List<MediaAudioTrack> audioTracks;
  final List<MediaSubtitleTrack> subtitleTracks;

  const FileInfoStreams({required this.videoStream, required this.audioTracks, required this.subtitleTracks});

  static const empty = FileInfoStreams(videoStream: null, audioTracks: [], subtitleTracks: []);
}

abstract class FileInfoStreamReader {
  /// Classify a raw stream entry — return null to skip (unknown / irrelevant).
  FileInfoStreamType? typeOf(Map<String, dynamic> stream);

  /// Build a neutral [MediaAudioTrack] from a backend-specific audio entry.
  /// [autoIndex] is the 1-based ordinal of this track among audio entries
  /// in the streams array; backends that lack a stable per-stream `id` can
  /// fall back to it.
  MediaAudioTrack toAudioTrack(Map<String, dynamic> stream, int autoIndex);

  /// Build a neutral [MediaSubtitleTrack] from a backend-specific subtitle
  /// entry. See [autoIndex] note on [toAudioTrack].
  MediaSubtitleTrack toSubtitleTrack(Map<String, dynamic> stream, int autoIndex);
}

typedef MalformedStreamHandler = void Function(Object error, StackTrace stackTrace, Map<String, dynamic> stream);

/// Walk [streams] in a single pass. Captures the first video entry (later
/// ones are ignored — both backends serve a single primary track per type),
/// accumulates *all* audio / subtitle tracks for selection UIs, and keeps
/// the raw video stream for display-metadata parsing.
FileInfoStreams walkStreams(
  List<dynamic>? streams,
  FileInfoStreamReader reader, {
  MalformedStreamHandler? onMalformed,
}) {
  if (streams == null || streams.isEmpty) return FileInfoStreams.empty;
  final audioTracks = <MediaAudioTrack>[];
  final subtitleTracks = <MediaSubtitleTrack>[];
  Map<String, dynamic>? videoStream;
  var audioIndex = 0;
  var subtitleIndex = 0;
  for (final raw in streams) {
    if (raw is! Map<String, dynamic>) continue;
    try {
      final type = reader.typeOf(raw);
      if (type == null) continue;
      switch (type) {
        case FileInfoStreamType.video:
          videoStream ??= raw;
        case FileInfoStreamType.audio:
          audioIndex++;
          audioTracks.add(reader.toAudioTrack(raw, audioIndex));
        case FileInfoStreamType.subtitle:
          subtitleIndex++;
          subtitleTracks.add(reader.toSubtitleTrack(raw, subtitleIndex));
      }
    } catch (error, stackTrace) {
      if (onMalformed == null) rethrow;
      onMalformed(error, stackTrace, raw);
    }
  }
  return FileInfoStreams(videoStream: videoStream, audioTracks: audioTracks, subtitleTracks: subtitleTracks);
}

/// Reader for Jellyfin's `MediaSources[].MediaStreams[]` entries. Field
/// naming is PascalCase: `Type` ('Video'/'Audio'/'Subtitle'), `Index` per
/// stream-type ordinal, `IsDefault`/`IsForced` as proper booleans. The
/// per-stream `Index` can theoretically be null on misconfigured items, so
/// the reader falls back to the walker's `autoIndex` for stable IDs.
class JellyfinFileInfoStreamReader implements FileInfoStreamReader {
  const JellyfinFileInfoStreamReader();

  @override
  FileInfoStreamType? typeOf(Map<String, dynamic> stream) {
    final type = (stream['Type'] as String?)?.toLowerCase();
    return switch (type) {
      'video' => FileInfoStreamType.video,
      'audio' => FileInfoStreamType.audio,
      'subtitle' => FileInfoStreamType.subtitle,
      _ => null,
    };
  }

  @override
  MediaAudioTrack toAudioTrack(Map<String, dynamic> s, int autoIndex) {
    final f = parseJellyfinStreamFields(s, fallbackIndex: autoIndex);
    return MediaAudioTrack(
      id: f.index,
      index: f.index,
      codec: f.codec,
      language: f.language,
      languageCode: f.languageCode,
      title: f.title,
      displayTitle: f.displayTitle,
      channels: f.channels,
      selected: f.isDefault,
      isDefault: f.isDefault,
      external: f.isExternal,
    );
  }

  @override
  MediaSubtitleTrack toSubtitleTrack(Map<String, dynamic> s, int autoIndex) {
    final f = parseJellyfinStreamFields(s, fallbackIndex: autoIndex);
    return MediaSubtitleTrack(
      id: f.index,
      index: f.index,
      codec: f.codec,
      language: f.language,
      languageCode: f.languageCode,
      title: f.title,
      displayTitle: f.displayTitle,
      selected: f.isDefault,
      forced: f.isForced,
      key: f.isExternal ? f.deliveryUrl : null,
      external: f.isExternalFile,
      usesExternalDelivery: f.usesExternalDelivery,
    );
  }
}

// ---------------------------------------------------------------------------
// Full per-stream detail extraction for the file-info sheet.
//
// [walkStreams] above deliberately keeps only what playback needs. The sheet
// needs every probed property, so these builders read the raw stream maps a
// second time and project them onto the neutral [MediaStreamDetails]. Both
// backends' field-name maps live side by side here for the same reason the
// readers above do: one place to compare when a server adds a key.
// ---------------------------------------------------------------------------

/// Classify a Jellyfin `MediaStreams[]` entry.
MediaStreamKind jellyfinStreamKind(Map<String, dynamic> s) => switch ((s['Type'] as String?)?.toLowerCase()) {
  'video' => MediaStreamKind.video,
  'audio' => MediaStreamKind.audio,
  'subtitle' => MediaStreamKind.subtitle,
  'embeddedimage' => MediaStreamKind.image,
  'lyric' => MediaStreamKind.lyric,
  'data' => MediaStreamKind.data,
  _ => MediaStreamKind.unknown,
};

/// Project a Jellyfin `MediaSources[].MediaStreams[]` entry.
MediaStreamDetails jellyfinStreamDetails(Map<String, dynamic> s, int ordinal) {
  final kind = jellyfinStreamKind(s);
  final interlaced = flexibleBoolNullable(s['IsInterlaced']);
  return MediaStreamDetails(
    kind: kind,
    ordinal: ordinal,
    index: flexibleInt(s['Index']),
    title: _text(s['Title']),
    displayTitle: _text(s['DisplayTitle']),
    codec: _text(s['Codec']),
    codecTag: _text(s['CodecTag']),
    profile: _text(s['Profile']),
    level: flexibleInt(s['Level']),
    language: _text(s['DisplayLanguage']) ?? _text(s['Language']),
    languageCode: _text(s['Language']),
    bitrateKbps: bitrateKbpsFromBps(flexibleInt(s['BitRate'])),
    isDefault: flexibleBoolNullable(s['IsDefault']),
    isForced: flexibleBoolNullable(s['IsForced']),
    isExternal: flexibleBoolNullable(s['IsExternal']),
    isHearingImpaired: flexibleBoolNullable(s['IsHearingImpaired']),
    width: flexibleInt(s['Width']),
    height: flexibleInt(s['Height']),
    frameRate: flexibleDouble(s['RealFrameRate']) ?? flexibleDouble(s['AverageFrameRate']),
    scanType: interlaced == null ? null : (interlaced ? 'interlaced' : 'progressive'),
    isInterlaced: interlaced,
    bitDepth: flexibleInt(s['BitDepth']),
    refFrames: flexibleInt(s['RefFrames']),
    pixelFormat: _text(s['PixelFormat']),
    colorSpace: _text(s['ColorSpace']),
    colorRange: _text(s['ColorRange']),
    colorPrimaries: _text(s['ColorPrimaries']),
    colorTransfer: _text(s['ColorTransfer']),
    aspectRatio: _text(s['AspectRatio']),
    isAnamorphic: flexibleBoolNullable(s['IsAnamorphic']),
    videoRange: kind == MediaStreamKind.video ? _jellyfinVideoRange(s) : MediaVideoRange.unknown,
    hasHdr10Plus: flexibleBoolNullable(s['Hdr10PlusPresentFlag']),
    dolbyVision: _jellyfinDolbyVision(s),
    isAvc: flexibleBoolNullable(s['IsAVC']),
    nalLengthSize: flexibleInt(s['NalLengthSize']),
    channels: flexibleInt(s['Channels']),
    channelLayout: _text(s['ChannelLayout']),
    sampleRate: flexibleInt(s['SampleRate']),
    spatialFormat: _text(s['AudioSpatialFormat']),
    isTextSubtitle: flexibleBoolNullable(s['IsTextSubtitleStream']),
    supportsExternalStream: flexibleBoolNullable(s['SupportsExternalStream']),
    score: flexibleInt(s['Score']),
    timeBase: _text(s['TimeBase']),
    externalKey: _text(s['DeliveryUrl']),
    comment: _text(s['Comment']),
    rotation: flexibleInt(s['Rotation']),
    filePath: _text(s['Path']),
  );
}

/// Project a Jellyfin `MediaSources[].MediaAttachments[]` entry.
MediaFileAttachment jellyfinAttachment(Map<String, dynamic> a) {
  return MediaFileAttachment(
    index: flexibleInt(a['Index']),
    fileName: _text(a['FileName']),
    mimeType: _text(a['MimeType']),
    // Live servers populate `CodecTag`; `Codec` is in the DTO but usually null.
    codec: _text(a['Codec']) ?? _text(a['CodecTag']),
  );
}

/// Trim and drop empties — both servers emit `""` for "not probed", and an
/// empty row is worse than an absent one.
String? _text(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

MediaDolbyVisionInfo? _jellyfinDolbyVision(Map<String, dynamic> s) {
  final major = flexibleInt(s['DvVersionMajor']);
  final minor = flexibleInt(s['DvVersionMinor']);
  final info = MediaDolbyVisionInfo(
    profile: flexibleInt(s['DvProfile']),
    level: flexibleInt(s['DvLevel']),
    version: major == null ? null : '$major.${minor ?? 0}',
    blCompatibilityId: flexibleInt(s['DvBlSignalCompatibilityId']),
    blPresent: flexibleBoolNullable(s['BlPresentFlag']),
    elPresent: flexibleBoolNullable(s['ElPresentFlag']),
    rpuPresent: flexibleBoolNullable(s['RpuPresentFlag']),
    title: _text(s['VideoDoViTitle']),
  );
  return info.isEmpty ? null : info;
}

MediaVideoRange _jellyfinVideoRange(Map<String, dynamic> s) {
  final type = _text(s['VideoRangeType'])?.toLowerCase();
  if (type != null && type != 'unknown') {
    if (type.startsWith('dovi')) {
      if (type.contains('hlg')) return MediaVideoRange.dolbyVisionHlg;
      if (type.contains('hdr10')) return MediaVideoRange.dolbyVisionHdr10;
      return MediaVideoRange.dolbyVision;
    }
    return switch (type) {
      'sdr' => MediaVideoRange.sdr,
      'hdr10' => MediaVideoRange.hdr10,
      'hdr10plus' => MediaVideoRange.hdr10Plus,
      'hlg' => MediaVideoRange.hlg,
      _ => MediaVideoRange.hdr,
    };
  }
  return switch (_text(s['VideoRange'])?.toLowerCase()) {
    'sdr' => MediaVideoRange.sdr,
    'hdr' => MediaVideoRange.hdr,
    _ => MediaVideoRange.unknown,
  };
}
