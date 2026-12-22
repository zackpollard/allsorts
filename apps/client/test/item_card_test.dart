import 'package:client/components/item_card.dart';
import 'package:client/i18n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return loadStrings();
  });

  const episode = BaseItemDto({
    'Type': 'Episode',
    'Name': 'The Lamp',
    'SeriesName': 'Harbour Lights',
    'ParentIndexNumber': 2,
    'IndexNumber': 3,
    'RunTimeTicks': 25200000000,
  });

  test('an episode among others leads with its series', () {
    expect(captionAnywhere(episode), (title: 'Harbour Lights', detail: 'S2 E3 · The Lamp'));
  });

  test('an episode on its series page leads with its own name', () {
    expect(captionInSeries(episode), (title: 'The Lamp', detail: 'S2 E3 · 42m'));
  });

  test('a film shows its year, if known', () {
    expect(captionAnywhere(const BaseItemDto({'Type': 'Movie', 'Name': 'Low Tide', 'ProductionYear': 2019})), (
      title: 'Low Tide',
      detail: '2019',
    ));
    expect(captionAnywhere(const BaseItemDto({'Type': 'Movie', 'Name': 'Low Tide'})).detail, isNull);
  });
}
