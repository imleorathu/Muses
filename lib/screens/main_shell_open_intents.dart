part of 'main_shell.dart';

extension _MainShellOpenIntents on _MainShellState {
  void _listenForOpenIntents() {
    final audio = AudioFileOpenService.instance;
    _audioOpenSubscription = audio.requests.listen(_openAudioFiles);
    for (final files in audio.takePending()) {
      unawaited(_openAudioFiles(files));
    }
    final shares = ShareIntentService();
    _sharedFeedSubscription = shares.sharedUrlStream.listen((url) {
      shares.consumePendingUrl();
      unawaited(_openSharedFeed(url));
    });
    final pending = shares.consumePendingUrl();
    if (pending != null) unawaited(_openSharedFeed(pending));
  }

  Future<void> _openAudioFiles(List<OpenAudioFile> files) async {
    try {
      await ref.read(openAudioControllerProvider.notifier).open(files);
    } catch (error) {
      if (mounted) showOpenAudioError(context, error);
    }
  }

  Future<void> _openSharedFeed(String url) async {
    if (!mounted || !ref.read(settingsProvider).usesBuiltInPlayer) return;
    final feed = podcastFeedLink(url);
    if (feed == null) return;
    if (_tabs.contains(ShellTab.radio)) {
      radioTabPage.value = RadioTabPage.podcasts;
      _onShellTabRequested(ShellTab.radio);
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final navigator = ShellNavigationService.activeTabNavigator();
    if (navigator == null) return;
    unawaited(
      navigator.push<void>(
        SteadyPageRoute<void>(builder: (_) => PodcastShowScreen(feedUrl: feed)),
      ),
    );
  }
}
