import 'package:flutter/services.dart';

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greenhouse/greenhouse_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('app.greenhouse/biometric_enrollment'),
          (call) async => call.method == 'hasChanged' ? false : null,
        );
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  for (final enabled in [true, false, null]) {
    test(
      'password sign-in follows fresh server Turnstile setting: $enabled',
      () async {
        final requests = <http.Request>[];
        var currentSetting = false;
        final client = GreenhouseClient(
          httpClient: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/auth/v1/mobile/info') {
              return jsonResponse({
                'service': 'greenhouse',
                'version': 1,
                'name': 'Garden',
                'setupRequired': false,
                if (currentSetting && enabled != null)
                  'turnstileRequired': enabled,
              });
            }
            return jsonResponse({
              'token': 'session-token',
              'owner': {
                'id': 'member',
                'email': 'a@example.test',
                'householdId': 'household',
                'role': 'owner',
              },
            });
          }),
        );
        addTearDown(client.dispose);
        await client.connect('https://garden.example');
        currentSetting = true;
        var verifications = 0;
        final identity = await client.signIn(
          'a@example.test',
          'password',
          verifyChallenge: (url) async {
            verifications++;
            expect(
              url.toString(),
              'https://garden.example/auth/v1/mobile/challenge',
            );
            expect(requests.where((r) => r.method == 'POST'), isEmpty);
            return 'single-use-token';
          },
        );
        expect(identity.email, 'a@example.test');
        expect(verifications, enabled == true ? 1 : 0);
        expect(requests.map((request) => request.url.path), [
          '/auth/v1/mobile/info',
          '/auth/v1/mobile/info',
          '/auth/v1/mobile/login',
        ]);
        expect(requests.every((request) => !request.followRedirects), isTrue);
        expect(
          requests.every((request) => request.headers['authorization'] == null),
          isTrue,
        );
        final body = jsonDecode(requests.last.body) as Map;
        if (enabled == true) {
          expect(body['cf-turnstile-response'], 'single-use-token');
        } else {
          expect(body.containsKey('cf-turnstile-response'), isFalse);
        }
      },
    );
  }

  for (final status in [404, 200]) {
    test(
      'discovers a legacy server when the current info route returns $status',
      () async {
        final requests = <http.Request>[];
        final client = GreenhouseClient(
          httpClient: MockClient((request) async {
            requests.add(request);
            return switch (request.url.path) {
              '/auth/v1/mobile/info' => http.Response(
                '<html>GreenHouse</html>',
                status,
                headers: {'content-type': 'text/html; charset=utf-8'},
              ),
              '/api/v1/mobile/info' => jsonResponse({
                'service': 'greenhouse',
                'version': 1,
                'name': 'Garden',
                'setupRequired': false,
                'turnstileRequired': true,
              }),
              '/api/v1/mobile/login' => jsonResponse({
                'token': 'session-token',
                'owner': {
                  'id': 'member',
                  'email': 'a@example.test',
                  'householdId': 'household',
                  'role': 'owner',
                },
              }),
              _ => throw StateError('Unexpected request: ${request.url.path}'),
            };
          }),
        );
        addTearDown(client.dispose);
        await client.connect('https://garden.example');
        await client.signIn(
          'a@example.test',
          'password',
          verifyChallenge: (url) async {
            expect(url.path, '/api/v1/mobile/challenge');
            return 'legacy-token';
          },
        );
        expect(requests.map((r) => '${r.method} ${r.url.path}'), [
          'GET /auth/v1/mobile/info',
          'GET /api/v1/mobile/info',
          'GET /auth/v1/mobile/info',
          'GET /api/v1/mobile/info',
          'POST /api/v1/mobile/login',
        ]);
        expect(
          requests
              .take(4)
              .every(
                (r) => r.body.isEmpty && r.headers['authorization'] == null,
              ),
          isTrue,
        );
      },
    );
  }

  test(
    'a denied discovery request does not fall back to the legacy API',
    () async {
      final paths = <String>[];
      final client = GreenhouseClient(
        httpClient: MockClient((request) async {
          paths.add(request.url.path);
          return http.Response('{}', 403);
        }),
      );
      addTearDown(client.dispose);
      await expectLater(
        client.connect('https://garden.example'),
        throwsA(
          isA<GreenhouseException>().having((e) => e.statusCode, 'status', 403),
        ),
      );
      expect(paths, ['/auth/v1/mobile/info']);
    },
  );

  for (final outcome in [
    'cancel',
    'empty',
    'error',
    'missing',
    'switch-server',
  ]) {
    test(
      'does not submit credentials when challenge cannot complete: $outcome',
      () async {
        var posts = 0;
        final client = GreenhouseClient(
          httpClient: MockClient((request) async {
            if (request.method == 'POST') posts++;
            return jsonResponse({
              'service': 'greenhouse',
              'version': 1,
              'name': 'Garden',
              'setupRequired': false,
              'turnstileRequired': true,
            });
          }),
        );
        addTearDown(client.dispose);
        await client.connect('https://garden.example');
        await expectLater(
          client.signIn(
            'a@example.test',
            'password',
            verifyChallenge: outcome == 'missing'
                ? null
                : (_) async {
                    if (outcome == 'error') {
                      throw const GreenhouseException('Unavailable');
                    }
                    if (outcome == 'cancel') return null;
                    if (outcome == 'empty') return '';
                    await client.connect('https://other.example');
                    return 'stale-token';
                  },
          ),
          throwsA(isA<GreenhouseException>()),
        );
        expect(posts, 0);
        expect(client.isSignedIn, isFalse);
      },
    );
  }

  test(
    'an MFA retry uses a fresh challenge and submits the supplied code',
    () async {
      final attempts = <Map>[];
      final client = GreenhouseClient(
        httpClient: MockClient((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, '/auth/v1/mobile/login');
            attempts.add(jsonDecode(request.body) as Map);
            return attempts.length == 1
                ? http.Response(
                    jsonEncode({
                      'error': {
                        'code': 'INTERACTION_REQUIRED',
                        'message': 'Enter an authenticator or recovery code',
                      },
                    }),
                    409,
                  )
                : jsonResponse({
                    'token': 'session-token',
                    'owner': {
                      'id': 'member',
                      'email': 'a@example.test',
                      'householdId': 'household',
                      'role': 'owner',
                    },
                  });
          }
          return jsonResponse({
            'service': 'greenhouse',
            'version': 1,
            'name': 'Garden',
            'setupRequired': false,
            'turnstileRequired': true,
          });
        }),
      );
      addTearDown(client.dispose);
      await client.connect('https://garden.example');
      var attempt = 0;
      Future<String> verify(Uri _) async => 'token-${++attempt}';
      await expectLater(
        client.signIn('a@example.test', 'password', verifyChallenge: verify),
        throwsA(
          isA<GreenhouseException>().having(
            (e) => e.code,
            'code',
            'INTERACTION_REQUIRED',
          ),
        ),
      );
      await client.signIn(
        'a@example.test',
        'password',
        verifyChallenge: verify,
        mfaCode: '123456',
      );
      expect(attempts.map((body) => body['cf-turnstile-response']), [
        'token-1',
        'token-2',
      ]);
      expect(attempts.first, isNot(contains('mfaCode')));
      expect(attempts.last['mfaCode'], '123456');
    },
  );
}

http.Response jsonResponse(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);
