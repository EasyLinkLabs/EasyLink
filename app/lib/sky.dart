import 'dart:math';
import 'sky_data.dart';
import 'strings.dart';

int portraitIndex(String alias) {
  final key = alias.trim().toLowerCase();
  return skyNames.entries.toList().indexWhere(
    (e) => e.key.toLowerCase() == key || e.value == key,
  );
}

String nextName([String previous = '']) {
  final old = portraitIndex(previous);
  final choices = skyNames.entries.toList();
  if (old >= 0) choices.removeAt(old);
  final pick = choices[Random.secure().nextInt(choices.length)];
  return useEnglish ? pick.key : pick.value;
}

List<String> displayNames(List<String> names) {
  final keys = names.map((e) => e.trim().toLowerCase()).toList();
  final used = keys.toSet();
  final counts = <String, int>{};
  return List.generate(names.length, (i) {
    final key = keys[i];
    if (keys.indexOf(key) == keys.lastIndexOf(key)) return names[i];
    var rank = counts[key] ?? 0;
    String suffix;
    do {
      suffix = (++rank).toString().padLeft(2, '0');
    } while (!used.add('$key $suffix'));
    counts[key] = rank;
    return '${names[i]} $suffix';
  });
}
