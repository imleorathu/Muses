import 'package:flutter_test/flutter_test.dart';
import 'package:muses/services/library_directory_index.dart';
import 'package:muses/services/shell_navigation_service.dart';

void main() {
  group('Folders bottom navigation & hierarchy', () {
    test('shellTabOrder places Folders in the bottom bar', () {
      final order = shellTabOrder(
        showRadio: true,
        showStore: false,
        settingsTab: false,
      );
      expect(order, contains(ShellTab.home));
      expect(order, contains(ShellTab.library));
      expect(order, contains(ShellTab.radio));
      expect(order, contains(ShellTab.folders));
    });

    test(
      'LibraryDirectoryIndex builds hierarchy, breadcrumbs, and scoped search',
      () {
        final index = LibraryDirectoryIndex.build(const [
          LibraryDirectoryEntry(
            source: 'local',
            id: '1',
            path:
                '/storage/emulated/0/Music/Tamil Songs/AR Rahman/Song 01.flac',
          ),
          LibraryDirectoryEntry(
            source: 'local',
            id: '2',
            path: '/storage/emulated/0/Music/Tamil Songs/Anirudh/Song 02.mp3',
          ),
          LibraryDirectoryEntry(
            source: 'local',
            id: '3',
            path: '/storage/emulated/0/Music/English Songs/Track 03.wav',
          ),
        ]);

        expect(index.root.trackCount, 3);
        expect(index.root.folders.map((f) => f.name), [
          'English Songs',
          'Tamil Songs',
        ]);

        final tamil = index.root.folders.firstWhere(
          (f) => f.name == 'Tamil Songs',
        );
        expect(tamil.trackCount, 2);
        expect(tamil.folders.map((f) => f.name), ['Anirudh', 'AR Rahman']);

        final rahman = tamil.folders.firstWhere((f) => f.name == 'AR Rahman');
        final breadcrumbs = index.ancestorsOf(rahman.key);
        expect(breadcrumbs.length, 3);
        expect(breadcrumbs.last.name, 'AR Rahman');

        // Scoped search inside Tamil Songs finds Anirudh, not English Songs.
        final scoped = index.searchFolders('english', scope: tamil);
        expect(scoped, isEmpty);

        final global = index.searchFolders('english', scope: index.root);
        expect(global.length, 1);
        expect(global.first.name, 'English Songs');
      },
    );
  });
}
