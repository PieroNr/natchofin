import 'package:flutter/widgets.dart';

/// Lecteurs dont l'image est un élément de la page, à placer dans l'arbre des
/// widgets, et non une surface native derrière la fenêtre.
abstract interface class SurfaceSupport {
  Widget buildSurface();
}
