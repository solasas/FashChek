import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fashchek/services/try_on_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
const space = 'fashn-ai-fashn-vton-1-5.hf.space';

typedef Sent = ({
  String method,
  Uri url,
  Map<String, String> headers,
  String body,
});

/// Plays the part of Hugging Face behind a mocked HTTP client.
class FakeSpace {
  final sent = <Sent>[];

  /// Replaces the answer for a path; may throw to simulate a network failure.
  final overrides = <String, FutureOr<http.StreamedResponse> Function()>{};

  /// Events sent after queueing. The stream then ends, unless [keepOpen].
  List<Map<String, Object?>> events = [estimation(0), starts, completed()];
  bool keepOpen = false;

  static Map<String, Object?> estimation(int rank, [double? eta]) => {
    'msg': 'estimation',
    'event_id': 'job',
    'rank': rank,
    'queue_size': rank + 1,
    'rank_eta': eta,
  };
  static const starts = {'msg': 'process_starts', 'event_id': 'job'};
  static Map<String, Object?> completed([
    String url = 'https://$space/gradio_api/file=/tmp/r.webp',
  ]) => {
    'msg': 'process_completed',
    'event_id': 'job',
    'success': true,
    'output': {
      'data': [
        {'path': '/tmp/r.webp', 'url': url},
      ],
    },
  };
  static Map<String, Object?> failed(String? error) => {
    'msg': 'process_completed',
    'event_id': 'job',
    'success': false,
    'output': {'error': error},
  };

  static http.StreamedResponse answer(String body, [int status = 200]) =>
      http.StreamedResponse(Stream.value(utf8.encode(body)), status);

  late final client = MockClient.streaming((request, bodyStream) async {
    final body = latin1.decode(await bodyStream.toBytes());
    final path = request.url.path;
    sent.add((
      method: request.method,
      url: request.url,
      headers: Map.of(request.headers),
      body: body,
    ));
    if (overrides[path] case final override?) return await override();
    return switch (path) {
      '/api/whoami-v2' => answer('{"name":"someone"}'),
      '/config' => answer(
        '{"dependencies":[{"id":1,"api_name":"other"},'
        '{"id":7,"api_name":"try_on"}]}',
      ),
      '/gradio_api/upload' => answer('["/tmp/in.jpg"]'),
      '/gradio_api/queue/join' => answer('{"event_id":"job"}'),
      '/gradio_api/queue/data' => http.StreamedResponse(eventStream(), 200),
      '/gradio_api/cancel' => answer('{"success":true}'),
      _ => http.StreamedResponse(Stream.value(jpeg), 200),
    };
  });

  Stream<List<int>> eventStream() {
    final controller = StreamController<List<int>>();
    for (final event in events) {
      controller.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
    }
    if (!keepOpen) unawaited(controller.close());
    return controller.stream;
  }

  int count(String path) => sent.where((r) => r.url.path == path).length;
  int get joins => count('/gradio_api/queue/join');
  int get cancels => count('/gradio_api/cancel');
  int get uploads => count('/gradio_api/upload');
}

