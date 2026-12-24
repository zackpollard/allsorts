import 'dart:io';

import 'package:client/platform/shared/system_ways.dart';
import 'package:flutter_test/flutter_test.dart';

/// Asks the system of whichever computer this runs on. Nothing leaves it.
void main() {
  const sut = SystemWays();

  test('speaks from the same address towards each of its own', () async {
    final networks = await NetworkInterface.list(includeLoopback: true);
    final own = {for (final network in networks) ...network.addresses.where((address) => !address.isLinkLocal)};

    expect(own.map((address) => address.address), contains('127.0.0.1'));
    for (final InternetAddress(:address) in own) {
      expect(sut.findOwn(towards: address), address);
    }
  });

  // The last one leads nowhere without saying in which network. Other systems may choose one.
  for (final towards in ['localhost', '', '1.2.3', if (Platform.isLinux) 'fe80::1']) {
    test('knows no way to "$towards"', () => expect(sut.findOwn(towards: towards), isNull));
  }

  test('looks up names', () async {
    expect(await sut.lookUp('localhost'), anyOf(contains('127.0.0.1'), contains('::1')));
    // Too long to be anybody's, so no server is asked.
    expect(await sut.lookUp('${'x' * 64}.invalid'), isEmpty);
  });
}
