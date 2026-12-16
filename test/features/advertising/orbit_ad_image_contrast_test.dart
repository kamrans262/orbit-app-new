import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/advertising/presentation/orbit_ad_image_contrast.dart';

Uint8List pixels(List<List<int>> values) =>
    Uint8List.fromList(values.expand((pixel) => pixel).toList());

double ratio(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return x >= y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dark creative uses white text and a light-touch dark scrim', () {
    final result = OrbitAdImageContrast.fromRgba(pixels([
      [12, 16, 22, 255],
      [35, 40, 45, 255],
    ]));
    expect(result.foreground, Colors.white);
    expect(result.scrim, Colors.black);
    expect(result.scrimOpacity, 0.12);
  });

  test('bright creative uses dark Orbit ink', () {
    final result = OrbitAdImageContrast.fromRgba(pixels([
      [255, 255, 255, 255],
      [230, 220, 210, 255],
    ]));
    expect(result.foreground, OrbitAdImageContrast.darkInk);
    expect(result.scrim, Colors.white);
    expect(result.scrimOpacity, 0.12);
  });

  test('busy mixed image protects white text even over white pixels', () {
    final result = OrbitAdImageContrast.fromRgba(pixels([
      [0, 0, 0, 255],
      [255, 255, 255, 255],
      [255, 0, 0, 255],
    ]));
    expect(result.foreground, Colors.white);
    final protected = Color.alphaBlend(
      result.scrim.withValues(alpha: result.scrimOpacity), Colors.white,
    );
    expect(ratio(result.foreground, protected), greaterThanOrEqualTo(4.5));
  });

  test('mostly light image with dark details protects dark text', () {
    final result = OrbitAdImageContrast.fromRgba(pixels([
      for (var i = 0; i < 9; i++) [255, 255, 255, 255],
      [0, 0, 0, 255],
    ]));
    expect(result.foreground, OrbitAdImageContrast.darkInk);
    final protected = Color.alphaBlend(
      result.scrim.withValues(alpha: result.scrimOpacity), Colors.black,
    );
    expect(ratio(result.foreground, protected), greaterThanOrEqualTo(4.5));
  });

  test('transparent pixels are evaluated against the existing banner base', () {
    final result = OrbitAdImageContrast.fromRgba(pixels([
      [0, 0, 0, 0],
    ]));
    expect(result.foreground, OrbitAdImageContrast.darkInk);
  });

  test('actual encoded creative is analyzed without changing the image', () async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(Colors.black, BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(80, 40);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final bytes = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      final original = Uint8List.fromList(bytes);
      final result = await OrbitAdImageContrast.analyze(bytes);
      expect(result.foreground, Colors.white);
      expect(result.scrimOpacity, 0.12);
      expect(bytes, orderedEquals(original));
    } finally {
      image.dispose();
      picture.dispose();
    }
  });
}