void main() {
  late FakeSpace fake;
  late List<TryOnProgress> progress;

  setUp(() {
    fake = FakeSpace();
    progress = [];
  });

  Future<Uint8List> run({
    String? token,
    Uint8List? person,
    TryOnCancellation? cancellation,
    Duration timeLimit = const Duration(minutes: 5),
    Duration silenceLimit = const Duration(minutes: 1),
    void Function(TryOnProgress)? onProgress,
  }) =>
      TryOnService(
        client: fake.client,
        timeLimit: timeLimit,
        silenceLimit: silenceLimit,
      ).generate(
        person: person ?? jpeg,
        garment: jpeg,
        photoType: GarmentPhotoType.dressOnly,
        token: token,
        cancellation: cancellation,
        onProgress: (p) {
          progress.add(p);
          onProgress?.call(p);
        },
      );

  Future<TryOnException> failure(Future<Uint8List> attempt) async {
    try {
      await attempt;
    } on TryOnException catch (e) {
      return e;
    }
    fail('Expected a TryOnException');
  }

  /// Lets best-effort background requests finish.
  Future<void> settle() => Future.delayed(const Duration(milliseconds: 20));

  group('success', () {
    test('sends the inputs in API order and returns the image', () async {
      expect(await run(), jpeg);
      final join = fake.sent.singleWhere((r) => r.url.path.endsWith('/join'));
      final body = jsonDecode(join.body) as Map;
      expect(body['fn_index'], 7);
      final data = body['data'] as List;
      expect(data, hasLength(8));
      expect((data[0] as Map)['path'], '/tmp/in.jpg');
      expect((data[1] as Map)['path'], '/tmp/in.jpg');
      expect(data.sublist(2, 6), ['one-pieces', 'flat-lay', 50, 1.5]);
      expect(data[6], isA<int>());
      expect(data[7], true);

      final listen = fake.sent.singleWhere(
        (r) => r.url.path.endsWith('/queue/data'),
      );
      expect(listen.url.queryParameters['session_hash'], body['session_hash']);
      await settle();
      expect(fake.cancels, 0);
    });

    test('sends each clothing type under its API name', () async {
      final service = TryOnService(client: fake.client);
      for (final category in GarmentCategory.values) {
        await service.generate(
          person: jpeg,
          garment: jpeg,
          photoType: GarmentPhotoType.wornBySomeone,
          category: category,
        );
      }
      final sent = [
        for (final r in fake.sent)
          if (r.url.path.endsWith('/join'))
            ((jsonDecode(r.body) as Map)['data'] as List)[2],
      ];
      expect(sent, ['tops', 'bottoms', 'one-pieces']);
    });

    test('reports the queue position, wait and stages', () async {
      fake.events = [
        FakeSpace.estimation(3, 95.4),
        FakeSpace.starts,
        FakeSpace.completed(),
      ];
      await run();
      expect(progress.map((p) => p.stage).toSet().toList(), TryOnStage.values);
      expect(
        progress,
        contains((
          stage: TryOnStage.queued,
          ahead: 3,
          wait: const Duration(seconds: 95),
        )),
      );
    });

    test('ignores events that belong to another job', () async {
      fake.events = [
        {...FakeSpace.failed('not mine'), 'event_id': 'other'},
        FakeSpace.completed(),
      ];
      expect(await run(), jpeg);
    });
  });

  group('token', () {
    test('is not sent when there is none', () async {
      await run();
      expect(
        fake.sent.any((r) => r.headers.containsKey('Authorization')),
        false,
      );
      expect(fake.count('/api/whoami-v2'), 0);
    });

    test('is sent to Hugging Face only', () async {
      fake.events = [FakeSpace.completed('https://elsewhere.test/r')];
      await run(token: 'hf_test');
      for (final r in fake.sent) {
        expect(
          r.headers['Authorization'],
          r.url.host == 'elsewhere.test' ? isNull : 'Bearer hf_test',
        );
      }
      expect(fake.sent.last.url.host, 'elsewhere.test');
    });

    test('invalid: stops before anything is uploaded', () async {
      fake.overrides['/api/whoami-v2'] = () => FakeSpace.answer('{}', 401);
      final e = await failure(run(token: 'hf_bad'));
      expect(e.error, TryOnError.invalidToken);
      expect(e.message, isNot(contains('hf_bad')));
      expect(fake.uploads, 0);
      expect(fake.joins, 0);
    });

    test('check being unavailable does not block the attempt', () async {
      fake.overrides['/api/whoami-v2'] = () => FakeSpace.answer('', 500);
      expect(await run(token: 'hf_test'), jpeg);
    });
  });

  group('failures', () {
    test('no internet', () async {
      for (final error in <Exception>[
        http.ClientException('Failed host lookup'),
        const SocketException('Network is unreachable'),
        const HandshakeException('Connection terminated'),
      ]) {
        fake.overrides['/config'] = () => throw error;
        expect((await failure(run())).error, TryOnError.noInternet);
      }
      expect(fake.uploads, 0);
    });

    test('connection lost while waiting', () async {
      fake.events = [FakeSpace.starts]; // then the stream just ends
      final e = await failure(run());
      expect(e.error, TryOnError.noInternet);
      expect(e.message, contains('lost'));
      expect(fake.joins, 1);
    });

    test('connection silent for too long', () async {
      fake
        ..events = [FakeSpace.starts]
        ..keepOpen = true;
      final e = await failure(
        run(silenceLimit: const Duration(milliseconds: 50)),
      );
      expect(e.error, TryOnError.noInternet);
    });

    test('quota used up', () async {
      // The text the Space really sent on 2026-12-30.
      fake.events = [
        FakeSpace.failed(
          'You have exceeded your ZeroGPU runs limit. Authenticate with a '
          'Hugging Face token for more quota - '
          'https://huggingface.co/settings/tokens',
        ),
      ];
      final e = await failure(run());
      expect(e.error, TryOnError.quotaUsedUp);
      expect(e.message, contains('Adding your Hugging Face token'));

      fake.events = [
        FakeSpace.failed(
          'You have exceeded your GPU quota (60s requested vs. 0s left). '
          'Try again in 1:23:45',
        ),
      ];
      final withToken = await failure(run(token: 'hf_test'));
      expect(withToken.error, TryOnError.quotaUsedUp);
      expect(withToken.message, contains('1:23:45'));
      expect(withToken.message, isNot(contains('Adding')));
      await settle();
      expect(fake.cancels, 0); // the job had already ended
    });

    test('Space offline', () async {
      for (final status in [404, 500, 502, 503, 504]) {
        fake.overrides['/config'] = () => FakeSpace.answer('', status);
        expect((await failure(run())).error, TryOnError.spaceOffline);
      }
      fake.overrides['/config'] = () => FakeSpace.answer('<html>Building');
      expect((await failure(run())).error, TryOnError.spaceOffline);
      expect(fake.uploads, 0);

      fake.overrides.clear();
      fake.events = [
        {'msg': 'server_stopped', 'event_id': null},
      ];
      expect((await failure(run())).error, TryOnError.spaceOffline);
    });

    test('queue full or no GPU free', () async {
      fake.overrides['/gradio_api/queue/join'] = () =>
          FakeSpace.answer('{"detail":"Queue is full."}', 503);
      expect((await failure(run())).error, TryOnError.longQueue);

      fake.overrides.clear();
      fake.events = [FakeSpace.failed('No GPU is currently available')];
      expect((await failure(run())).error, TryOnError.longQueue);
    });

    test('unreadable photo is rejected before any request', () async {
      final e = await failure(run(person: Uint8List(20)));
      expect(e.error, TryOnError.unreadablePhoto);
      expect(e.message, contains('person photo'));
      expect(fake.sent, isEmpty);
    });

    test('other errors from the Space', () async {
      fake.events = [FakeSpace.failed('Something odd')];
      expect((await failure(run())).message, contains('Something odd'));
      fake.events = [FakeSpace.failed(null)];
      expect((await failure(run())).message, contains('gave no reason'));
      fake.overrides['/gradio_api/upload'] = () => FakeSpace.answer('{}');
      expect((await failure(run())).message, contains('unexpected answer'));
    });
  });

  group('time limit', () {
    test('is 5 minutes by default', () {
      expect(TryOnService(client: fake.client).timeLimit.inMinutes, 5);
    });

    test('while generating: stops and cancels the job', () async {
      fake
        ..events = [FakeSpace.starts]
        ..keepOpen = true;
      final e = await failure(
        run(timeLimit: const Duration(milliseconds: 100)),
      );
      expect(e.error, TryOnError.timedOut);
      await settle();
      expect(fake.cancels, 1);
    });

    test('while still queued: blames the queue', () async {
      fake
        ..events = [FakeSpace.estimation(12)]
        ..keepOpen = true;
      final e = await failure(
        run(timeLimit: const Duration(milliseconds: 100)),
      );
      expect(e.error, TryOnError.longQueue);
      await settle();
      expect(fake.cancels, 1);
    });
  });

  group('cancelling', () {
    test('while generating: cancels the job on the Space', () async {
      fake
        ..events = [FakeSpace.starts]
        ..keepOpen = true;
      final cancellation = TryOnCancellation();
      final e = await failure(
        run(
          cancellation: cancellation,
          onProgress: (p) {
            if (p.stage == TryOnStage.generating) cancellation.cancel();
          },
        ),
      );
      expect(e.error, TryOnError.cancelled);
      await settle();
      final cancel = fake.sent.singleWhere(
        (r) => r.url.path.endsWith('/cancel'),
      );
      final body = jsonDecode(cancel.body) as Map;
      expect(body['event_id'], 'job');
      expect(body['fn_index'], 7);
      expect(body['session_hash'], isNotEmpty);
    });

    test('while uploading: never queues a job', () async {
      final upload = Completer<void>();
      fake.overrides['/gradio_api/upload'] = () async {
        await upload.future;
        return FakeSpace.answer('["/tmp/in.jpg"]');
      };
      final cancellation = TryOnCancellation();
      final attempt = failure(run(cancellation: cancellation));
      await settle();
      cancellation.cancel();
      expect((await attempt).error, TryOnError.cancelled);
      upload.complete();
      await settle();
      expect(fake.joins, 0);
    });

    test('while joining the queue: still cancels the job', () async {
      final join = Completer<http.StreamedResponse>();
      fake.overrides['/gradio_api/queue/join'] = () => join.future;
      final cancellation = TryOnCancellation();
      final attempt = failure(run(cancellation: cancellation));
      await settle();
      cancellation.cancel();
      expect((await attempt).error, TryOnError.cancelled);
      join.complete(FakeSpace.answer('{"event_id":"job"}'));
      await settle();
      expect(fake.cancels, 1);
      expect(fake.count('/gradio_api/queue/data'), 0);
    });
  });

  test('never repeats a request by itself after a failure', () async {
    final failures = <void Function()>[
      () => fake.events = [FakeSpace.failed('GPU quota')],
      () => fake.events = [FakeSpace.failed(null)],
      () => fake.events = [FakeSpace.starts],
      () =>
          fake.overrides['/gradio_api/queue/join'] = () =>
              throw http.ClientException('x'),
      () =>
          fake.overrides['/gradio_api/file=/tmp/r.webp'] = () =>
              FakeSpace.answer('', 502),
    ];
    for (final arrange in failures) {
      fake = FakeSpace();
      arrange();
      await failure(run());
      await settle();
      expect(fake.joins, 1);
      expect(fake.uploads, 2); // one per photo
    }
  });
}
