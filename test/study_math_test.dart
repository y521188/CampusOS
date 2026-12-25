import 'package:campusos/services/study_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bounded expression grammar with precedence and real finite results',
    () {
      expect(calculateStudyExpression('-2^2 + (3 + .5) * 2'), '3');
      expect(calculateStudyExpression('2^3^2'), '512');
      for (final input in [
        '',
        '1 2',
        '1/0',
        '(-1)^.5',
        '1+',
        'x()',
        '1' * 257,
        '2^64',
      ]) {
        expect(() => calculateStudyExpression(input), throwsFormatException);
      }
    },
  );
}
