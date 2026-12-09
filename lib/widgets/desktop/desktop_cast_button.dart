import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/cast_output.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/cast_device_picker.dart';

/// Opens the receivers of every kind on the network. The glyph shows an
/// active session, whose name the tooltip gives.
class DesktopCastButton extends StatelessWidget {
  const DesktopCastButton({super.key, this.output});

  /// The Cast session; [CastOutput.instance] when null.
  final CastOutput? output;

  @override
  Widget build(BuildContext context) {
    final output = this.output ?? CastOutput.instance;
    return ListenableBuilder(
      listenable: output,
      builder: (context, _) {
        final muses = context.isMuses;
        final colorScheme = Theme.of(context).colorScheme;
        return AppIconButton(
          key: const ValueKey('desktop-cast-button'),
          tooltip: output.connected
              ? output.deviceName ?? context.l10n.audioOutputCast
              : context.l10n.audioOutputCast,
          color: output.connected
              ? colorScheme.primary
              : muses
              ? colorScheme.onSurface
              : null,
          icon: AppIcon(
            output.connected ? Icons.cast_connected : Icons.cast,
            size: muses ? 18 : 24,
          ),
          onPressed: () => showCastDevicePicker(context, output: output),
        );
      },
    );
  }
}
