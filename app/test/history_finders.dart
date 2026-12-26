import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Tooltip;

// The mobile button supplies its own semantics label. flutter_test.byTooltip
// cannot see an excluded material_ui tooltip through the underlying RawTooltip.
Finder fileActionTooltips() => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == '文件操作',
  description: '文件操作 tooltip',
);
