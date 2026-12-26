import 'dart:math';

import '../constants.dart';
import 'connection.dart';
import 'custom_quality.dart';
import 'quality.dart';

/// Up to where the steps between two bitrates are how large. Of little, a little more makes a difference.
const _grains = [
  (upTo: 1000000, step: 100000),
  (upTo: 4000000, step: 200000),
  (upTo: 10000000, step: 500000),
  (upTo: 20000000, step: 1000000),
  (upTo: 40000000, step: 2000000),
  (upTo: mostBitrate, step: 5000000),
];

/// The bitrates that somebody goes through who puts a quality together, from the least on. After the last one comes no
/// limit at all.
final List<int?> bitrateSteps = [
  leastBitrate,
  for (final (index, (:upTo, :step)) in _grains.indexed)
    for (var rate = (index == 0 ? leastBitrate : _grains[index - 1].upTo) + step; rate <= upTo; rate += step) rate,
  null,
];

/// So many steps further [by] than [from], or back where that is negative. One that was typed can lie between two steps.
int? stepBitrate(int? from, {required int by}) {
  final last = bitrateSteps.length - 1;
  final place = switch (from) {
    null => last,
    final int from when by > 0 => bitrateSteps.lastIndexWhere((step) => step != null && step <= from),
    final int from => bitrateSteps.indexWhere((step) => step == null || step >= from),
  };
  return bitrateSteps[(place + by).clamp(0, last)];
}

/// What somebody [typed] in millions of bits a second, such as `4.5`. Null for what is no bitrate worth having.
int? readBitrate(String typed) {
  final bitrate = ((double.tryParse(typed) ?? 0) * 1000000).round();
  return bitrate >= leastBitrate && bitrate <= mostBitrate ? bitrate : null;
}

/// What somebody begins with who has not put any quality together yet: what they have now, or a bit less than the file.
CustomQuality beginCustom({Quality current = Quality.best, int? fileBitrate}) => CustomQuality(
  most: current.most ?? min(usualCustomBitrate, listQualities(fileBitrate: fileBitrate).firstOrNull ?? leastBitrate),
);
