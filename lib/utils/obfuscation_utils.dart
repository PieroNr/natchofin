/// Blur all artwork (for store screenshots). Compile-time switch: run with
/// `--dart-define=NATCHOFIN_BLUR_ARTWORK=true`; const-folded out of normal builds.
const kBlurArtwork = bool.fromEnvironment('NATCHOFIN_BLUR_ARTWORK');
