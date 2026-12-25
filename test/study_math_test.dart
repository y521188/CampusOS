import 'package:campusos/services/study_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bounded expression grammar with precedence and real finite results',
    () {
      expect(calculateStudyExpression('-2^2 + (3 + .5) * 2'), '3');
      expect(calculateStudyExpression('2^3^2'), '512');
      expect(calculateStudyExpression('0.1+0.2'), '0.3');
      expect(calculateStudyExpression('1/3*3'), '1');
      expect(calculateStudyExpression('2/-6'), '-1/3');
      expect(calculateStudyExpression('-2^-3'), '-0.125');
      expect(calculateStudyExpression('1/(.3-.2)'), '10');
      for (final input in [
        '',
        '1 2',
        '1/0',
        '1/(.1+.2-.3)',
        '0^0',
        '0^-2',
        '2^1025',
        '1/0^0',
        '(1/0)^0',
        '(2^53+1)-2^53',
        '9007199254740991+1-1',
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
