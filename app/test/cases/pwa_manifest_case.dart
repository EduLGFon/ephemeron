// Guards the tracked web PWA assets: manifest metadata, honest icon sizes and
// the index.html links that make the manifest, icons and favicon installable.
import 'dart:convert';
import 'dart:io';

import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:flutter_test/flutter_test.dart';

const _pngSignature = <int>[137, 80, 78, 71, 13, 10, 26, 10];

Map<String, dynamic> _readManifest() {
  final file = File('web/manifest.json');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'web/manifest.json must be tracked',
  );
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

String _readIndex() {
  final file = File('web/index.html');
  expect(file.existsSync(), isTrue, reason: 'web/index.html must be tracked');
  return file.readAsStringSync();
}

(int, int) _pngSize(String relativePath) {
  final file = File('web/$relativePath');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'web/$relativePath must be tracked',
  );
  final bytes = file.readAsBytesSync();
  expect(
    bytes.length,
    greaterThanOrEqualTo(24),
    reason: '$relativePath is truncated',
  );
  expect(
    bytes.sublist(0, 8),
    _pngSignature,
    reason: '$relativePath must be a PNG',
  );
  final width =
      (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
  final height =
      (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
  return (width, height);
}

String _hex(int argb) =>
    '#${argb.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

void main() {
  group('web manifest', () {
    test('declares standalone metadata with a hash start URL', () {
      final manifest = _readManifest();

      for (final key in <String>[
        'name',
        'short_name',
        'description',
        'start_url',
        'scope',
        'display',
        'background_color',
        'theme_color',
        'icons',
      ]) {
        expect(manifest.containsKey(key), isTrue, reason: '$key is required');
      }
      expect((manifest['name'] as String).trim(), isNotEmpty);
      expect((manifest['short_name'] as String).trim(), isNotEmpty);
      expect(manifest['scope'], './');
      expect(manifest['display'], 'standalone');
      final startUrl = manifest['start_url'] as String;
      expect(
        startUrl,
        startsWith('./#/'),
        reason: 'web routing uses hash URLs',
      );
      expect(startUrl, endsWith('/today'));
      expect(
        manifest['theme_color'],
        _hex(EphemeronTheme.brandAccent.toARGB32()),
      );
      expect(manifest['background_color'], _hex(DsSurfaces.light.toARGB32()));
    });

    test('every declared icon exists and matches its declared size', () {
      final icons = _readManifest()['icons'] as List<dynamic>;
      expect(icons, isNotEmpty);

      for (final entry in icons) {
        final icon = entry as Map<String, dynamic>;
        expect(icon['type'], 'image/png');
        final src = icon['src'] as String;
        expect(
          src,
          isNot(startsWith('/')),
          reason: '$src must be web-relative',
        );
        final parts = (icon['sizes'] as String).split('x');
        expect(parts.length, 2, reason: '$src needs WIDTHxHEIGHT sizes');
        final declared = (int.parse(parts[0]), int.parse(parts[1]));
        expect(
          _pngSize(src),
          declared,
          reason: '$src must match its declared size',
        );
      }
    });
  });

  group('web index', () {
    test('links the manifest, icons, favicon and matching theme color', () {
      final index = _readIndex();
      final manifest = _readManifest();

      expect(index, contains('href="manifest.json"'));
      final favicon = RegExp(r'<link[^>]+rel="icon"[^>]+href="([^"]+)"')
          .firstMatch(index)
          ?.group(1);
      expect(favicon, 'favicon.png');
      expect(_pngSize(favicon!), isNotNull);

      final icons = manifest['icons'] as List<dynamic>;
      final appleIcon = (icons.first as Map<String, dynamic>)['src'] as String;
      expect(index, contains('href="$appleIcon"'));
      expect(_pngSize(appleIcon), isNotNull);
      expect(index, contains('content="${manifest['theme_color']}"'));
    });
  });
}
