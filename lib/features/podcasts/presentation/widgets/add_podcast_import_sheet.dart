import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/podcasts/application/podcasty_import_provider.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/services/app_status_bar.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_progress_indicator.dart';
import 'package:muses/widgets/app_text_field.dart';
import 'package:muses/widgets/expressive_button.dart';
import 'package:muses/features/podcasts/presentation/widgets/podcast_common.dart';
import 'package:muses/features/podcasts/presentation/widgets/podcast_import_wording.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:muses/widgets/track_card.dart';

/// Opens the native Muses "Add Podcast" Liquid Glass window, matching
/// Radio's "Add a station" window (`showAddRadioStationSheet`).
Future<void> showAddPodcastImportSheet(BuildContext context) async {
  final started = await showAppBottomSheet<bool>(
    context: context,
    title: 'Add Podcast',
    useRootNavigator: true,
    builder: (_) => const AddPodcastForm(),
  );
  if (started == true && context.mounted) {
    showPodcastMessage(context, 'Preparing podcast for offline playback...');
  }
}

/// Import lifecycle state tracked inside the Add Podcast sheet.
enum _ImportStage {
  idle,
  checkingUrl,
  extractingMetadata,
  selectingAudio,
  downloadingAudio,
  extractingCaptions,
  processingArtwork,
  savingPodcast,
  verifyingFiles,
}

class _AddPodcastFormState extends ConsumerState<AddPodcastForm> {
  final _url = TextEditingController();

  _ImportStage _stage = _ImportStage.idle;
  String? _checkedUrl;
  Timer? _analysisDebounce;
  int _analysisGeneration = 0;
  String? _error;
  AnalyzedPodcastSource? _analyzed;
  String? _selectedAudioTrackId;
  final Set<String> _selectedFeedGuids = {};

  /// The active import job id, used to look up progress from the provider.
  String? _activeJobId;

  /// Playlist support
  bool _isPlaylist = false;
  Map<String, dynamic>? _playlistInfo;
  final Set<String> _selectedPlaylistVideoIds = {};

  @override
  void initState() {
    super.initState();
    _url.addListener(_onUrlChanged);
    // The URL field opens the keyboard at once. With the status bar hidden,
    // the keyboard's own status bar strip (light, drawn by its window, not
    // by Muses) would show as a white bar over this window: keep the real
    // bar above it while the window is open.
    AppStatusBar.reveal();
  }

  @override
  void dispose() {
    _analysisDebounce?.cancel();
    _url.dispose();
    _endStatusBarRevealAfterKeyboard();
    super.dispose();
  }

  void _onUrlChanged() {
    _analysisDebounce?.cancel();
    final link = _url.text.trim();
    if (link == _checkedUrl || _activeJobId != null) return;
    _analysisGeneration++;
    _checkedUrl = null;
    setState(() {
      _analyzed = null;
      _error = null;
      _stage = _ImportStage.idle;
      _isPlaylist = false;
    });
    if (link.isNotEmpty) {
      _analysisDebounce = Timer(const Duration(milliseconds: 350), _checkUrl);
    }
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _url.text = text;
    setState(() => _error = null);
    // The text listener handles clipboard and keyboard paste alike.
  }

