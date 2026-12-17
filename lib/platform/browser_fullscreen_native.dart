/// Sans objet hors d'un navigateur.
const bool browserFullscreenSupported = false;
bool browserIsFullscreen() => false;
Future<void> browserSetFullscreen(bool value) async {}
void watchBrowserFullscreen(void Function(bool active) onChanged) {}
