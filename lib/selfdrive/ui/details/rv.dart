// The look of the Detailed view: spacing, sizes, corners, type and colours, in points to be multiplied by detailsScale.
// From RiView by Gerrylum and contributors (https://github.com/gerrylum/RiView)

import 'package:flutter/material.dart';

class Rv {
  Rv._();

  // -- spacing: a 4 pt grid --
  static const double s2 = 2, s4 = 4, s8 = 8, s12 = 12, s16 = 16, s20 = 20, s24 = 24, s32 = 32, s40 = 40;

  /// inside a card, its edge to its content
  static const double cardPad = s16;

  // -- corners --
  static const double rBase = 8;
  static const double rCard = rBase;
  static const double rControl = rBase; // a box inside a card

  static const double rPill = 999; // chips

  // -- sizes --
  static const double chip = 32; // a pill chip's height

  // -- colours --
  // RiView's card is 1C1D20 on 0E0F10. Large areas of that grey on an EV Play head unit's screen stop its Wi-Fi (signal
  // tests of 2027-01-01); black and 0E0F10 do not, so the cards are 0E0F10 on black, with a clearer edge
  static const Color bg = Color(0xFF000000); // behind everything
  static const Color card = Color(0xFF0E0F10);
  static const Color raised = Color(0xFF2A2C30); // on a card: the empty part of a bar
  static const Color line = Color(0x26FFFFFF); // dividers, a card's edge
  static const Color text = Colors.white;
  static const Color text2 = Color(0xFFB4B6BA); // a subtitle, a value's unit
  static const Color text3 = Color(0xFF8C8E92); // a caps label, a hint
  static const Color accent = Color(0xFF3ADB6D); // on, live
  static const Color orange = Color(0xFFFF9A3C); // a warning
  static const Color red = Color(0xFFFF5A5A); // a danger
  static const Color blue = Color(0xFF4D9DFF); // information, actual values

  // -- type --
  static const TextStyle display = TextStyle(color: text, fontSize: 34, fontWeight: FontWeight.w700, height: 1.1, letterSpacing: -0.4);
  static const TextStyle title = TextStyle(color: text, fontSize: 22, fontWeight: FontWeight.w700, height: 1.2, letterSpacing: -0.2);
  static const TextStyle headline = TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w600, height: 1.25);
  static const TextStyle body = TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w400, height: 1.3);
  static const TextStyle subtitle = TextStyle(color: text2, fontSize: 15, fontWeight: FontWeight.w400, height: 1.3);
  static const TextStyle caption = TextStyle(color: text2, fontSize: 13, fontWeight: FontWeight.w400, height: 1.3);
  static const TextStyle label = TextStyle(color: text3, fontSize: 11, fontWeight: FontWeight.w700, height: 1.0, letterSpacing: 0.8);
  static const TextStyle figure =
      TextStyle(color: text, fontSize: 20, fontWeight: FontWeight.w600, height: 1.0, fontFeatures: [FontFeature.tabularFigures()]);
  static const TextStyle chipText = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, height: 1.0, letterSpacing: 0.4);

  /// a card's box
  static BoxDecoration cardBox(double k) =>
      BoxDecoration(color: card, borderRadius: BorderRadius.circular(rCard * k), border: Border.all(color: line));
}
