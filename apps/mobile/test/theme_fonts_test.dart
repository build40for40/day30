import 'dart:io';

import 'package:day30/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The `asset:` paths under `flutter: fonts:` in pubspec.yaml, by family.
Map<String, List<String>> declaredFonts() {
  final fonts = <String, List<String>>{};
  String? family;
  for (final line in File('pubspec.yaml').readAsLinesSync()) {
    final named = RegExp(r'^\s*- family:\s*(.+)$').firstMatch(line);
    final asset = RegExp(r'^\s*- asset:\s*(.+)$').firstMatch(line);
    if (named != null) {
      family = named.group(1)!.trim();
      fonts[family] = [];
    } else if (asset != null && family != null) {
      fonts[family]!.add(asset.group(1)!.trim());
    }
  }
  return fonts;
}

void main() {
  test('every text style in the theme is set in Inter', () {
    final theme = shotlistTheme();
    final text = theme.textTheme;
    final styles = {
      'displayLarge': text.displayLarge,
      'headlineMedium': text.headlineMedium,
      'titleLarge': text.titleLarge,
      'titleMedium': text.titleMedium,
      'bodyLarge': text.bodyLarge,
      'bodyMedium': text.bodyMedium,
      'bodySmall': text.bodySmall,
      'labelLarge': text.labelLarge,
      'labelMedium': text.labelMedium,
      'primary bodyMedium': theme.primaryTextTheme.bodyMedium,
      'filled button': theme.filledButtonTheme.style?.textStyle?.resolve({}),
      'outlined button': theme.outlinedButtonTheme.style?.textStyle?.resolve(
        {},
      ),
      'text button': theme.textButtonTheme.style?.textStyle?.resolve({}),
    };
    for (final MapEntry(:key, :value) in styles.entries) {
      expect(value?.fontFamily, 'Inter', reason: key);
    }
  });

  test('the theme keeps to the weights that are bundled', () {
    final text = shotlistTheme().textTheme;
    expect(text.headlineMedium?.fontWeight, FontWeight.w600);
    expect(text.titleMedium?.fontWeight, FontWeight.w500);
    expect(text.labelMedium?.fontWeight, FontWeight.w500);
    expect(text.bodyMedium?.fontWeight ?? FontWeight.w400, FontWeight.w400);
  });

  test(
    'the poster title is Inter Tight 800 at 34px, tracked in, set solid',
    () {
      const poster = Brand.posterTitle;
      expect(poster.fontFamily, 'Inter Tight');
      expect(poster.fontWeight, FontWeight.w800);
      expect(poster.fontVariations, [const FontVariation('wght', 800)]);
      expect(poster.fontSize, 34);
      expect(poster.height, 1);
      expect(poster.letterSpacing, closeTo(-0.02 * 34, 1e-9));
    },
  );

  test('the fonts pubspec declares are on disk, with their licences', () {
    final fonts = declaredFonts();
    expect(fonts.keys, unorderedEquals(['Inter', 'Inter Tight']));
    expect(fonts['Inter'], hasLength(3));
    expect(fonts['Inter Tight'], hasLength(1));
    for (final asset in fonts.values.expand((assets) => assets)) {
      final file = File(asset);
      expect(file.existsSync(), isTrue, reason: asset);
      // TrueType files open with the version 0x00010000.
      expect(file.openSync().readSync(4), [0, 1, 0, 0], reason: asset);
      expect(file.lengthSync(), greaterThan(100 * 1024), reason: asset);
      expect(
        File('${file.parent.path}/OFL.txt').existsSync(),
        isTrue,
        reason: '$asset needs its licence beside it',
      );
    }
  });
}