  Future<void> _checkUrl() async {
    final link = _url.text.trim();
    if (link.isEmpty || (link == _checkedUrl && _error == null)) return;
    _analysisDebounce?.cancel();
    final generation = ++_analysisGeneration;
    setState(() {
      _stage = _ImportStage.checkingUrl;
      _error = null;
      _analyzed = null;
      _checkedUrl = link;
      _activeJobId = null;
      _isPlaylist = false;
      _playlistInfo = null;
      _selectedPlaylistVideoIds.clear();
      _selectedFeedGuids.clear();
    });
    try {
      final result = await ref
          .read(podcastyImportProvider.notifier)
          .analyzeUrl(link);
      if (!mounted || generation != _analysisGeneration) return;

      // Check if this is a playlist
      if (result?['sourceType'] == 'youtube_playlist') {
        setState(() {
          _stage = _ImportStage.extractingMetadata;
          _checkedUrl = link;
          _isPlaylist = true;
          _playlistInfo = result;
        });
        return;
      }

      if (result == null) {
        setState(() {
          _stage = _ImportStage.idle;
          _error = 'No metadata returned for this URL.';
        });
        return;
      }

      final analyzed = AnalyzedPodcastSource.fromMap(result);
      String? defaultAudio;
      if (analyzed.sourceType == 'youtube') {
        // The engine names the original track, or asks: never a guess here.
        defaultAudio = analyzed.audioTrackChoiceRequired
            ? null
            : analyzed.selectedAudioTrackId;
      } else if (analyzed.audioTracks.isNotEmpty) {
        final orig = analyzed.audioTracks
            .where((t) => t.isOriginal)
            .firstOrNull;
        defaultAudio = (orig ?? analyzed.audioTracks.first).trackId;
      }
      if (analyzed.episodes.isNotEmpty) {
        _selectedFeedGuids.add(analyzed.episodes.first.guid);
      }
      setState(() {
        _stage = _ImportStage.selectingAudio;
        _checkedUrl = link;
        _analyzed = analyzed;
        _selectedAudioTrackId = defaultAudio;
      });
    } catch (error) {
      if (!mounted || generation != _analysisGeneration) return;
      setState(() {
        _stage = _ImportStage.idle;
        _checkedUrl = link;
        _error = _cleanError(error);
      });
    }
  }

