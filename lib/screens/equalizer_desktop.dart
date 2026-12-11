part of 'equalizer_screen.dart';

/// Muses on a computer, where the page is a compact utility layout.
bool _desktopEqualizer(BuildContext context) => false;

TextStyle _desktopNoteStyle(BuildContext context) {
  final theme = Theme.of(context);
  return TextStyle(
    fontFamily: theme.textTheme.bodyMedium?.fontFamily,
    fontSize: 11,
    height: 14 / 11,
    color: theme.colorScheme.onSurfaceVariant,
  );
}

TextStyle _desktopTextStyle(BuildContext context) {
  final theme = Theme.of(context);
  return TextStyle(
    fontFamily: theme.textTheme.bodyMedium?.fontFamily,
    fontSize: 13,
    height: 16 / 13,
    color: theme.colorScheme.onSurface,
  );
}
