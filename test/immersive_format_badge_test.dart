import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/utils/audio_format_utils.dart';
import 'package:muses/utils/audio_quality_badge_policy.dart';
import 'package:muses/utils/library_format_filters.dart';
import 'package:muses/widgets/immersive_format_badge.dart';
import 'package:muses/widgets/lossless_mark.dart';

void main() {
  Future<void> showFormat(
    WidgetTester tester,
    String format, {
    String? codec,
    int depth = 16,
  }) async {
    final metadata = {'format': format, 'audio_codec': codec};
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Center(
          child: SizedBox(
            width: 120,
            height: 26,
            child: ImmersiveFormatBadge(
              metadata: metadata,
              quality: simpleAudioQualityLabel(
                format: detectedAudioFormatFromMetadata(metadata) ?? format,
                bitDepth: depth,
              )!,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final badge = find.byType(ImmersiveFormatBadge);
    final mark = find.descendant(
      of: badge,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is LosslessMark ||
            widget is CustomPaint && widget.painter != null,
      ),
    );
    expect(mark, findsWidgets, reason: format);
    expect(tester.takeException(), isNull);
  }

  testWidgets('every library format and its aliases get a mark and name', (
    tester,
  ) async {
    const labels = {
      'flac': 'FLAC Lossless',
      'alac': 'ALAC Lossless',
      'wav': 'WAV Lossless',
      'aiff': 'AIFF Lossless',
      'm4a': 'M4A',
      'aac': 'AAC',
      'mp3': 'MP3',
      'opus': 'OPUS',
      'ogg': 'OGG',
      'vorbis': 'Vorbis',
      'wv': 'WavPack',
      'ape': 'APE',
      'dsf': 'DSF',
      'dff': 'DFF',
      'mpc': 'MPC',
      'ac3': 'Dolby AC-3',
      'ac4': 'Dolby AC-4',
      'eac3': 'Dolby E-AC-3',
    };
    for (final entry in libraryFormatFilterAliases.entries) {
      for (final alias in entry.value) {
        await showFormat(tester, alias);
        expect(
          find.text(labels[alias == 'vorbis' ? alias : entry.key]!),
          findsOneWidget,
          reason: alias,
        );
      }
    }
  });

  testWidgets('identified codecs take precedence over generic containers', (
    tester,
  ) async {
    await showFormat(tester, 'm4a', codec: 'alac', depth: 24);
    expect(find.text('ALAC Hi-Res'), findsOneWidget);
    await showFormat(tester, 'm4a', codec: 'mp4a');
    expect(find.text('AAC'), findsOneWidget);
    await showFormat(tester, 'ogg', codec: 'opus');
    expect(find.text('OPUS'), findsOneWidget);
    await showFormat(tester, 'ogg', codec: 'vorbis');
    expect(find.text('Vorbis'), findsOneWidget);
    await showFormat(tester, 'wav', codec: 'pcm_s16le');
    expect(find.text('WAV Lossless'), findsOneWidget);
    await showFormat(tester, 'webm');
    expect(find.text('WEBM'), findsOneWidget);
  });
}
