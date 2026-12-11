part of 'queue_tab.dart';

extension _QueueTabFilterSheet on _QueueTabState {
  void _showFilterSheet(BuildContext context) {
    String? tempSource = _filterSource;
    String? tempQuality = _filterQuality;
    String? tempFormat = _filterFormat;
    String? tempMetadata = _filterMetadata;
    String tempSortMode = _sortMode;

    _showLibraryOptionsSheet<void>(
      context,
      builder: (context, scrollController) => StatefulBuilder(
        builder: (context, setSheetState) {
          final canReset =
              tempSource != null ||
              tempQuality != null ||
              tempFormat != null ||
              tempMetadata != null ||
              tempSortMode != 'latest';
          void reset() => setSheetState(() {
            tempSource = null;
            tempQuality = null;
            tempFormat = null;
            tempMetadata = null;
            tempSortMode = 'latest';
          });
          void apply() {
            _setState(() {
              _filterSource = tempSource;
              _filterQuality = tempQuality;
              _filterFormat = tempFormat;
              _filterMetadata = tempMetadata;
              _resetLibraryPaging();
            });
            if (tempSortMode != _sortMode) {
              ref
                  .read(settingsProvider.notifier)
                  .setHistorySortMode(tempSortMode);
            }
            Navigator.pop(context);
            if (widget.librarySection == null &&
                isAlbumCompletenessFilter(tempMetadata)) {
              _animateToFilterPage(_filterModes.indexOf('albums'));
            }
          }

          return AppBottomSheet(
            title: context.l10n.libraryFilterTitle,
            titleTrailing: ExpressiveButton(
              text: true,
              // Greyed while there is nothing to reset.
              onPressed: canReset ? reset : null,
              child: Text(context.l10n.libraryFilterReset),
            ),
            child: SingleChildScrollView(
              controller: scrollController,
              // The same start edge as the sheet's title.
              padding: EdgeInsets.fromLTRB(
                context.tokens.gapXl,
                8,
                context.tokens.gapXl,
                16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.libraryFilterSource,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (value, label) in _filterSourceOptions(
                        context,
                      ))
                        AppChoiceChip(
                          label: Text(label),
                          selected: tempSource == value,
                          onSelected: (_) =>
                              setSheetState(() => tempSource = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Text(
                    context.l10n.libraryFilterQuality,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (value, label) in _filterQualityOptions(
                        context,
                      ))
                        AppChoiceChip(
                          label: Text(label),
                          selected: tempQuality == value,
                          onSelected: (_) =>
                              setSheetState(() => tempQuality = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Text(
                    context.l10n.libraryFilterFormat,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      AppChoiceChip(
                        label: Text(context.l10n.libraryFilterAll),
                        selected: tempFormat == null,
                        onSelected: (_) =>
                            setSheetState(() => tempFormat = null),
                      ),
                      for (final format in libraryFormatFilterAliases.keys)
                        AppChoiceChip(
                          label: Text(_filterFormatLabel(format)),
                          selected: tempFormat == format,
                          onSelected: (_) =>
                              setSheetState(() => tempFormat = format),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Text(
                    context.l10n.libraryFilterMetadata,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (value, label) in _filterMetadataOptions(
                        context,
                      ))
                        AppChoiceChip(
                          label: Text(label),
                          selected: tempMetadata == value,
                          onSelected: (_) =>
                              setSheetState(() => tempMetadata = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  Text(
                    context.l10n.libraryFilterSort,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in _availableLibrarySortModes)
                        AppChoiceChip(
                          label: Text(_sortLabel(context, mode)),
                          selected: tempSortMode == mode,
                          onSelected: (_) =>
                              setSheetState(() => tempSortMode = mode),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  SizedBox(
                    width: double.infinity,
                    child: AppDialogAction(
                      filled: true,
                      onPressed: apply,
                      child: Text(context.l10n.libraryFilterApply),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<(String?, String)> _filterSourceOptions(BuildContext context) => [
    (null, context.l10n.libraryFilterAll),
    ('downloaded', context.l10n.libraryFilterDownloaded),
    ('local', context.l10n.libraryFilterLocal),
    ('on-device', offlineDeviceFilterLabel(context)),
  ];

  List<(String?, String)> _filterQualityOptions(BuildContext context) => [
    (null, context.l10n.libraryFilterAll),
    ('hires', context.l10n.libraryFilterQualityHiRes),
    ('cd', context.l10n.libraryFilterQualityCD),
    ('lossy', context.l10n.libraryFilterQualityLossy),
  ];

  String _filterFormatLabel(String format) => switch (format) {
    'm4a' => 'M4A / MP4',
    'wv' => 'WavPack',
    _ => format.toUpperCase(),
  };

  List<(String?, String)> _filterMetadataOptions(BuildContext context) {
    final l10n = context.l10n;
    return [
      (null, l10n.libraryFilterAll),
      ('complete', l10n.libraryFilterMetadataComplete),
      ('missing-any', l10n.libraryFilterMetadataMissingAny),
      ('missing-year', l10n.libraryFilterMetadataMissingYear),
      ('missing-genre', l10n.libraryFilterMetadataMissingGenre),
      ('missing-album-artist', l10n.libraryFilterMetadataMissingAlbumArtist),
      ('missing-track-number', l10n.libraryFilterMetadataMissingTrackNumber),
      ('missing-disc-number', l10n.libraryFilterMetadataMissingDiscNumber),
      ('missing-artist', l10n.libraryFilterMetadataMissingArtist),
      ('incorrect-isrc-format', l10n.libraryFilterMetadataIncorrectIsrcFormat),
      ('missing-isrc', l10n.libraryFilterMetadataMissingIsrc),
      ('missing-label', l10n.libraryFilterMetadataMissingLabel),
      ('missing-lyrics', l10n.libraryFilterMetadataMissingLyrics),
      ('has-replaygain', l10n.libraryFilterMetadataHasReplayGain),
      ('missing-replaygain', l10n.libraryFilterMetadataMissingReplayGain),
      (incompleteAlbumFilter, l10n.libraryFilterIncompleteAlbums),
      (unknownAlbumCompletenessFilter, l10n.libraryAlbumCompletenessUnknown),
    ];
  }
}
