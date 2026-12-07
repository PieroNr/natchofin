import 'dart:async';

import 'package:flutter/material.dart';

/// Attend [work] en montrant un indicateur centré s'il dure plus de [delay] :
/// sur une télé, un OK sans effet visible fait croire que l'appui est perdu.
/// L'indicateur ne prend pas le focus ; l'appelant ignore les appuis suivants
/// tant que l'attente dure.
Future<T> runWithWaitIndicator<T>(
  BuildContext context,
  Future<T> work, {
  Duration delay = const Duration(milliseconds: 300),
}) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  OverlayEntry? entry;
  final timer = overlay == null
      ? null
      : Timer(delay, () {
          entry = OverlayEntry(
            builder: (_) => const Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Color(0x66000000),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            ),
          );
          overlay.insert(entry!);
        });
  try {
    return await work;
  } finally {
    timer?.cancel();
    entry
      ?..remove()
      ..dispose();
  }
}
