import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/utils/fuzzy_text_matcher.dart';

void main() {
  group('FuzzyTextMatcher', () {
    test('matches mixed-up words and alphabetic typos', () {
      final padFields = [
        const WeightedTextField(text: 'BP-101', weight: 1.3, isIdentifier: true),
        const WeightedTextField(text: 'front disc brake pad pulsar', weight: 1.2),
        const WeightedTextField(text: 'brakes', weight: 0.8),
      ];

      expect(
        FuzzyTextMatcher.scoreQueryMatch(
          query: 'pad brake',
          fields: padFields,
        ),
        greaterThan(0.5),
      );

      expect(
        FuzzyTextMatcher.scoreQueryMatch(
          query: 'brak pad',
          fields: padFields,
        ),
        greaterThan(0.42),
      );

      expect(
        FuzzyTextMatcher.scoreQueryMatch(
          query: 'lubrcant',
          fields: [
            const WeightedTextField(text: 'castrol 10w30', weight: 1.2),
            const WeightedTextField(text: 'lubricants', weight: 0.8),
          ],
        ),
        greaterThan(0.42),
      );
    });

    test('preserves numeric/viscosity specs and avoids false matches across grades', () {
      final oil10w30 = [
        const WeightedTextField(text: 'castrol power1 10w-30', weight: 1.2),
      ];
      final oil20w40 = [
        const WeightedTextField(text: 'castrol activ 20w-40', weight: 1.2),
      ];

      expect(
        FuzzyTextMatcher.scoreQueryMatch(query: '10w30', fields: oil10w30),
        greaterThan(0.8),
      );
      expect(
        FuzzyTextMatcher.scoreQueryMatch(query: '10w30', fields: oil20w40),
        equals(0.0),
      );
      expect(
        FuzzyTextMatcher.scoreQueryMatch(query: 'zzzz99', fields: oil10w30),
        equals(0.0),
      );
    });
  });
}
