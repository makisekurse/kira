import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../models/pica_models.dart';

/// 哔咔接口 HMAC-SHA256 签名与标准请求头构造器。
abstract final class PicaSigner {
  static const String apiKey = 'C69BAF41DA5ABD1FFEDC6D2FEA56B';
  static const String _secretKey =
      r'~d}$Q7$eIni=V)9\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn';
  static const String nonce = '4ce7a7aa759b40f794d189a88b84aba8';

  static final List<int> _secretBytes = utf8.encode(_secretKey);

  static String sign({
    required String pathWithQuery,
    required String timestamp,
    required String method,
    String requestNonce = nonce,
  }) {
    final normalizedPath = pathWithQuery.startsWith('/')
        ? pathWithQuery.substring(1)
        : pathWithQuery;
    final raw =
        '$normalizedPath$timestamp$requestNonce${method.toUpperCase()}$apiKey'
            .toLowerCase();
    final hmac = Hmac(sha256, _secretBytes);
    return hmac.convert(utf8.encode(raw)).toString();
  }

  static Map<String, String> buildHeaders({
    required String pathWithQuery,
    required String method,
    required String token,
    required PicaImageQuality imageQuality,
    String channel = '1',
    int? timestampSeconds,
  }) {
    final ts =
        (timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000))
            .toString();
    final signature = sign(
      pathWithQuery: pathWithQuery,
      timestamp: ts,
      method: method,
    );
    return {
      'accept': 'application/vnd.picacomic.com.v1+json',
      'User-Agent': 'okhttp/3.8.1',
      'Content-Type': 'application/json; charset=UTF-8',
      'api-key': apiKey,
      'app-build-version': '45',
      'app-platform': 'android',
      'app-uuid': 'defaultUuid',
      'app-version': '2.2.1.3.3.4',
      'nonce': nonce,
      'app-channel': channel,
      'time': ts,
      'signature': signature,
      'image-quality': imageQuality.headerValue,
      if (token.isNotEmpty) 'authorization': token,
    };
  }
}
