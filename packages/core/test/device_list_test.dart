import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'cast_context.dart' show den, kitchen, speaker;

SessionInfoDto newApp(String id, {String? address}) =>
    SessionInfoDto.of(id: id, deviceName: 'App $id', remoteEndPoint: address);

void main() {
  late DeviceList sut;
  setUp(() => sut = DeviceList());

  List<String> show({List<SessionInfoDto> apps = const [], List<CastNeighbour> casts = const []}) => [
    for (final device in sut.update(apps: apps, casts: casts)) device.id,
  ];

  test('has the apps first and then what was found', () {
    expect(show(apps: [newApp('web')], casts: [den, kitchen]), ['web', 'den', 'kitchen']);
  });

  test('puts whatever comes later at the end', () {
    show(casts: [den]);

    expect(show(apps: [newApp('web')], casts: [den]), ['den', 'web']);
    expect(show(apps: [newApp('web')], casts: [den, kitchen]), ['den', 'web', 'kitchen']);
  });

  test('leaves out what is gone, and puts it at the end when it is back', () {
    show(apps: [newApp('web')], casts: [den, kitchen]);

    expect(show(casts: [kitchen]), ['kitchen']);
    expect(show(casts: [den, kitchen]), ['kitchen', 'den']);
  });

  test('keeps two with one name apart', () {
    final (:id, :name, :model, :address, :port, :hasPicture) = den;
    final twin = (id: 'twin', name: name, model: model, address: '$address$id', port: port, hasPicture: hasPicture);

    expect(show(casts: [den, twin]), ['den', 'twin']);
    expect(show(casts: [twin, den]), ['den', 'twin']);
  });

  for (final (written, address) in [('as it is', den.address), ('as a newer one', '::ffff:${den.address}')]) {
    test('has a TV once, as the app that is open there, with its address written $written', () {
      expect(
        show(
          apps: [newApp('tv', address: address)],
          casts: [den, kitchen],
        ),
        ['tv', 'kitchen'],
      );
    });
  }

  test('leaves a TV where it is when an app is opened or closed there', () {
    final app = newApp('tv', address: den.address);
    show(casts: [den, kitchen]);

    expect(show(apps: [app], casts: [den, kitchen]), ['tv', 'kitchen']);
    expect(show(casts: [den, kitchen]), ['den', 'kitchen']);
  });

  test('keeps a group of speakers that a TV belongs to, which has the address of that', () {
    final (:id, :name, :model, address: _, :port, :hasPicture) = speaker;
    final group = (id: id, name: name, model: model, address: den.address, port: port, hasPicture: hasPicture);
    final app = newApp('tv', address: den.address);

    expect(show(casts: [den, group]), ['den', 'kitchen']);
    expect(show(apps: [app], casts: [den, group]), ['tv', 'kitchen']);
  });

  test('does not take apps of which nothing is known for one', () {
    show(apps: [newApp('a'), newApp('b')]);

    expect(show(apps: [newApp('b'), newApp('c')]), ['b', 'c']);
  });
}
