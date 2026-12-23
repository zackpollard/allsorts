import 'package:flutter/services.dart';

/// Leaves what is in front, as the Back key of a remote does: this is the message a TV sends for it.
void goBack() => ServicesBinding.instance.channelBuffers.push(
  SystemChannels.navigation.name,
  SystemChannels.navigation.codec.encodeMethodCall(const MethodCall('popRoute')),
  (_) {},
);
