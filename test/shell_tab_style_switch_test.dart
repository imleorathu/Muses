import 'package:flutter_test/flutter_test.dart';
import 'package:muses/services/shell_navigation_service.dart';
import 'package:muses/utils/desktop_platform.dart';

void main() {
  test('Radio follows Library, Search follows the Store', () {
    expect(
      shellTabOrder(showRadio: true, showStore: true, settingsTab: false),
      [
        ShellTab.home,
        ShellTab.library,
        ShellTab.radio,
        ShellTab.repository,
        ShellTab.search,
      ],
    );
    expect(
      shellTabOrder(showRadio: false, showStore: false, settingsTab: false),
      [ShellTab.home, ShellTab.library, ShellTab.search],
    );
  });

  test('a phone bar holds Settings or Radio, never more than five', () {
    debugDesktopPlatformOverride = false;
    addTearDown(() => debugDesktopPlatformOverride = null);
    for (final muses in [false, true]) {
      for (final showRadio in [false, true]) {
        final settingsTab = shellSettingsIsTab(
          muses: muses,
          showRadio: showRadio,
        );
        // Material lists Settings while Radio is off; Muses never does.
        expect(settingsTab, !muses && !showRadio);
        for (final showStore in [false, true]) {
          final order = shellTabOrder(
            showRadio: showRadio,
            showStore: showStore,
            settingsTab: settingsTab,
          );
          expect(order.contains(ShellTab.settings), settingsTab);
          if (settingsTab) expect(order.last, ShellTab.settings);
          expect(order.length, lessThanOrEqualTo(5));
        }
      }
    }
  });

  test('desktop always lists Settings last', () {
    debugDesktopPlatformOverride = true;
    addTearDown(() => debugDesktopPlatformOverride = null);
    for (final muses in [false, true]) {
      for (final showRadio in [false, true]) {
        expect(shellSettingsIsTab(muses: muses, showRadio: showRadio), true);
      }
    }
    expect(
      shellTabOrder(showRadio: true, showStore: true, settingsTab: true).last,
      ShellTab.settings,
    );
  });
}
