import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/pages/reader/reader_restore_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('size limits enforce sharpen 8MP and 4096px dimension bounds', () {
    expect(isSharpenImageSizeAllowed(4096, 2048), isTrue);
    expect(isSharpenImageSizeAllowed(4096, 2049), isFalse);
    expect(isSharpenImageSizeAllowed(4097, 100), isFalse);
    expect(isSharpenImageSizeAllowed(0, 100), isFalse);
  });

  test(
    'ReaderRestoreSelection resolves asset paths, scales, and cache keys',
    () {
      const sel1x = ReaderRestoreSelection(
        mode: ReaderRestoreMode.restore,
        level: ReaderRestoreLevel.m,
      );
      expect(sel1x.isActive, isTrue);
      expect(sel1x.isUpscale2x, isFalse);
      expect(sel1x.scale, 1);
      expect(sel1x.assetPath, endsWith('restore_m.akv'));
      expect(sel1x.cacheVariantKey, 'x1_restore_m');

      const sel2x = ReaderRestoreSelection(
        mode: ReaderRestoreMode.off,
        level: ReaderRestoreLevel.m,
        fastUpscaleMode: ReaderFastUpscaleMode.artcnnDn,
      );
      expect(sel2x.isActive, isTrue);
      expect(sel2x.isUpscale2x, isTrue);
      expect(sel2x.scale, 2);
      expect(sel2x.assetPath, endsWith('artcnn_c4f16_dn_x2.akv'));
      expect(sel2x.cacheVariantKey, 'x2_artcnn_dn');
    },
  );
}
