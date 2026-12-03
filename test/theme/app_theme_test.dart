import 'dart:ui' show FontWeight;

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:bridge_to_bridge_app/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('lightTheme applies Inter to every text style', () {
    final textTheme = AppTheme.lightTheme.textTheme;
    final styles = {
      'displayLarge': textTheme.displayLarge,
      'displayMedium': textTheme.displayMedium,
      'displaySmall': textTheme.displaySmall,
      'headlineLarge': textTheme.headlineLarge,
      'headlineMedium': textTheme.headlineMedium,
      'headlineSmall': textTheme.headlineSmall,
      'titleLarge': textTheme.titleLarge,
      'titleMedium': textTheme.titleMedium,
      'titleSmall': textTheme.titleSmall,
      'bodyLarge': textTheme.bodyLarge,
      'bodyMedium': textTheme.bodyMedium,
      'bodySmall': textTheme.bodySmall,
      'labelLarge': textTheme.labelLarge,
      'labelMedium': textTheme.labelMedium,
      'labelSmall': textTheme.labelSmall,
    };
    for (final entry in styles.entries) {
      expect(entry.value?.fontFamily, startsWith('Inter'), reason: entry.key);
    }
    expect(textTheme.displayLarge?.fontSize, 48);
    expect(textTheme.labelMedium?.fontWeight, FontWeight.w600);
  });
}
