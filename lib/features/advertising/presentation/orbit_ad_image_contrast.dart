import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Local, bounded image analysis. No creative bytes or derived colors are
/// sent to the server, and the original image is never modified.
@immutable
class OrbitAdImageContrast {
  const OrbitAdImageContrast({
    required this.foreground,
    required this.scrim,
    required this.scrimOpacity,
  });

  final Color foreground;
  final Color scrim;
  final double scrimOpacity;

  static const darkInk = Color(0xFF0F1724);
  static const background = Color(0xFFF4F0FF);
  // Safe while a real creative is loading or its contrast is being sampled.
  static const pending = OrbitAdImageContrast(
    foreground: Colors.white,
    scrim: Colors.black,
    scrimOpacity: 0.64,
  );
  static const fallback = OrbitAdImageContrast(
    foreground: darkInk,
    scrim: Colors.white,
    scrimOpacity: 0,
  );

  /// Analyze a small, whole-image sample, including both bright and dark
  /// regions so the result is conservative for the banner's cover crop.
  static OrbitAdImageContrast fromRgba(Uint8List rgba) {
    if (rgba.length < 4 || rgba.length % 4 != 0) return pending;
    var light = 0;
    var minimum = 1.0;
    var maximum = 0.0;
    for (var i = 0; i < rgba.length; i += 4) {
      final pixel = Color.alphaBlend(
        Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]),
        background,
      );
      final luminance = pixel.computeLuminance();
      if (luminance >= 0.5) light++;
      if (luminance < minimum) minimum = luminance;
      if (luminance > maximum) maximum = luminance;
    }
    final mostlyLight = light / (rgba.length ~/ 4) >= 0.8;
    if (mostlyLight) {
      return OrbitAdImageContrast(
        foreground: darkInk,
        scrim: Colors.white,
        // Stronger protection if a mostly bright image has dark details.
        scrimOpacity: minimum >= 0.5 ? 0.12 : 0.72,
      );
    }
    return OrbitAdImageContrast(
      foreground: Colors.white,
      scrim: Colors.black,
      // Busy or mixed images need a stronger scrim than uniformly dark ones.
      scrimOpacity: maximum <= 0.16 ? 0.12 : 0.64,
    );
  }

  static Future<OrbitAdImageContrast> analyze(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      // Bound the sample to 32 x 32. The delivery repository has already
      // validated the full creative; this is only a presentation enhancement.
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 32,
        targetHeight: 32,
        allowUpscaling: false,
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      return data == null
          ? pending
          : fromRgba(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {
      // The existing media widget owns image-error handling. A failed color
      // analysis must not throw or make an otherwise valid creative unreadable.
      return pending;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }
}
