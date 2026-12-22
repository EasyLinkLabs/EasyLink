import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:easylink/sky.dart';
import 'package:easylink/sky_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('all bilingual aliases resolve to their own bundled portrait', () async {
    expect(skyNames.length, 214);
    for (final (index, entry) in skyNames.entries.indexed) {
      expect(portraitIndex(entry.key), index);
      expect(portraitIndex(entry.value), index);
      expect(portraitIndex(nextName(entry.value)), isNot(index));
      expect(
        (await rootBundle.load('assets/v2/p$index.png')).getUint32(0),
        0x89504e47,
      );
    }
  });
  test('only collisions get numbers and existing names remain unique', () {
    expect(displayNames(['Mars', 'mars', 'Mars 01', 'Earth']), [
      'Mars 02',
      'mars 03',
      'Mars 01',
      'Earth',
    ]);
  });
}
