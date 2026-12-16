import 'package:audio_service/audio_service.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/features/song_share/presentation/song_share_card.dart';
import 'package:muses/features/song_share/presentation/song_share_preview_screen.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/widgets/app_icon_button.dart';

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('renders square artwork at 9:16 360x640 logical size', (
    tester,
  ) async {
    _setPhoneViewport(tester);
    await tester.pumpWidget(
      _wrap(
        SongShareCard(
          data: const SongShareData(
            title: 'Miss Americana & The Heartbreak Prince',
            artist: 'Taylor Swift',
            album: 'Lover',
            releaseYear: '2019',
          ),
          coverColor: const Color(0xFFF3B5C8),
          artworkOverride: const SizedBox.square(
            dimension: 300,
            child: ColoredBox(color: Color(0xFFF3B5C8)),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byType(SongShareCard)), const Size(360, 640));
    expect(find.text('Miss Americana & The Heartbreak Prince'), findsOneWidget);
    expect(find.text('Taylor Swift'), findsOneWidget);
    expect(find.text('Muses'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rectangular artwork fills square cleanly without overflow', (
    tester,
  ) async {
    _setPhoneViewport(tester);
    await tester.pumpWidget(
      _wrap(
        SongShareCard(
          data: const SongShareData(
            title: 'Wide Cover Track',
            artist: 'Artist Name',
          ),
          coverColor: const Color(0xFF7BA7D9),
          artworkOverride: const SizedBox(
            width: 480,
            height: 240,
            child: ColoredBox(color: Color(0xFF7BA7D9)),
          ),
        ),
      ),
    );
    await tester.pump();

    final aspectRatio = find.descendant(
      of: find.byType(SongShareCard),
      matching: find.byType(AspectRatio),
    );
    final artSize = tester.getSize(aspectRatio);
    expect(artSize.width, closeTo(artSize.height, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('very long song title wraps cleanly without overflow', (
    tester,
  ) async {
    _setPhoneViewport(tester);
    const longTitle =
        'A Remarkably Long Song Title That Continues Across Multiple Lines '
        'Featuring Several Collaborators And Deluxe Remastered Edition Notes';
    await tester.pumpWidget(
      _wrap(
        SongShareCard(
          data: const SongShareData(
            title: longTitle,
            artist: 'Primary Artist, Featured Artist & Guest Ensemble',
          ),
          coverColor: const Color(0xFFE0B088),
          artworkOverride: const ColoredBox(color: Color(0xFFE0B088)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(longTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing artwork renders Muses placeholder cleanly', (
    tester,
  ) async {
    _setPhoneViewport(tester);
    await tester.pumpWidget(
      _wrap(
        const SongShareCard(
          data: SongShareData(
            title: 'Local Unlabeled Recording',
            artist: 'Unknown Artist',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Local Unlabeled Recording'), findsOneWidget);
    expect(find.text('Unknown Artist'), findsOneWidget);
    expect(find.text('Muses'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('captures exact 1080x1920 image at 3x pixelRatio', (
    tester,
  ) async {
    _setPhoneViewport(tester);
    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      _wrap(
        RepaintBoundary(
          key: boundaryKey,
          child: SongShareCard(
            data: const SongShareData(
              title: 'Export Resolution Check',
              artist: 'Muses Artist',
            ),
            coverColor: const Color(0xFFD9A6C8),
            artworkOverride: const ColoredBox(color: Color(0xFFD9A6C8)),
          ),
        ),
      ),
    );
    await tester.pump();

    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await tester.runAsync(
      () => boundary.toImage(pixelRatio: songShareCardPixelRatio),
    );
    expect(image, isNotNull);
    expect(image!.width, 1080);
    expect(image.height, 1920);
    image.dispose();
  });

  testWidgets('SongSharePreviewScreen displays card, Share, and Close', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SongSharePreviewScreen(
          data: const SongShareData(
            title: 'Preview Song',
            artist: 'Preview Artist',
          ),
          artworkOverride: const ColoredBox(color: Color(0xFFC5B4E3)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Share Song'), findsOneWidget);
    expect(find.text('Preview Song'), findsOneWidget);
    expect(find.text('Preview Artist'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Style'), findsWidgets);
    expect(find.byType(AppIconButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('SongShareData.fromMediaItem extracts local file and release year', () {
    final item = MediaItem(
      id: '/storage/emulated/0/Music/track.flac',
      title: 'Local FLAC Song',
      artist: 'Local Artist',
      album: 'Local Album',
      artUri: Uri.file('/storage/emulated/0/Music/cover.jpg'),
      extras: const {'releaseYear': '2024-05-10'},
    );
    final data = SongShareData.fromMediaItem(item);
    expect(data.title, 'Local FLAC Song');
    expect(data.artist, 'Local Artist');
    expect(data.album, 'Local Album');
    expect(data.songFile, '/storage/emulated/0/Music/track.flac');
    expect(data.releaseYear, '2024');
    expect(data.shareCaption(), 'Local FLAC Song - Local Artist');
  });
}
