import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// How the dress appears in its photo. [apiValue] is what the Space expects.
enum GarmentPhotoType {
  wornBySomeone('model'),
  dressOnly('flat-lay');

  const GarmentPhotoType(this.apiValue);
  final String apiValue;
}

/// The kind of clothing. [apiValue] is what the Space expects.
enum GarmentCategory {
  tops('tops', 'Top'),
  bottoms('bottoms', 'Bottoms'),
  dress('one-pieces', 'Dress');

  const GarmentCategory(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

enum TryOnStage { checking, uploading, queued, generating, downloading }

/// [ahead] and [wait] are only known while queued, and are the Space's own
/// estimates.
typedef TryOnProgress = ({TryOnStage stage, int? ahead, Duration? wait});

enum TryOnError {
  noInternet,
  invalidToken,
  quotaUsedUp,
  spaceOffline,
  longQueue,
  unreadablePhoto,
  timedOut,
  cancelled,
  other,
}

/// A failure with a message that can be shown to the user as it is.
class TryOnException implements Exception {
  const TryOnException(this.error, this.message);
  final TryOnError error;
  final String message;

  @override
  String toString() => message;
}

/// Lets the caller stop a running [TryOnService.generate].
class TryOnCancellation {
  final _completer = Completer<void>();

  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// State of one attempt. Once stopped, no further request is started.
class _Attempt {
  _Attempt(this.token);

  final String? token;
  final _stopped = Completer<void>();
  TryOnException? stopReason;
  bool isQueued = false;

  Future<void> get stopped => _stopped.future;

  void stop(TryOnException reason) {
    if (_stopped.isCompleted) return;
    stopReason = reason;
    _stopped.complete();
  }

  void throwIfStopped() {
    if (stopReason case final reason?) throw reason;
  }

  /// Waits for [future], but no longer than until this attempt is stopped.
  Future<T> race<T>(Future<T> future) =>
      Future.any([future, stopped.then<T>((_) => throw stopReason!)]);
}

/// Client for the public Hugging Face Space fashn-ai/fashn-vton-1.5.
///
/// Contains no UI code. The token is passed in for each call, sent only to
/// Hugging Face, and never logged or put in an error message.
///
/// Nothing is ever retried here, because every attempt can use GPU quota.
class TryOnService {
  TryOnService({
    http.Client? client,
    this.timeLimit = const Duration(minutes: 5),
    this.silenceLimit = const Duration(minutes: 1),
    Random? random,
  }) : _client = client ?? http.Client(),
       _random = random ?? Random();

  static final _space = Uri.parse('https://fashn-ai-fashn-vton-1-5.hf.space');
  static final _api = '$_space/gradio_api';
  static final _whoAmI = Uri.parse('https://huggingface.co/api/whoami-v2');

  final http.Client _client;
  final Random _random;

  /// Longest time for a whole attempt, queueing included.
  final Duration timeLimit;

  /// Longest time without hearing from the server. The Space sends a heartbeat
  /// every 15 seconds, so a longer silence means the connection is gone.
  final Duration silenceLimit;

  void close() => _client.close();

  /// Uploads both photos, runs the try-on and returns the resulting image.
  /// Throws [TryOnException] on any failure.
  Future<Uint8List> generate({
    required Uint8List person,
    required Uint8List garment,
    required GarmentPhotoType photoType,
    GarmentCategory category = GarmentCategory.dress,
    String? token,
    TryOnCancellation? cancellation,
    void Function(TryOnProgress progress)? onProgress,
  }) async {
    final attempt = _Attempt(token == null || token.isEmpty ? null : token);
    final timer = Timer(
      timeLimit,
      () => attempt.stop(attempt.isQueued ? _queueTooLong : _timedOut),
    );
    if (cancellation != null) {
      unawaited(
        cancellation.whenCancelled.then((_) => attempt.stop(_cancelled)),
      );
    }
    void report(TryOnStage stage, {int? ahead, Duration? wait}) {
      attempt.isQueued = stage == TryOnStage.queued;
      if (attempt.stopReason == null) {
        onProgress?.call((stage: stage, ahead: ahead, wait: wait));
      }
    }

    try {
      return await attempt.race(
        _run(attempt, person, garment, category, photoType, report),
      );
    } on Object catch (e) {
      // Stopping aborts requests, so their errors are only a side effect.
      throw attempt.stopReason ?? _describe(e);
    } finally {
      timer.cancel();
    }
  }

  Future<Uint8List> _run(
    _Attempt attempt,
    Uint8List person,
    Uint8List garment,
    GarmentCategory category,
    GarmentPhotoType photoType,
    void Function(TryOnStage stage, {int? ahead, Duration? wait}) report,
  ) async {
    // Everything that can be checked without using quota comes first.
    final personType = _imageExtension(person);
    final garmentType = _imageExtension(garment);
    if (personType == null || garmentType == null) {
      throw TryOnException(
        TryOnError.unreadablePhoto,
        'The ${personType == null ? 'person' : 'clothing'} photo could not be '
        'read. Choose another one.',
      );
    }
    report(TryOnStage.checking);
    await _checkToken(attempt);
    final functionIndex = await _findFunction(attempt);

    report(TryOnStage.uploading);
    final paths = await Future.wait([
      _upload(attempt, person, personType),
      _upload(attempt, garment, garmentType),
    ]);

    final resultUrl = await _runJob(attempt, functionIndex, [
      // Order must match the parameters listed by GET /info.
      for (final path in paths)
        {
          'path': path,
          'meta': {'_type': 'gradio.FileData'},
        },
      category.apiValue,
      photoType.apiValue,
      50, // sampling steps
      1.5, // guidance scale
      _random.nextInt(1 << 31), // seed: a new variation every time
      true, // segmentation free
    ], report);

    report(TryOnStage.downloading);
    final image = await _send(attempt, _get(attempt, resultUrl));
    if (_imageExtension(image) == null) throw _unexpectedAnswer;
    return image;
  }

  /// The Space silently ignores a bad token and runs anonymously, so the token
  /// has to be checked with Hugging Face itself.
  Future<void> _checkToken(_Attempt attempt) async {
    if (attempt.token == null) return;
    final response = await _open(attempt, _get(attempt, _whoAmI));
    _discard(response);
    if (response.statusCode == 401) throw _invalidToken;
    // Any other problem says nothing about the token, so carry on.
  }

  /// Looks up the number the queue uses for the try_on function. This also
  /// shows whether the Space is up before anything is uploaded.
  Future<int> _findFunction(_Attempt attempt) async {
    final body = await _send(attempt, _get(attempt, _space.resolve('/config')));
    final Object? config;
    try {
      config = jsonDecode(utf8.decode(body));
    } on FormatException {
      throw _spaceOffline; // a status page instead of the app
    }
    for (final function in (config as Map)['dependencies'] as List) {
      if ((function as Map)['api_name'] == 'try_on') {
        return function['id'] as int;
      }
    }
    throw _unexpectedAnswer;
  }

  Future<String> _upload(
    _Attempt attempt,
    Uint8List bytes,
    String extension,
  ) async {
    final request =
        http.AbortableMultipartRequest(
            'POST',
            Uri.parse('$_api/upload'),
            abortTrigger: attempt.stopped,
          )
          ..files.add(
            http.MultipartFile.fromBytes(
              'files',
              bytes,
              // A generic name, so the original file name is not sent.
              filename: 'image.$extension',
            ),
          );
    // Limited only by the whole attempt: a slow upload is not a lost one.
    final body = await _send(attempt, request, silence: timeLimit);
    return (jsonDecode(utf8.decode(body)) as List).first as String;
  }

  /// Queues the job, waits for it and returns the address of the result.
  Future<Uri> _runJob(
    _Attempt attempt,
    int functionIndex,
    List<Object> data,
    void Function(TryOnStage stage, {int? ahead, Duration? wait}) report,
  ) async {
    final session = List.generate(
      16,
      (_) => _random.nextInt(36).toRadixString(36),
    ).join();
    report(TryOnStage.queued);

    // Not aborted when the attempt stops: without the answer there would be no
    // id to cancel, and the job could go on to use quota.
    final joined =
        jsonDecode(
              utf8.decode(
                await _send(
                  attempt,
                  _post('$_api/queue/join', {
                    'data': data,
                    'fn_index': functionIndex,
                    'session_hash': session,
                  }),
                ),
              ),
            )
            as Map;
    final eventId = joined['event_id'] as String;

    var finished = false;
    try {
      final events = await _open(
        attempt,
        _get(attempt, Uri.parse('$_api/queue/data?session_hash=$session')),
      );
      if (events.statusCode != 200) throw await _httpError(attempt, events);
      final lines = StreamIterator(
        events.stream
            .timeout(silenceLimit)
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      try {
        while (await attempt.race(lines.moveNext())) {
          final line = lines.current;
          if (!line.startsWith('data:')) continue;
          final event = jsonDecode(line.substring(5)) as Map;
          final id = event['event_id'];
          if (id != null && id != eventId) continue;
          switch (event['msg']) {
            case 'estimation':
              final wait = event['rank_eta'] as num?;
              report(
                TryOnStage.queued,
                ahead: event['rank'] as int?,
                wait: wait == null ? null : Duration(seconds: wait.round()),
              );
            case 'process_starts':
              report(TryOnStage.generating);
            case 'process_completed':
              finished = true;
              final output = event['output'] as Map;
              if (event['success'] != true) {
                throw _jobError(output['error'], attempt);
              }
              final image = (output['data'] as List).first as Map;
              return Uri.parse(
                image['url'] as String? ??
                    '$_api/file=${image['path'] as String}',
              );
            case 'unexpected_error':
              finished = true;
              throw _jobError(event['message'], attempt);
            case 'server_stopped':
              finished = true;
              throw _spaceOffline;
          }
        }
      } finally {
        unawaited(Future.sync(lines.cancel).catchError((_) {}));
      }
      throw _connectionLost; // the stream ended without a result
    } finally {
      if (!finished) {
        unawaited(_cancelJob(attempt, functionIndex, session, eventId));
      }
    }
  }

  /// Asks the Space to drop a job nobody is waiting for. Best effort.
  Future<void> _cancelJob(
    _Attempt attempt,
    int functionIndex,
    String session,
    String eventId,
  ) async {
    try {
      final request = _post('$_api/cancel', {
        'session_hash': session,
        'fn_index': functionIndex,
        'event_id': eventId,
      });
      _authorize(request, attempt.token);
      _discard(await _client.send(request).timeout(silenceLimit));
    } on Object {
      // The user has already been told what happened.
    }
  }

  // --- HTTP ---

  http.Request _get(_Attempt attempt, Uri url) =>
      http.AbortableRequest('GET', url, abortTrigger: attempt.stopped);

  http.Request _post(String url, Map<String, Object> body) =>
      http.Request('POST', Uri.parse(url))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);

  void _authorize(http.BaseRequest request, String? token) {
    final url = request.url;
    final isHuggingFace = url.host == _space.host || url.host == _whoAmI.host;
    if (token != null && url.scheme == 'https' && isHuggingFace) {
      request.headers['Authorization'] = 'Bearer $token';
    }
  }

  Future<http.StreamedResponse> _open(
    _Attempt attempt,
    http.BaseRequest request, {
    Duration? silence,
  }) {
    attempt.throwIfStopped();
    _authorize(request, attempt.token);
    return _client.send(request).timeout(silence ?? silenceLimit);
  }

  Future<Uint8List> _send(
    _Attempt attempt,
    http.BaseRequest request, {
    Duration? silence,
  }) async {
    final response = await _open(attempt, request, silence: silence);
    if (response.statusCode != 200) throw await _httpError(attempt, response);
    return http.ByteStream(response.stream.timeout(silenceLimit)).toBytes();
  }

  /// Releases a connection whose body is not needed.
  void _discard(http.StreamedResponse response) =>
      unawaited(response.stream.drain<void>().catchError((_) {}));

  // --- Errors ---

  Future<TryOnException> _httpError(
    _Attempt attempt,
    http.StreamedResponse response,
  ) async {
    final code = response.statusCode;
    if (code == 503) {
      final body = await http.ByteStream(
        response.stream.timeout(silenceLimit),
      ).toBytes();
      final text = utf8.decode(body, allowMalformed: true).toLowerCase();
      if (text.contains('queue is full')) return _queueFull;
      return _spaceOffline;
    }
    _discard(response);
    return switch (code) {
      401 || 403 when attempt.token != null => _invalidToken,
      401 || 403 || 404 || 500 || 502 || 504 => _spaceOffline,
      413 => const TryOnException(
        TryOnError.unreadablePhoto,
        'A photo is too large for the Space. Choose another one.',
      ),
      429 => const TryOnException(
        TryOnError.other,
        'Hugging Face received too many requests. Wait a few minutes, then '
        'try again.',
      ),
      _ => TryOnException(
        TryOnError.other,
        'The Space answered with an error (HTTP $code).',
      ),
    };
  }

  /// Explains why the Space gave up on a job.
  static TryOnException _jobError(Object? detail, _Attempt attempt) {
    final text = detail is String ? detail.trim() : '';
    final lower = text.toLowerCase();
    if (lower.contains('quota') || lower.contains('runs limit')) {
      final time = RegExp(
        r'try again in ([0-9][0-9:]*)',
        caseSensitive: false,
      ).firstMatch(text)?.group(1);
      return TryOnException(
        TryOnError.quotaUsedUp,
        [
          'Your free GPU quota is used up.',
          if (time != null)
            'Hugging Face says to try again in $time (h:mm:ss).'
          else
            'Try again later.',
          if (attempt.token == null)
            'Adding your Hugging Face token in Settings gives you more.',
        ].join(' '),
      );
    }
    if (lower.contains('no gpu') || lower.contains('gpu to become available')) {
      return const TryOnException(
        TryOnError.longQueue,
        'All GPUs are busy right now. Try again in a few minutes.',
      );
    }
    if (text.isEmpty) {
      return const TryOnException(
        TryOnError.other,
        'The Space could not make this image and gave no reason. Another '
        'photo may work better.',
      );
    }
    final short = text.length > 200 ? '${text.substring(0, 200)}…' : text;
    return TryOnException(TryOnError.other, 'The Space reported: $short');
  }

  static TryOnException _describe(Object error) => switch (error) {
    TryOnException() => error,
    TimeoutException() => _connectionLost,
    http.ClientException() || IOException() => _noInternet,
    // Valid HTTP, but not the content we expect.
    _ => _unexpectedAnswer,
  };

  static const _noInternet = TryOnException(
    TryOnError.noInternet,
    'Could not reach Hugging Face. Check your internet connection, then try '
    'again.',
  );
  static const _connectionLost = TryOnException(
    TryOnError.noInternet,
    'The connection was lost before the image was ready. Check your internet '
    'connection, then try again.',
  );
  static const _invalidToken = TryOnException(
    TryOnError.invalidToken,
    'Hugging Face did not accept your token. It may be mistyped, expired or '
    'deleted. Replace or delete it in Settings, then try again.',
  );
  static const _spaceOffline = TryOnException(
    TryOnError.spaceOffline,
    'The try-on Space is offline or starting up. Try again in a few minutes.',
  );
  static const _queueFull = TryOnException(
    TryOnError.longQueue,
    'The queue is full right now. Try again in a few minutes.',
  );
  static const _queueTooLong = TryOnException(
    TryOnError.longQueue,
    'The queue is too long right now, so this stopped before your turn. Try '
    'again later.',
  );
  static const _timedOut = TryOnException(
    TryOnError.timedOut,
    'This took too long, so it was stopped. The attempt may still count '
    'towards your GPU quota.',
  );
  static const _cancelled = TryOnException(
    TryOnError.cancelled,
    'Cancelled. If the image was already being made, it may still count '
    'towards your GPU quota.',
  );
  static const _unexpectedAnswer = TryOnException(
    TryOnError.other,
    'The Space sent an unexpected answer. It may have changed.',
  );

  /// Identifies an image by its first bytes; null if it is not supported.
  static String? _imageExtension(Uint8List b) {
    bool at(int offset, String s) =>
        b.length >= offset + s.length &&
        String.fromCharCodes(b, offset, offset + s.length) == s;
    if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return 'jpg';
    }
    if (at(1, 'PNG')) return 'png';
    if (at(0, 'RIFF') && at(8, 'WEBP')) return 'webp';
    return null;
  }
}
