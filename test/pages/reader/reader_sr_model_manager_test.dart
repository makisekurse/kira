import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/reader/reader_sr_model_manager.dart';
import 'package:kira/pages/reader/reader_sr_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

class _MapBytesAdapter implements HttpClientAdapter {
  final Map<String, List<int>> payloads;
  final List<String> requestedUrls = [];

  _MapBytesAdapter(this.payloads);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    requestedUrls.add(url);
    final bytes = payloads[url];
    if (bytes == null) {
      return ResponseBody.fromString('not found', 404);
    }
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
    tempDir = await Directory.systemTemp.createTemp('kira-sr-mgr-');
    await UserManager().init();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
    teardownSecureCredentialStoreForTest();
  });

  test(
    'downloads model, verifies SHA-256, respects mirror fallback, and cleans up',
    () async {
      final paramBytes = utf8.encode('7767517\n1 1\nInput data 0 1 data\n');
      final binBytes = List<int>.filled(64, 42);
      final paramSha = sha256.convert(paramBytes).toString();
      final binSha = sha256.convert(binBytes).toString();

      const rawParamUrl =
          'https://raw.githubusercontent.com/test/repo/main/m.param';
      const rawBinUrl =
          'https://raw.githubusercontent.com/test/repo/main/m.bin';

      await UserManager().setUseUpdateMirror(true);
      final mirrorPrefix = UserManager().updateMirrorPrefix;

      final adapter = _MapBytesAdapter({
        '$mirrorPrefix$rawParamUrl': paramBytes,
        rawBinUrl:
            binBytes, // Mirror returns 404 -> falls back to direct raw URL
      });
      final dio = Dio()..httpClientAdapter = adapter;

      final manager = ReaderSrModelManager.forTest(
        rootDirProvider: () async => tempDir,
        dio: dio,
      );

      final spec = ReaderSrModelSpec(
        id: 'compact_2x',
        name: 'Test Compact',
        description: 'desc',
        upstream: 'test',
        license: 'MIT',
        scale: 2,
        prepadding: 10,
        syncGap: false,
        inputBlob: 'data',
        outputBlob: 'output',
        paramUrl: rawParamUrl,
        binUrl: rawBinUrl,
        paramSha256: paramSha,
        binSha256: binSha,
        paramBytes: paramBytes.length,
        binBytes: binBytes.length,
      );

      final progressValues = <double>[];
      final installed = await manager.downloadModel(
        spec,
        onProgress: progressValues.add,
      );

      expect(installed.sizeBytes, paramBytes.length + binBytes.length);
      expect(await manager.isInstalled('compact_2x'), isTrue);
      expect(progressValues.last, 1.0);
      // Mirror was tried first for param, and bin fell back to direct URL.
      expect(adapter.requestedUrls.first, '$mirrorPrefix$rawParamUrl');
      expect(adapter.requestedUrls, contains(rawBinUrl));

      // Delete removes directory cleanly.
      await manager.deleteModel('compact_2x');
      expect(await manager.isInstalled('compact_2x'), isFalse);
    },
  );

  test(
    'rejects corrupted download when SHA-256 mismatches and leaves no .part residue',
    () async {
      final paramBytes = utf8.encode('7767517\n1 1\n');
      const rawParamUrl =
          'https://raw.githubusercontent.com/test/repo/main/bad.param';
      const rawBinUrl =
          'https://raw.githubusercontent.com/test/repo/main/bad.bin';

      await UserManager().setUseUpdateMirror(false);
      final adapter = _MapBytesAdapter({
        rawParamUrl: paramBytes,
        rawBinUrl: [1, 2, 3, 4],
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final manager = ReaderSrModelManager.forTest(
        rootDirProvider: () async => tempDir,
        dio: dio,
      );

      const spec = ReaderSrModelSpec(
        id: 'compact_2x',
        name: 'Bad Hash',
        description: '',
        upstream: 'test',
        license: 'MIT',
        scale: 2,
        prepadding: 10,
        syncGap: false,
        inputBlob: 'data',
        outputBlob: 'output',
        paramUrl: rawParamUrl,
        binUrl: rawBinUrl,
        paramSha256:
            '0000000000000000000000000000000000000000000000000000000000000000',
        binSha256:
            '0000000000000000000000000000000000000000000000000000000000000000',
        paramBytes: 12,
        binBytes: 4,
      );

      await expectLater(
        manager.downloadModel(spec),
        throwsA(isA<FormatException>()),
      );
      expect(await manager.isInstalled('compact_2x'), isFalse);
      final modelDir = Directory('${tempDir.path}/compact_2x');
      if (await modelDir.exists()) {
        expect(await modelDir.list().toList(), isEmpty);
      }
    },
  );

  test(
    'importCustomModel validates ncnn magic 7767517 and auto-detects Real-CUGAN syncGap',
    () async {
      final manager = ReaderSrModelManager.forTest(
        rootDirProvider: () async => tempDir,
      );

      final badParam = File('${tempDir.path}/bad.param')
        ..writeAsStringSync('not_ncnn_magic\n');
      final goodBin = File('${tempDir.path}/weights.bin')
        ..writeAsBytesSync([9, 8, 7, 6]);

      await expectLater(
        manager.importCustomModel(
          displayName: 'Bad',
          paramFile: badParam,
          binFile: goodBin,
        ),
        throwsA(isA<FormatException>()),
      );

      final cuganParam = File('${tempDir.path}/my_cugan.param')
        ..writeAsStringSync(
          '7767517\n4 4\nPooling p0 1 1 a gap0\nPooling p1 1 1 b gap1\nPooling p2 1 1 c gap2\nPooling p3 1 1 d gap3\n',
        );

      final imported = await manager.importCustomModel(
        displayName: 'My Custom CUGAN',
        paramFile: cuganParam,
        binFile: goodBin,
      );
      expect(imported.spec.isCustom, isTrue);
      expect(imported.spec.syncGap, isTrue);
      expect(imported.spec.prepadding, 18);

      final installedList = await manager.listInstalledModels();
      expect(installedList.any((m) => m.spec.id == imported.spec.id), isTrue);

      await manager.deleteAllModels();
      expect(await manager.listInstalledModels(), isEmpty);
    },
  );
}
