/// 用 Google 帳號登入，拿到 Google 的 ID token（再交給阿舍雲換成阿舍雲的登入憑證）。
///
/// - Android：系統的 Credential Manager（google_sign_in），伺服器用戶端 ID 填網頁用的那一個，
///   憑證的對象就是網頁的 ID，服務照原本的方式驗證。
/// - Windows／Mac：開系統瀏覽器，用 loopback（127.0.0.1:<隨機埠>）加 PKCE 收回授權碼，再換成 ID token。
///   Google 對桌面用戶端支援這種做法（OAuth 2.0 for Desktop Apps）；不用內嵌的網頁畫面。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';

class LoginCancelled implements Exception {
  const LoginCancelled();
}

class LoginProblem implements Exception {
  LoginProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// webClientId：服務 ping 回來的網頁用戶端 ID（Android 當成伺服器用戶端 ID）。
Future<String> googleIdToken({required String? webClientId}) async {
  if (Platform.isAndroid || Platform.isIOS) return _mobile(webClientId);
  return _desktop();
}

bool _initialized = false;

/// 桌面版正在等瀏覽器時，按「取消」用。
Completer<void>? _desktopCancel;

/// 中止正在進行的桌面登入：等瀏覽器、或拿授權碼換憑證時都可以（沒有在登入就什麼都不做）。
void cancelGoogleLogin() {
  final cancel = _desktopCancel;
  if (cancel != null && !cancel.isCompleted) cancel.complete();
}

Future<String> _mobile(String? webClientId) async {
  if (webClientId == null || webClientId.isEmpty) {
    throw LoginProblem('阿舍雲還沒設定 Google 登入（擁有者要在阿舍雲管理填 Google 用戶端 ID）');
  }
  final signIn = GoogleSignIn.instance;
  if (!_initialized) {
    await signIn.initialize(serverClientId: webClientId);
    _initialized = true;
  }
  try {
    final account = await signIn.authenticate(scopeHint: const ['email', 'profile']);
    final token = account.authentication.idToken;
    if (token == null) throw LoginProblem('Google 沒有給登入憑證');
    return token;
  } on GoogleSignInException catch (e) {
    if (e.code == GoogleSignInExceptionCode.canceled) throw const LoginCancelled();
    throw LoginProblem('Google 登入失敗：${e.description ?? e.code.name}');
  }
}

/// 登出 Google（下次登入可以換帳號）。
Future<void> googleSignOut() async {
  if ((Platform.isAndroid || Platform.isIOS) && _initialized) {
    try {
      await GoogleSignIn.instance.signOut();
    } on Object {
      // 沒關係
    }
  }
}

Future<String> _desktop() async {
  if (desktopClientId.isEmpty) {
    throw LoginProblem('這一版的 App 沒有設定桌面版的 Google 用戶端 ID，不能登入（請下載正式版）');
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final cancel = _desktopCancel = Completer<void>();
  final redirect = 'http://127.0.0.1:${server.port}';
  final random = Random.secure();
  String token(int bytes) => base64UrlEncode(List<int>.generate(bytes, (_) => random.nextInt(256))).replaceAll('=', '');
  final verifier = token(48);
  final challenge = base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
  final state = token(16);
  final authorize = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
    'client_id': desktopClientId,
    'redirect_uri': redirect,
    'response_type': 'code',
    'scope': 'openid email profile',
    'code_challenge': challenge,
    'code_challenge_method': 'S256',
    'state': state,
    'prompt': 'select_account',
  });
  try {
    if (!await launchUrl(authorize, mode: LaunchMode.externalApplication)) {
      throw LoginProblem('打不開瀏覽器');
    }
    // 一直收到真正的回呼為止：瀏覽器可能先送別的請求（/favicon.ico、預先連線、舊分頁重新整理），
    // 只收第一個連線的話會被它搶走而登入失敗。
    final request = await Future.any([
      _callback(server),
      cancel.future.then<HttpRequest>((_) => throw const LoginCancelled()),
    ]).timeout(const Duration(minutes: 5), onTimeout: () => throw const LoginCancelled());
    final params = request.uri.queryParameters;
    final ok = params['state'] == state && params['code'] != null;
    request.response
      ..statusCode = 200
      ..headers.contentType = ContentType.html
      ..write('<!DOCTYPE html><meta charset="utf-8"><title>阿舍雲端硬碟</title>'
          '<body style="font-family:sans-serif;text-align:center;padding-top:4em">'
          '<h2>${ok ? '登入完成' : '登入沒有完成'}</h2><p>可以關掉這個分頁，回到阿舍雲端硬碟。</p></body>');
    await request.response.close();
    if (params['error'] == 'access_denied') throw const LoginCancelled();
    if (!ok) throw LoginProblem('Google 登入沒有完成：${params['error'] ?? '回應不符'}');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    Future<String> exchange() async {
      final tokenRequest = await client.postUrl(Uri.https('oauth2.googleapis.com', '/token'));
      tokenRequest.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      tokenRequest.write(Uri(queryParameters: {
        'client_id': desktopClientId,
        if (desktopClientSecret.isNotEmpty) 'client_secret': desktopClientSecret,
        'code': params['code']!,
        'code_verifier': verifier,
        'grant_type': 'authorization_code',
        'redirect_uri': redirect,
      }).query);
      final response = await tokenRequest.close().timeout(const Duration(seconds: 20));
      final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 20));
      final data = jsonDecode(body) as Map;
      final idToken = data['id_token'];
      if (response.statusCode != 200 || idToken is! String) {
        throw LoginProblem('換不到 Google 的登入憑證：${data['error_description'] ?? data['error'] ?? response.statusCode}');
      }
      return idToken;
    }

    try {
      // 換憑證時按「取消」也要馬上停：關掉連線，不等 Google 回應。
      return await Future.any([
        exchange(),
        cancel.future.then<String>((_) {
          client.close(force: true);
          throw const LoginCancelled();
        }),
      ]);
    } on SocketException {
      throw LoginProblem('連不到 Google');
    } on IOException catch (e) {
      // 例如 TLS 交握失敗（HandshakeException 不是 SocketException）。
      throw LoginProblem('連不到 Google：$e');
    } on FormatException {
      throw LoginProblem('Google 的回應看不懂');
    } on TimeoutException {
      throw LoginProblem('Google 沒有回應');
    } finally {
      client.close();
    }
  } finally {
    if (identical(_desktopCancel, cancel)) _desktopCancel = null;
    await server.close(force: true);
  }
}

/// 等到帶 code 或 error 的回呼；其他請求回 404，連線照樣收下一個。
Future<HttpRequest> _callback(HttpServer server) async {
  await for (final request in server) {
    final params = request.uri.queryParameters;
    if (request.uri.path == '/' && (params.containsKey('code') || params.containsKey('error'))) return request;
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }
  throw const LoginCancelled();
}
