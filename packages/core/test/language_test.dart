import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('matchLanguage', () {
    const available = ['en', 'da', 'nb', 'pt', 'pt-BR', 'zh-Hans', 'zh-Hant', 'he'];
    for (final (wanted, expected) in [
      ('da', 'da'),
      ('da-DK', 'da'),
      ('DA_dk', 'da'),
      ('pt-BR', 'pt-BR'),
      ('pt-PT', 'pt'),
      ('no', 'nb'),
      ('iw-IL', 'he'),
      ('zh-CN', 'zh-Hans'),
      ('zh-TW', 'zh-Hant'),
      ('zh-Hant-HK', 'zh-Hant'),
      ('fi-FI', null),
      ('', null),
    ]) {
      test('gives $expected to someone who asks for "$wanted"', () {
        expect(matchLanguage(wanted, available), expected);
      });
    }

    test('settles for the same language from another country', () {
      expect(matchLanguage('pt-PT', ['en', 'pt-BR']), 'pt-BR');
    });

    test('does not offer Chinese in the other way of writing', () {
      expect(matchLanguage('zh-TW', ['en', 'zh-Hans']), isNull);
    });
  });

  group('LanguageTag', () {
    for (final (tag, order, usesTwelveHours) in [
      ('en-US', DateOrder.monthFirst, true),
      ('en-GB', DateOrder.dayFirst, false),
      ('en-AU', DateOrder.dayFirst, true),
      ('es-US', DateOrder.dayFirst, true),
      ('da-DK', DateOrder.dayFirst, false),
      ('ja-JP', DateOrder.yearFirst, false),
      ('en', DateOrder.dayFirst, false),
    ]) {
      test('knows dates and clocks in $tag', () {
        final sut = LanguageTag.parse(tag);

        expect((sut.dateOrder, sut.usesTwelveHours), (order, usesTwelveHours));
      });
    }

    test('knows which languages run from right to left', () {
      expect(
        [
          for (final tag in ['ar-EG', 'he', 'iw', 'da', 'en-GB']) LanguageTag.parse(tag).isRightToLeft,
        ],
        [true, true, true, false, false],
      );
    });
  });

  group('pluralForm', () {
    const one = PluralForm.one;
    const two = PluralForm.two;
    const few = PluralForm.few;
    const many = PluralForm.many;
    const other = PluralForm.other;
    for (final (language, forms) in [
      ('en', {0: other, 1: one, 2: other, 21: other}),
      ('da', {0: other, 1: one, 2: other}),
      ('fr', {0: one, 1: one, 2: other}),
      ('ja', {1: other, 2: other}),
      ('ru', {1: one, 2: few, 5: many, 11: many, 12: many, 21: one, 22: few, 111: many}),
      ('hr', {1: one, 3: few, 5: other, 13: other, 21: one}),
      ('pl', {1: one, 2: few, 5: many, 12: many, 21: many, 22: few}),
      ('cs', {1: one, 2: few, 4: few, 5: other, 22: other}),
      ('lt', {1: one, 2: few, 10: other, 11: other, 21: one}),
      ('lv', {0: PluralForm.zero, 1: one, 2: other, 11: PluralForm.zero, 21: one}),
      ('ro', {0: few, 1: one, 2: few, 19: few, 20: other, 101: few}),
      ('sl', {1: one, 2: two, 3: few, 5: other, 101: one}),
      ('is', {1: one, 11: other, 21: one}),
      ('he', {1: one, 2: two, 3: other}),
      ('ar', {0: PluralForm.zero, 1: one, 2: two, 3: few, 11: many, 100: other, 103: few}),
    ]) {
      test('follows the rules of $language', () {
        expect({for (final count in forms.keys) count: pluralForm(language, count)}, forms);
      });
    }
  });
}
