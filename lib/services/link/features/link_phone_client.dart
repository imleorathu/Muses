import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/services/link/link_client_api.dart';

/// Muses Link's phone features always run: Muses is an Android app.
bool get isLinkPhonePlatform => true;

/// The paired desktop's name for labels such as "Play on Studio PC".
String linkDesktopName(LinkClientApi client) {
  final name = client.server.name.trim();
  return name.isEmpty ? 'Muses' : name;
}

/// The paired desktop's session on a phone, or null when none is paired or
/// this is the desktop app. Phone UI shows link actions only while it is set.
final linkPhoneClientProvider = Provider<LinkClientApi?>((ref) {
  final client = ref.watch(linkActiveClientProvider);
  return isLinkPhonePlatform ? client : null;
});

/// The connection state of [linkPhoneClientProvider]'s session.
final linkConnectionStateProvider =
    StreamProvider.autoDispose<LinkConnectionState>((ref) {
      final client = ref.watch(linkPhoneClientProvider);
      if (client == null) return Stream.value(LinkConnectionState.disconnected);
      return Stream<LinkConnectionState>.multi((listener) {
        listener.add(client.connectionState);
        final subscription = client.connectionStates.listen(
          listener.add,
          onError: listener.addError,
        );
        listener.onCancel = subscription.cancel;
      });
    });
