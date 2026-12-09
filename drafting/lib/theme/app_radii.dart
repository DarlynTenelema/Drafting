import 'package:flutter/material.dart';

/// Radios de borde centralizados para toda la aplicación.
/// Cambiar un valor aquí actualiza uniformemente tarjetas, botones, chips y modales.
class AppRadii {
  AppRadii._();

  static const double handle = 2;
  static const double xxs = 4;
  static const double xs = 6;
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 12;
  static const double xl = 14;
  static const double xxl = 16;
  static const double card = 18;
  static const double modal = 20;
  static const double sheet = 24;
  static const double sheetTop = 28;
  static const double pill = 999;

  static const BorderRadius borderHandle = BorderRadius.all(Radius.circular(handle));
  static const BorderRadius borderXs = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius borderSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius borderMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius borderLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius borderXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius borderXxl = BorderRadius.all(Radius.circular(xxl));
  static const BorderRadius borderCard = BorderRadius.all(Radius.circular(card));
  static const BorderRadius borderModal = BorderRadius.all(Radius.circular(modal));
  static const BorderRadius borderSheet = BorderRadius.all(Radius.circular(sheet));
  static const BorderRadius borderPill = BorderRadius.all(Radius.circular(pill));

  static const BorderRadius topSheet = BorderRadius.vertical(top: Radius.circular(sheetTop));
  static const BorderRadius topSheetCompact = BorderRadius.vertical(top: Radius.circular(sheet));
}
