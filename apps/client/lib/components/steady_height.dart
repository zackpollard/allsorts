import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Is never less high than it once was, so that nothing beside it moves away from a finger while its words change.
class SteadyHeight extends SingleChildRenderObjectWidget {
  const SteadyHeight({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSteadyHeight();
}

class _RenderSteadyHeight extends RenderProxyBox {
  double _height = 0;
  double _width = 0;

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    final Size(:width, :height) = child!.size;
    _height = width == _width ? max(_height, height) : height;
    _width = width;
    size = constraints.constrain(Size(width, _height));
  }
}