  Future<void> _playOffline() async {
    FocusScope.of(context).unfocus();
    final source = _analyzed;
    if (source == null && !_isPlaylist) return;
    if (_stage == _ImportStage.downloadingAudio ||
        _stage == _ImportStage.extractingCaptions ||
        _stage == _ImportStage.processingArtwork ||
        _stage == _ImportStage.savingPodcast ||
        _stage == _ImportStage.verifyingFiles) {
      return;
    }
    setState(() {
      _error = null;
    });
    final notifier = ref.read(podcastyImportProvider.notifier);

    try {
      if (_isPlaylist && _playlistInfo != null) {
        // Playlist import via native engine
        final videoIds = _selectedPlaylistVideoIds.toList();
        if (videoIds.isEmpty) {
          setState(() {
            _stage = _ImportStage.idle;
            _error = 'Select at least one episode.';
          });
          return;
        }
        var started = 0;
        for (final videoId in videoIds) {
          final url = 'https://www.youtube.com/watch?v=$videoId';
          if (await notifier.checkDuplicate(videoId: videoId, sourceUrl: url) !=
              null) {
            continue;
          }
          final jobId = await notifier.startYouTubeImport(
            source: AnalyzedPodcastSource(
              sourceType: 'youtube',
              normalizedUrl: url,
              videoId: videoId,
              title: (_playlistInfo!['playlistTitle'] ?? 'YouTube episode')
                  .toString(),
              channelName: (_playlistInfo!['playlistChannel'] ?? 'YouTube')
                  .toString(),
            ),
            extractCaptions: true,
          );
          _activeJobId ??= jobId;
          started++;
        }
        if (!mounted) return;
        if (started == 0) {
          setState(
            () => _error = 'Selected episodes are already in Your Podcasts.',
          );
          return;
        }
        setState(() {
          _stage = _ImportStage.downloadingAudio;
        });
      } else if (source != null) {
        if (source.sourceType == 'youtube') {
          final dup = await notifier.checkDuplicate(
            videoId: source.videoId,
            sourceUrl: source.normalizedUrl,
          );
          if (dup != null && mounted) {
            setState(() {
              _stage = _ImportStage.idle;
              _error = '"$dup" is already in Your Podcasts.';
            });
            return;
          }
          final jobId = await notifier.startYouTubeImport(
            source: source,
            preferredAudioTrackId: _selectedAudioTrackId,
            extractCaptions: true,
          );
          if (!mounted) return;
          setState(() {
            _activeJobId = jobId;
            _stage = _ImportStage.downloadingAudio;
          });
        } else if (source.sourceType == 'rss') {
          final chosen = source.episodes
              .where((e) => _selectedFeedGuids.contains(e.guid))
              .toList(growable: false);
          if (chosen.isEmpty) {
            setState(() {
              _stage = _ImportStage.idle;
              _error = 'Select at least one episode.';
            });
            return;
          }
          var started = 0;
          for (final ep in chosen) {
            final epId =
                'rss_${ep.guid.hashCode.toUnsigned(32).toRadixString(16)}';
            final dup = await notifier.checkDuplicate(
              episodeId: epId,
              sourceUrl: ep.audioUrl,
            );
            if (dup != null) continue;
            await notifier.startEpisodeImport(
              sourceType: 'rss',
              sourceUrl: ep.audioUrl,
              episodeId: epId,
              podcastId:
                  'rss_${source.normalizedUrl.hashCode.toUnsigned(32).toRadixString(16)}',
              title: ep.title,
              channelName: source.title,
              description: ep.description,
              audioUrl: ep.audioUrl,
              artworkUrl: ep.artworkUrl ?? source.artworkUrl,
              durationMs: ep.durationMs,
              publishedAtMs: ep.publishedAtMs,
              transcriptUrl: ep.transcriptUrl,
              transcriptMimeType: ep.transcriptMimeType,
              transcriptLanguage: ep.transcriptLanguage,
              extractCaptions: true,
            );
            started++;
          }
          if (started == 0 && mounted) {
            setState(() {
              _stage = _ImportStage.idle;
              _error = 'Selected episodes are already in Your Podcasts.';
            });
            return;
          }
        } else {
          final epId =
              'direct_${source.normalizedUrl.hashCode.toUnsigned(32).toRadixString(16)}';
          final dup = await notifier.checkDuplicate(
            episodeId: epId,
            sourceUrl: source.normalizedUrl,
          );
          if (dup != null && mounted) {
            setState(() {
              _stage = _ImportStage.idle;
              _error = '"$dup" is already in Your Podcasts.';
            });
            return;
          }
          await notifier.startEpisodeImport(
            sourceType: 'direct',
            sourceUrl: source.normalizedUrl,
            episodeId: epId,
            podcastId: 'direct_podcasts',
            title: source.title,
            channelName: source.channelName,
            description: source.description,
            audioUrl: source.normalizedUrl,
            artworkUrl: source.artworkUrl,
            durationMs: source.durationMs,
            publishedAtMs: DateTime.now().millisecondsSinceEpoch,
            extractCaptions: true,
          );
        }
      }

      // Do not pop the sheet here. The sheet stays open showing progress.
      // When the import completes, MainShell's
      // _openImportedYouTubePodcast listener fires (via
      // completedYouTubeImports()) and navigates to the Podcast Player
      // with automatic playback.
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _ImportStage.idle;
        _error = _cleanError(error);
      });
    }
  }

  String _cleanError(Object error) {
    final text = error.toString();
    final match = RegExp(
      r'PlatformException\([^,]+,\s*([^,]+),',
    ).firstMatch(text);
    if (match != null) return match.group(1)!.trim();
    return text.replaceFirst('Exception: ', '').trim();
  }

  bool get _busy =>
      _stage == _ImportStage.checkingUrl ||
      _stage == _ImportStage.downloadingAudio ||
      _stage == _ImportStage.extractingCaptions ||
      _stage == _ImportStage.savingPodcast;

  @override
  Widget build(BuildContext context) {
    // Watch the provider so the UI rebuilds when import progress changes.
    final state = ref.watch(podcastyImportProvider);
    final tokens = context.tokens;
    final colors = Theme.of(context).colorScheme;
    final pad = EdgeInsets.symmetric(horizontal: tokens.gapXl);
    final source = _analyzed;
    final job = _activeJobId != null ? state.jobs[_activeJobId] : null;
    final Widget primary;
    if (job?.isFailed == true) {
      primary = ExpressiveButton(
        onPressed: () async {
          final id = await ref
              .read(podcastyImportProvider.notifier)
              .retryJob(job!.jobId);
          if (mounted) {
            setState(() {
              _activeJobId = id;
              _stage = _ImportStage.downloadingAudio;
            });
          }
        },
        child: const Text('Retry import'),
      );
    } else if (source != null && !_busy) {
      final awaitingAudioChoice =
          source.sourceType == 'youtube' &&
          source.audioTrackChoiceRequired &&
          _selectedAudioTrackId == null;
      primary = ExpressiveButton(
        onPressed: awaitingAudioChoice ? null : _playOffline,
        child: const Text('Save for offline'),
      );
    } else if (_error != null) {
      primary = ExpressiveButton(
        onPressed: _checkUrl,
        child: const Text('Retry'),
      );
    } else if (_busy && job != null) {
      primary = const SizedBox.shrink();
    } else {
      primary = Text(
        _busy
            ? (job != null
                  ? podcastImportHeadline(job)
                  : 'Getting podcast details...')
            : 'Paste a video URL to get started.',
        textAlign: TextAlign.center,
      );
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: pad.copyWith(top: tokens.gapSm),
            child: AppTextField(
              controller: _url,
              autocorrect: false,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _checkUrl(),
              decoration: InputDecoration(
                labelText: 'Podcast URL',
                hintText: 'Enter podcast URL',
                suffixIcon: IconButton(
                  tooltip: 'Paste',
                  icon: const AppIcon.adaptive(Icons.content_paste),
                  onPressed: _busy ? null : _pasteClipboard,
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            SizedBox(height: tokens.gapMd),
            Padding(
              padding: pad,
              child: Text(
                _error!,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: colors.error),
              ),
            ),
          ],
          if (source != null && !_busy) ...[
            SizedBox(height: tokens.gapLg),
            _buildPreview(context, source),
            if (source.episodes.isNotEmpty) ...[
              SizedBox(height: tokens.gapMd),
              _buildEpisodePicker(context, source),
            ],
            if (source.sourceType == 'youtube' &&
                source.audioTrackChoiceRequired) ...[
              SizedBox(height: tokens.gapMd),
              _buildOriginalAudioChoice(context, source),
            ] else if (source.sourceType == 'youtube' &&
                source.audioTracks.length > 1 &&
                source.originalAudioLanguage != null) ...[
              SizedBox(height: tokens.gapSm),
              Padding(
                padding: pad,
                child: Text(
                  'Original audio: '
                  '${_originalTrackName(source) ?? source.originalAudioLanguage}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ] else if (source.sourceType != 'youtube' &&
                source.audioTracks.length > 1) ...[
              SizedBox(height: tokens.gapMd),
              _buildAudioTrackPicker(context, source),
            ],
            if (source.sourceType == 'youtube') ...[
              SizedBox(height: tokens.gapSm),
              Padding(
                padding: pad,
                child: Text(
                  _captionSummary(source),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
          if (_isPlaylist && _playlistInfo != null && !_busy) ...[
            SizedBox(height: tokens.gapLg),
            Padding(
              padding: pad,
              child: Text(
                (_playlistInfo!['playlistTitle'] ?? 'YouTube playlist')
                    .toString(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final item in (_playlistInfo!['items'] as List? ?? const []))
              if (item is Map && item['videoId'] is String)
                AppSheetOption.choice(
                  title: Text((item['title'] ?? item['videoId']).toString()),
                  selected: false,
                  onTap: () {
                    _url.text =
                        'https://www.youtube.com/watch?v=${item['videoId']}';
                  },
                ),
          ],
          if (_busy && job != null) ...[
            SizedBox(height: tokens.gapLg),
            Padding(
              padding: pad,
              child: _ImportProgress(job: job),
            ),
          ],
          SizedBox(height: tokens.gapLg),
          Padding(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [primary],
            ),
          ),
          SizedBox(height: tokens.gapLg),
        ],
      ),
    );
  }

  Widget _buildPreview(BuildContext context, AnalyzedPodcastSource source) {
    final duration = source.durationMs > 0
        ? podcastLengthLabel(context, Duration(milliseconds: source.durationMs))
        : null;
    final details = [source.channelName, ?duration].join(' · ');

    return TrackCardSegment(
      first: true,
      last: true,
      child: TrackCard(
        style: collectionTrackCardStyle(context),
        leadingArtwork: true,
        leading: PodcastArtwork(
          url: source.artworkUrl,
          size: context.tokens.coverList,
        ),
        title: source.title,
        subtitle: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Widget _buildAudioTrackPicker(
    BuildContext context,
    AnalyzedPodcastSource source,
  ) {
    final tokens = context.tokens;
    final tracks = source.audioTracks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tokens.gapXl),
          child: Text(
            'Audio Language & Quality',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(height: tokens.gapXs),
        for (final (i, track) in tracks.indexed)
          ConnectedGroupRow(
            index: i,
            count: tracks.length,
            child: AppSheetOption.choice(
              title: Text(
                track.isAutoDubbed
                    ? '${track.displayName} (auto dubbed)'
                    : track.isOriginal
                    ? '${track.displayName} (original)'
                    : track.displayName,
              ),
              subtitle: Text(
                [
                  if (track.languageInferredFromCaptions)
                    'Language inferred from captions',
                  if (track.languageCode != null) track.languageCode!,
                  if (track.container.isNotEmpty) track.container.toUpperCase(),
                  if (track.codec.isNotEmpty) track.codec,
                  if (track.bitrateKbps > 0) '${track.bitrateKbps} kbps',
                ].join(' • '),
              ),
              selected: _selectedAudioTrackId == track.trackId,
              onTap: () =>
                  setState(() => _selectedAudioTrackId = track.trackId),
            ),
          ),
      ],
    );
  }

  String? _originalTrackName(AnalyzedPodcastSource source) =>
      source.audioTracks.where((t) => t.isOriginal).firstOrNull?.displayName;

  /// Shown only when YouTube marks no track as the original among several.
  /// Dubbed and described tracks are left out: they are never the original.
  Widget _buildOriginalAudioChoice(
    BuildContext context,
    AnalyzedPodcastSource source,
  ) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final candidates = source.audioTracks
        .where((t) => !t.isDubbed && t.kind != 'descriptive')
        .toList(growable: false);
    final tracks = candidates.isEmpty ? source.audioTracks : candidates;
    String label(PodcastyAudioTrack track) => switch (track.kind) {
      'auto_dubbed' => '${track.displayName} (AI dubbed)',
      'dubbed' => '${track.displayName} (dubbed)',
      'descriptive' => '${track.displayName} (audio description)',
      _ => track.displayName,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tokens.gapXl),
          child: Text(
            'Original Audio Language',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.gapXl,
            tokens.gapXs,
            tokens.gapXl,
            tokens.gapXs,
          ),
          child: Text(
            'YouTube does not mark which audio is the original. '
            'Choose the language the video was recorded in.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        for (final (i, track) in tracks.indexed)
          ConnectedGroupRow(
            index: i,
            count: tracks.length,
            child: AppSheetOption.choice(
              title: Text(label(track)),
              subtitle: Text(
                [
                  if (track.languageCode != null) track.languageCode!,
                  if (track.codec.isNotEmpty) track.codec,
                  if (track.bitrateKbps > 0) '${track.bitrateKbps} kbps',
                ].join(' • '),
              ),
              selected: _selectedAudioTrackId == track.trackId,
              onTap: () =>
                  setState(() => _selectedAudioTrackId = track.trackId),
            ),
          ),
      ],
    );
  }

  /// Captions are always the original auto-generated ones, so this states
  /// the track instead of asking for one.
  String _captionSummary(AnalyzedPodcastSource source) {
    final original = source.captionTracks
        .where((track) => track.isOriginal)
        .firstOrNull;
    return original == null
        ? 'Original auto-generated captions are saved when YouTube has them.'
        : 'Original captions: ${original.label}';
  }

  Widget _buildEpisodePicker(
    BuildContext context,
    AnalyzedPodcastSource source,
  ) {
    final tokens = context.tokens;
    final episodes = source.episodes.take(12).toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tokens.gapXl),
          child: Text(
            'Episodes (${_selectedFeedGuids.length} selected)',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(height: tokens.gapXs),
        for (final (i, ep) in episodes.indexed)
          ConnectedGroupRow(
            index: i,
            count: episodes.length,
            child: AppSheetOption.choice(
              title: Text(
                ep.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: ep.durationMs > 0
                  ? Text(
                      podcastLengthLabel(
                        context,
                        Duration(milliseconds: ep.durationMs),
                      ),
                    )
                  : null,
              selected: _selectedFeedGuids.contains(ep.guid),
              onTap: () {
                setState(() {
                  if (_selectedFeedGuids.contains(ep.guid)) {
                    _selectedFeedGuids.remove(ep.guid);
                  } else {
                    _selectedFeedGuids.add(ep.guid);
                  }
                });
              },
            ),
          ),
      ],
    );
  }
}

/// Hides the status bar again (when the setting asks) only once the keyboard
/// has gone, so its strip is never left uncovered while it slides away.
void _endStatusBarRevealAfterKeyboard() {
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view == null || view.viewInsets.bottom <= 0) {
    AppStatusBar.endReveal();
    return;
  }
  var waitedMs = 0;
  Timer.periodic(const Duration(milliseconds: 50), (timer) {
    waitedMs += 50;
    if (view.viewInsets.bottom <= 0 || waitedMs >= 2000) {
      timer.cancel();
      // The keyboard window finishes hiding just after its inset reaches 0.
      Timer(const Duration(milliseconds: 120), AppStatusBar.endReveal);
    }
  });
}

/// ConsumerStatefulWidget wrapper so the form can read Riverpod providers.
class AddPodcastForm extends ConsumerStatefulWidget {
  const AddPodcastForm({super.key});

  @override
  ConsumerState<AddPodcastForm> createState() => _AddPodcastFormState();
}

/// Audio and captions are prepared side by side, so each shows its own line;
/// only the audio, which the engine measures, shows how far it has come.
class _ImportProgress extends StatelessWidget {
  const _ImportProgress({required this.job});

  final PodcastImportJobState job;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final captionLine = podcastImportCaptionLine(job);
    final captionsWorking =
        job.captionState == PodcastImportStates.extractingCaptions;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(podcastImportHeadline(job), style: theme.textTheme.bodyMedium),
        if (job.isFailed) ...[
          const SizedBox(height: 8),
          Text(
            podcastImportFailure(job),
            style: TextStyle(color: colors.error, fontSize: 12),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Text(podcastImportAudioLine(job), style: secondary),
          const SizedBox(height: 6),
          AppProgressIndicator.linear(
            value: podcastImportAudioFraction(job),
            wavy: false,
            minHeight: 2.5,
            semanticsLabel: podcastImportAudioLine(job),
          ),
          if (captionLine != null) ...[
            const SizedBox(height: 10),
            Text(captionLine, style: secondary),
            if (captionsWorking) ...[
              const SizedBox(height: 6),
              const AppProgressIndicator.linear(
                wavy: false,
                minHeight: 2.5,
                semanticsLabel: 'Preparing podcast captions',
              ),
            ],
          ],
        ],
      ],
    );
  }
}
