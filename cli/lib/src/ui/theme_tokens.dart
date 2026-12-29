import 'package:glue/src/terminal/styled.dart';

enum GlueThemeMode { minimal, highContrast }

enum GlueTone { accent, info, success, warning, danger, muted }

typedef GlueStyleFn = String Function(String text);

class GlueThemeTokens {
  final GlueThemeMode mode;
  final String brandDot;

  final GlueStyleFn textPrimary;
  final GlueStyleFn textSecondary;
  final GlueStyleFn textMuted;
  final GlueStyleFn accent;
  final GlueStyleFn accentSubtle;

  final GlueStyleFn surfaceBorder;
  final GlueStyleFn surfaceMuted;
  final GlueStyleFn focus;
  final GlueStyleFn selection;

  final GlueStyleFn info;
  final GlueStyleFn success;
  final GlueStyleFn warning;
  final GlueStyleFn danger;

  const GlueThemeTokens({
    required this.mode,
    this.brandDot = '●',
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentSubtle,
    required this.surfaceBorder,
    required this.surfaceMuted,
    required this.focus,
    required this.selection,
    required this.info,
    required this.success,
    required this.warning,
    required this.danger,
  });

  GlueStyleFn tone(GlueTone tone) {
    return switch (tone) {
      GlueTone.accent => accent,
      GlueTone.info => info,
      GlueTone.success => success,
      GlueTone.warning => warning,
      GlueTone.danger => danger,
      GlueTone.muted => textMuted,
    };
  }
}

GlueThemeTokens glueThemeTokens(GlueThemeMode mode) {
  switch (mode) {
    case GlueThemeMode.minimal:
      return GlueThemeTokens(
        mode: mode,
        textPrimary: (text) => text.styled.fg256(252).toString(),
        textSecondary: (text) => text.styled.fg256(245).toString(),
        textMuted: (text) => text.styled.fg256(240).toString(),
        accent: (text) => text.styled.bold.yellow.toString(),
        accentSubtle: (text) => text.styled.yellow.toString(),
        surfaceBorder: (text) => text.styled.fg256(238).toString(),
        surfaceMuted: (text) => text.styled.bg256(234).fg256(252).toString(),
        focus: (text) => text.styled.underline.toString(),
        selection: (text) => text.styled.bg256(237).bold.brightWhite.toString(),
        info: (text) => text.styled.fg256(248).toString(),
        success: (text) => text.styled.fg256(78).toString(),
        warning: (text) => text.styled.fg256(214).toString(),
        danger: (text) => text.styled.fg256(203).toString(),
      );
    case GlueThemeMode.highContrast:
      return GlueThemeTokens(
        mode: mode,
        textPrimary: (text) => text.styled.brightWhite.toString(),
        textSecondary: (text) => text.styled.fg256(252).toString(),
        textMuted: (text) => text.styled.fg256(245).toString(),
        accent: (text) => text.styled.bold.brightYellow.toString(),
        accentSubtle: (text) => text.styled.yellow.toString(),
        surfaceBorder: (text) => text.styled.fg256(245).toString(),
        surfaceMuted: (text) => text.styled.bg256(234).brightWhite.toString(),
        focus: (text) => text.styled.bold.underline.toString(),
        selection: (text) =>
            text.styled.bg256(237).bold.brightYellow.toString(),
        info: (text) => text.styled.brightWhite.toString(),
        success: (text) => text.styled.brightGreen.toString(),
        warning: (text) => text.styled.brightYellow.toString(),
        danger: (text) => text.styled.brightRed.toString(),
      );
  }
}
