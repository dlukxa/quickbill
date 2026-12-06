import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/desktop_auth_service.dart';

class _MockHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _MockHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Map<String, dynamic> data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('DesktopAuthService', () {
    test('generates and persists stable deviceId', () async {
      final store = InMemoryTerminalCredentialStore();
      final service = DesktopAuthService(store: store, apiKey: 'test-key');

      final id1 = await service.getOrCreateDeviceId();
      final id2 = await service.getOrCreateDeviceId();
      expect(id1, startsWith('term_'));
      expect(id2, id1);
    });

    test('claims pairing token, exchanges custom token, and persists credentials', () async {
      final store = InMemoryTerminalCredentialStore();
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpAdapter((options) async {
        if (options.path.endsWith('/claimPairingToken')) {
          return _jsonBody({
            'customToken': 'mock-custom-token',
            'shopUid': 'shop-123',
            'branchId': 2,
            'deviceId': 'term_abc',
          });
        }
        if (options.path.contains('accounts:signInWithCustomToken')) {
          return _jsonBody({
            'idToken': 'mock-id-token',
            'refreshToken': 'mock-refresh-token',
            'expiresIn': '3600',
            'localId': 'terminal_shop-123_term_abc',
          });
        }
        return _jsonBody({'error': 'unexpected'}, statusCode: 404);
      });

      final service = DesktopAuthService(dio: dio, store: store, apiKey: 'test-key');
      final creds = await service.claimAndAuthenticate(
        challengeId: 'ch-1',
        nonce: 'nonce-1',
      );

      expect(creds.shopUid, 'shop-123');
      expect(creds.branchId, 2);
      expect(creds.refreshToken, 'mock-refresh-token');
      expect(service.state, TerminalAuthState.authenticated);
      expect(service.idToken, 'mock-id-token');
      expect(service.hasValidIdToken, isTrue);

      final stored = await store.readCredentials();
      expect(stored?.refreshToken, 'mock-refresh-token');
    });

    test('refreshIdToken rotates refresh token and handles revocation', () async {
      final store = InMemoryTerminalCredentialStore();
      await store.writeCredentials(const TerminalCredentials(
        deviceId: 'term_1',
        shopUid: 'shop-1',
        branchId: 1,
        refreshToken: 'old-refresh',
      ));

      bool revoked = false;
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpAdapter((options) async {
        if (revoked) {
          return _jsonBody({
            'error': {'message': 'USER_DISABLED'},
          }, statusCode: 400);
        }
        return _jsonBody({
          'id_token': 'new-id-token',
          'refresh_token': 'rotated-refresh',
          'expires_in': '3600',
        });
      });

      final service = DesktopAuthService(dio: dio, store: store, apiKey: 'test-key');
      final state1 = await service.restoreSession();
      expect(state1, TerminalAuthState.authenticated);
      expect(service.idToken, 'new-id-token');
      expect((await store.readCredentials())?.refreshToken, 'rotated-refresh');

      revoked = true;
      final state2 = await service.refreshIdToken();
      expect(state2, TerminalAuthState.revoked);
      expect(await store.readCredentials(), isNull);
      expect(service.idToken, isNull);
    });

    test('network error during refresh falls back to offlineCached', () async {
      final store = InMemoryTerminalCredentialStore();
      await store.writeCredentials(const TerminalCredentials(
        deviceId: 'term_1',
        shopUid: 'shop-1',
        branchId: 1,
        refreshToken: 'valid-refresh',
      ));

      final dio = Dio();
      dio.httpClientAdapter = _MockHttpAdapter((options) async {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'Offline',
        );
      });

      final service = DesktopAuthService(dio: dio, store: store, apiKey: 'test-key');
      final state = await service.restoreSession();
      expect(state, TerminalAuthState.offlineCached);
      expect(await store.readCredentials(), isNotNull);
    });

    test('PairingQrPayload.tryParse validates QR JSON safely', () {
      final valid = PairingQrPayload.tryParse(
        '{"type":"quickbill_pair","challengeId":"c1","nonce":"n1","deviceName":"POS 1"}',
      );
      expect(valid, isNotNull);
      expect(valid!.challengeId, 'c1');
      expect(valid.nonce, 'n1');
      expect(valid.deviceName, 'POS 1');

      expect(PairingQrPayload.tryParse('not-json'), isNull);
      expect(PairingQrPayload.tryParse('{"type":"other"}'), isNull);
      expect(PairingQrPayload.tryParse('{"type":"quickbill_pair","challengeId":"c1"}'), isNull);
    });
  });
}
