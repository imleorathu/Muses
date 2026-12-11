# Theme Layer

The app has two visual styles, chosen in Appearance settings and stored as
`AppThemeStyle { material, muses }` (`lib/models/theme_settings.dart`,
preference key `theme_style`, loaded by `lib/providers/theme_provider.dart`):

- **Material**: Material 3 with dynamic color or a seed color, optional AMOLED
  surfaces, and Material 3 Expressive motion and components.
- **Muses**: the Flutter counterpart of Muses's iPhone visual system: iOS
  system colors, Cupertino typography and icons, and glass surfaces. Its
  palette is kept independent of wallpaper colors.

Both styles still produce a Flutter `ThemeData` with `useMaterial3: true`, so
widgets read `Theme.of(context).colorScheme` and `textTheme` the same way.
Muses maps its colors onto Material 3 `ColorScheme` roles instead of
replacing them.

## Files

| File | Role |
| --- | --- |
| `lib/theme/dynamic_color_wrapper.dart` | `DynamicColorWrapper`, used by `lib/app/app.dart`. Builds the light and dark `ThemeData` for the selected style |
| `lib/theme/app_theme.dart` | `AppTheme.light` and `AppTheme.dark`: Material 3 component themes over a `ColorScheme` |
| `lib/theme/app_tokens.dart` | `AppTokens`, a `ThemeExtension` with the shared radii, spacing, cover sizes and header metrics |
| `lib/theme/muses_theme.dart` | `MusesTheme`: the Muses `ThemeExtension`, its `ThemeData` builder, `context.isMuses`, `MusesSettingsTheme` |
| `lib/theme/muses_icons.dart` | `musesIconFor` (Material icon to Cupertino icon) and `context.adaptiveIcon` |
| `lib/theme/material_symbols.dart` | Material Symbols Rounded counterparts of `Icons.*` for the Material style |
| `lib/theme/material_expressive.dart` | `materialExpressiveEnabled` and `MaterialExpressiveScope`, the bridge to the Material UI and Material 3 Expressive packages |
| `lib/theme/app_motion.dart` | `AppMotionSpec`, `SpringCurve` and `AppMotion` spring presets |
| `lib/theme/cover_palette.dart` | `CoverPalette`, `HeaderPalette`, `CoverPaletteBuilder` and `CoverSourceColorBuilder`: colors extracted from artwork |
| `lib/theme/player_artwork_theme.dart` | `PlayerArtworkTheme`: the current track's artwork scheme for the Material player surfaces, through a local `Theme` |

## How a Theme Is Built

`DynamicColorWrapper` watches `themeProvider` and the custom font provider.

- Material: `DynamicColorBuilder` supplies the wallpaper scheme when dynamic
  color is on; otherwise `ColorScheme.fromSeed` uses the seed color. AMOLED
  replaces the dark surfaces with black and near-black. `AppTheme` then adds
  component themes and registers `AppTokens.standard`.
- Muses: `MusesTheme.build(brightness, ...)` takes the Muses accent
  (`MusesAccent`, red by default), the system-font and custom-font choices,
  glass clarity (default 0.75) and glass outlines. It seeds a `ColorScheme`
  from the accent and overrides the roles with iOS grouped colors (for
  example `#F2F2F7` and `#1C1C1E`). Text uses Cupertino styles. The font is
  the custom font when one is set; otherwise the Cupertino system font
  (`CupertinoSystemText`, SF on Apple) on iOS and macOS or when the system
  font is chosen, and Inter elsewhere. It registers its own
  `MusesTheme.tokens`, a copy of `AppTokens.standard` with different radii
  (smaller for most shapes, larger for sheets) and iOS title sizes, and
  removes ink splashes.

`MusesTheme.build` caches up to 16 base themes; changing only glass clarity
or outlines reuses the cached theme. Use `MusesTheme.fromContext` to rebuild
a local surface (another brightness or chrome color) without losing the
user's Muses preferences.

## Using the Layer in Widgets

- Read tokens with `context.tokens`, not `Theme.of(context).extension`. It
  falls back to `AppTokens.standard` outside a themed subtree.
- Branch on `context.isMuses`, which is true when the nearest `Theme` carries
  a `MusesTheme` extension. Because it follows the nearest `Theme`, a
  subtree can be switched by wrapping it in another theme.
- Keep `Icons.*` at call sites and pass them through `context.adaptiveIcon`;
  Muses then shows the Cupertino glyph from `musesIconFor`.
- Gate Material 3 Expressive motion with `materialExpressiveEnabled` (false
  for Muses and when the OS asks for reduced motion). `AppMotion` presets
  return the call site's fallback spec in those cases.
- Wrap settings pages in `MusesSettingsTheme` for iOS inset grouped
  surfaces; it does nothing in the Material style.

## Muses Outside This Folder

- Glass rendering level: `MusesGlassLevel` (`flat`, `frosted`, `liquid`) and
  `musesGlassLevelProvider` in `lib/providers/runtime_profile_provider.dart`
  choose how much glass a device renders.
- Muses widgets live in `lib/widgets/muses_*.dart`, for example `MusesGlass`
  in `lib/widgets/muses_chrome.dart`. Muses-only screens are
  `lib/screens/muses_library_screen.dart` and
  `lib/screens/track_metadata_muses.dart`; most other screens branch on
  `context.isMuses`.

## Tests

`test/design_system_test.dart` checks that `AppTokens` is registered on the
Material themes (`AppTokens.standard`) and on Muses (`MusesTheme.tokens`),
the Muses dark accent, and Muses's font families and letter spacing. Muses
widgets have their own `test/muses_*_test.dart` suites.
