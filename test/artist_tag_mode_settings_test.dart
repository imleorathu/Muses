import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/utils/artist_utils.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('primary artist mode survives settings round trips', () {
    final settings = const AppSettings().copyWith(
      artistTagMode: artistTagModePrimary,
    );
    expect(
      AppSettings.fromJson(settings.toJson()).artistTagMode,
      artistTagModePrimary,
    );
  });
}
