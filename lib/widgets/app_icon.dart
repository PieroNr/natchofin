import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Wrapper around [Icon] that centralizes our Material Symbols defaults.
/// Natchofin : contours fins (fill 0, weight 400) pour une allure moderne ;
/// seules les marques à lire d'un coup d'œil ([AppIconDefaults.solid])
/// restent pleines. Un [fill] explicite, pour montrer un état, est respecté.
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.fill,
    this.weight,
    this.grade,
    this.opticalSize,
    this.shadows,
    this.semanticLabel,
    this.textDirection,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final double? fill;
  final double? weight;
  final double? grade;
  final double? opticalSize;
  final List<Shadow>? shadows;
  final String? semanticLabel;
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    if (icon == null) return const SizedBox.shrink();
    return Icon(
      icon,
      size: size,
      color: color,
      fill: fill ?? (AppIconDefaults.solid.contains(icon) ? 1 : AppIconDefaults.fill),
      weight: weight ?? AppIconDefaults.weight,
      grade: grade ?? AppIconDefaults.grade,
      opticalSize: opticalSize ?? AppIconDefaults.opticalSize,
      shadows: shadows ?? AppIconDefaults.shadows,
      semanticLabel: semanticLabel,
      textDirection: textDirection,
    );
  }
}

/// Central place to adjust default Material Symbol variations.
class AppIconDefaults {
  static double fill = 0;
  static double weight = 400;

  /// Lecture, étoiles, coches : pleines, sinon elles se lisent mal de loin.
  static final Set<IconData> solid = {
    Symbols.play_arrow_rounded,
    Symbols.pause_rounded,
    Symbols.resume_rounded,
    Symbols.stop_rounded,
    Symbols.skip_next_rounded,
    Symbols.skip_previous_rounded,
    Symbols.fast_forward_rounded,
    Symbols.fast_rewind_rounded,
    Symbols.play_circle_rounded,
    Symbols.pause_circle_rounded,
    Symbols.star_rounded,
    Symbols.star_half_rounded,
    Symbols.check_circle_rounded,
    Symbols.radio_button_checked_rounded,
    Symbols.circle_rounded,
  };
  static double? grade;
  static double? opticalSize;
  static Color? color;
  static List<Shadow>? shadows;

  static void update({
    double? fill,
    double? weight,
    double? grade,
    double? opticalSize,
    Color? color,
    List<Shadow>? shadows,
  }) {
    if (fill != null) AppIconDefaults.fill = fill;
    if (weight != null) AppIconDefaults.weight = weight;
    if (grade != null) AppIconDefaults.grade = grade;
    if (opticalSize != null) AppIconDefaults.opticalSize = opticalSize;
    if (color != null) AppIconDefaults.color = color;
    if (shadows != null) AppIconDefaults.shadows = shadows;
  }
}
