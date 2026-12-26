import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/pages/reader/reader_image_enhancer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('computeSrDecodeBounds caps both axes in page mode and preserves scroll axis', () {
    // 8 Elite 平板横屏（2880x1800 物理像素）：翻页模式双轴 1.25× 封顶，避免竖漫解码到 47 MiB
    final tabletPage = computeSrDecodeBounds(
      screenSize: const Size(1152, 720),
      devicePixelRatio: 2.5,
      isPageMode: true,
      isHorizontalScrollMode: false,
    );
    expect(tabletPage.policy, ResizeImagePolicy.fit);
    expect(tabletPage.width, 2600);
    expect(tabletPage.height, 2250);

    // 8 Gen 3 竖屏手机（1220x2712 物理像素）
    final phonePage = computeSrDecodeBounds(
      screenSize: const Size(406.67, 904),
      devicePixelRatio: 3.0,
      isPageMode: true,
      isHorizontalScrollMode: false,
    );
    expect(phonePage.width, 1525);
    expect(phonePage.height, 2600);

    // 竖向滚动模式不限高度，保护长条漫清晰度
    final verticalScroll = computeSrDecodeBounds(
      screenSize: const Size(406.67, 904),
      devicePixelRatio: 3.0,
      isPageMode: false,
      isHorizontalScrollMode: false,
    );
    expect(verticalScroll.width, 1525);
    expect(verticalScroll.height, isNull);
  });
}
