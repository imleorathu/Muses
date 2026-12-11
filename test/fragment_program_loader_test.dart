// ignore_for_file: implementation_imports
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/src/engine/fragment_program_loader.dart';

void main() {
  test('callers asking for one shader at once share a single load', () async {
    final first = loadFragmentProgram('missing/shared_load.frag');
    final second = loadFragmentProgram('missing/shared_load.frag');
    expect(identical(first, second), isTrue);
    await expectLater(first, throwsA(anything));
  });

  test('a failed load is tried again', () async {
    final failed = loadFragmentProgram('missing/retried_load.frag');
    await expectLater(failed, throwsA(anything));
    final retried = loadFragmentProgram('missing/retried_load.frag');
    expect(identical(failed, retried), isFalse);
    await expectLater(retried, throwsA(anything));
  });
}
