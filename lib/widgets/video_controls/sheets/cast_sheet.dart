import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../i18n/strings.g.dart';
import '../../../platform/browser_cast.dart';
import '../../../services/remote_play/remote_screens.dart';
import '../../../widgets/app_icon.dart';
import '../../../widgets/focusable_list_tile.dart';
import '../../../widgets/overlay_sheet.dart';
import 'base_video_control_sheet.dart';

/// Choix de l'écran : une télé où Natchofin est ouvert, ou la diffusion du
/// navigateur (Chromecast, AirPlay).
class CastSheet extends StatelessWidget {
  const CastSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final screens = RemoteScreens.instance.screens;
    final cast = BrowserCast.instance;
    void close() => OverlaySheetController.of(context).close();
    return BaseVideoControlSheet(
      title: t.remotePlay.chooseScreen,
      icon: Symbols.cast_rounded,
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final screen in screens)
            FocusableListTile(
              leading: const AppIcon(Symbols.tv_rounded),
              title: Text(screen.name),
              subtitle: Text(screen.client),
              onTap: () {
                close();
                unawaited(RemoteScreens.instance.sendTo(screen));
              },
            ),
          if (cast.available)
            FocusableListTile(
              leading: const AppIcon(Symbols.cast_rounded),
              title: Text(t.remotePlay.browserCast),
              onTap: () {
                close();
                unawaited(cast.choose());
              },
            ),
        ],
      ),
    );
  }
}
