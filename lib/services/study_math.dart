/// Exact decimal inputs, integer powers and rational results. Never run code.
String calculateStudyExpression(String source) {
  if (source.length > 256 || RegExp(r'[\d.]\s+[\d.]').hasMatch(source)) {
    throw const FormatException();
  }
  final p = _Parser(source.replaceAll(RegExp(r'\s'), ''));
  final value = p.sum();
  if (p.at != p.input.length) {
    throw const FormatException();
  }
  return value.display();
}

class _Number {
  final BigInt n, d;
  _Number._(this.n, this.d);

  factory _Number(BigInt n, BigInt d) {
    if (d == BigInt.zero || n.abs() > BigInt.from(9007199254740991) * d.abs()) {
      throw const FormatException();
    }
    final g = n.gcd(d) * BigInt.from(d.sign);
    n ~/= g;
    d ~/= g;
    if (n.bitLength > 1024 || d.bitLength > 1024) throw const FormatException();
    return _Number._(n, d);
  }

  factory _Number.decimal(String text) {
    final digits = text.split('.');
    return _Number(
      BigInt.parse(digits.join(), radix: 10),
      BigInt.from(10).pow(digits.length == 1 ? 0 : digits.last.length),
    );
  }

  _Number operator -() => _Number._(-n, d);
  _Number operator +(_Number b) => _Number(n * b.d + b.n * d, d * b.d);
  _Number operator -(_Number b) => this + (-b);
  _Number operator *(_Number b) => _Number(n * b.n, d * b.d);
  _Number operator /(_Number b) => _Number(n * b.d, d * b.n);

  _Number power(_Number b) {
    if (b.d != BigInt.one ||
        b.n.abs() > BigInt.from(1024) ||
        (n == BigInt.zero && b.n <= BigInt.zero)) {
      throw const FormatException();
    }
    final k = b.n.abs().toInt();
    if ((n.abs().bitLength - 1) * k >= 1024 || (d.bitLength - 1) * k >= 1024) {
      throw const FormatException();
    }
    return b.n.isNegative
        ? _Number(d.pow(k), n.pow(k))
        : _Number(n.pow(k), d.pow(k));
  }

  String display() {
    if (d == BigInt.one) return n.toString();
    final out = StringBuffer(n.isNegative ? '-' : '')
      ..write(n.abs() ~/ d)
      ..write('.');
    var remainder = n.abs() % d;
    for (var i = 0; i < 30; i++) {
      remainder *= BigInt.from(10);
      out.write(remainder ~/ d);
      remainder %= d;
      if (remainder == BigInt.zero) return out.toString();
    }
    return '$n/$d';
  }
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

  _Number sum() {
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

  _Number product() {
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

  _Number power() {
    if (take('-')) return -power();
    if (take('+')) return power();
    _Number n;
    if (take('(')) {
      n = sum();
      if (!take(')')) throw const FormatException();
    } else {
      final number = RegExp(r'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)')
          .matchAsPrefix(input, at);
      if (number == null) throw const FormatException();
      at = number.end;
      n = _Number.decimal(number[0]!);
    }
    if (take('^')) n = n.power(power());
    return n;
  }
}
