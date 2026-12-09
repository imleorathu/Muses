import 'package:muses/services/link/client/link_client_discovery.dart';

/// Disabled mDNS browser (Muses Link removed).
class BonsoirLinkServiceBrowser implements LinkServiceBrowser {
  @override
  Future<Stream<LinkServiceEvent>> start() async => const Stream.empty();

  @override
  Future<void> stop() async {}
}
