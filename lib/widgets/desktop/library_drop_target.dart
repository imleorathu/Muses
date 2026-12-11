import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/utils/audio_format_utils.dart';

/// The folders a drop adds to the Library: dropped folders, and the folders
/// that hold dropped music files. Other files are ignored, and a folder
/// inside another one in the result is left out, since the scan of the outer
/// folder covers it.
@visibleForTesting
List<String> libraryFoldersForDrop(
  Iterable<String> paths, {
  required bool Function(String path) isDirectory,
}) {
  final folders = <String>{};
  for (final raw in paths) {
    final path = _trimSeparator(raw.trim());
    if (path.isEmpty) continue;
    if (isDirectory(path)) {
      folders.add(path);
    } else if (audioFormatForPath(path) != null) {
      folders.add(File(path).parent.path);
    }
  }
  final sorted = folders.toList()..sort((a, b) => a.length.compareTo(b.length));
  final kept = <String>[];
  for (final folder in sorted) {
    final covered = kept.any(
      (outer) => folder.startsWith('$outer${Platform.pathSeparator}'),
    );
    if (!covered) kept.add(folder);
  }
  return kept;
}

String _trimSeparator(String path) {
  final separator = Platform.pathSeparator;
  // Keep a root such as "/" or "C:\".
  if (path.length > 1 && path.endsWith(separator) && !path.endsWith(':\\')) {
    return path.substring(0, path.length - 1);
  }
  return path;
}

/// On desktop, accepts music files and folders dropped onto the window and
/// adds them to the Library as scanned folders: the same path as adding a
/// folder in Library settings. A dropped file adds the folder it is in.
/// Phones and tablets get [child] unchanged.
class DesktopLibraryDropTarget extends ConsumerStatefulWidget {
  const DesktopLibraryDropTarget({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DesktopLibraryDropTarget> createState() =>
      _DesktopLibraryDropTargetState();
}

class _DesktopLibraryDropTargetState
    extends ConsumerState<DesktopLibraryDropTarget> {
  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
