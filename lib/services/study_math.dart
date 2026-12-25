import 'dart:math' as math;

/// Decimal arithmetic only. Never evaluate code received from a model.
String calculateStudyExpression(String source) {
  if (source.length > 256 || RegExp(r'[\d.]\s+[\d.]').hasMatch(source)) {
    throw const FormatException();
  }
  final p = _Parser(source.replaceAll(RegExp(r'\s'), ''));
  final value = p.sum();
  if (p.at != p.input.length ||
      !value.isFinite ||
      value.abs() > 9007199254740991) {
    throw const FormatException();
  }
  return value.truncateToDouble() == value
      ? value.toInt().toString()
      : value.toString();
}

class _Parser {
  _Parser(this.input);
  final String input;
  int at = 0;
  bool take(String op) {
    if (!input.startsWith(op, at)) return false;
    at++;
    return true;
  }

  double sum() {
    var n = product();
    while (true) {
      if (take('+')) {
        n += product();
      } else if (take('-')) {
        n -= product();
      } else {
        return n;
      }
    }
  }

  double product() {
    var n = power();
    while (true) {
      if (take('*')) {
        n *= power();
      } else if (take('/')) {
        n /= power();
      } else {
        return n;
      }
    }
  }

  double power() {
    if (take('-')) return -power();
    if (take('+')) return power();
    double n;
    if (take('(')) {
      n = sum();
      if (!take(')')) throw const FormatException();
    } else {
      final number = RegExp(r'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)')
          .matchAsPrefix(input, at);
      if (number == null) throw const FormatException();
      at = number.end;
      n = double.parse(number[0]!);
    }
    if (take('^')) n = math.pow(n, power()).toDouble();
    if (!n.isFinite) throw const FormatException();
    return n;
  }
}
