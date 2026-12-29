import 'package:campusos/bootstrap.dart';
import 'package:campusos/presentation/glyph.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('both icon strips are bundled without review screenshots', () async {
    final files = (await AssetManifest.loadFromAssetBundle(rootBundle))
        .listAssets();
    expect(
      files,
      containsAll([
        'assets/lucide.png',
        'assets/providers.png',
        'assets/icon-licenses.txt',
      ]),
    );
    expect(files.where((file) => file.startsWith('assets/review/')), isEmpty);
  });
  test(
    'provider variants share their offline logo, unknown IDs retain text',
    () {
      const fallback = Text('X');
      final cells = <AlignmentGeometry>{};
      for (final id in modelProviders()) {
        final image = brandLogo(id, fallback) as Image;
        expect(image.image, const AssetImage('assets/providers.png'));
        cells.add(image.alignment);
      }
      expect(cells, hasLength(20));
      expect(brandLogo('unknown', fallback), same(fallback));
    },
  );
}
