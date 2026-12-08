import 'package:client/core/release_notes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a later build shows the latest release notes', () {
    final notes = releaseNotesForBuild(141);
    expect(notes, isNotNull);
    expect(notes!.version, '0.1.0');
    expect(notes.sections.map((section) => section.title), [
      'New',
      'Improved',
      'Fixed',
    ]);
    expect(
      notes.sections.expand((section) => section.items),
      contains(contains('Nearby transfer works without internet')),
    );
  });

  test('an unlisted build uses the latest notes, not the old build', () {
    final latest = releaseNotesForBuild(141);
    expect(releaseNotesForBuild(140), same(latest));
    expect(releaseNotesForBuild(139), same(latest));
    expect(releaseNotesForBuild(1031), same(latest));
  });

  test('an older exact entry is still honored', () {
    final notes = releaseNotesForBuild(4);
    expect(notes, isNotNull);
    expect(
      notes!.sections.first.items,
      contains('Whatâ€™s New now appears once after each update.'),
    );
  });
}
