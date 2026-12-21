import 'english.dart';

// Initialize before constructing controllers. Native protocol values and user
// data never go through a translation lookup.
bool useEnglish = false;
final _slot = RegExp(r'\{(\d+)\}');

String tr(String template, [List<Object?> values = const []]) {
  final text = useEnglish ? englishMessages[template] ?? template : template;
  if (values.isEmpty) return text;
  return text.replaceAllMapped(
    _slot,
    (m) => values[int.parse(m[1]!)].toString(),
  );
}
