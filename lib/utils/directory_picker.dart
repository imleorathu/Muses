import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

/// Shows the system folder picker and returns the folder's path,
/// without the trailing separator of the picker's directory URI.
Future<String?> pickDirectoryPath({
  String? dialogTitle,
  String? initialDirectory,
}) async {
  final uri = await FilePicker.pickDirectory(
    dialogTitle: dialogTitle,
    initialDirectory: initialDirectory,
  );
  if (uri == null || !uri.isScheme('file')) return null;
  return p.normalize(uri.toFilePath(windows: false));
}
