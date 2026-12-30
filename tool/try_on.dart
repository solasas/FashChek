// Command-line check of the fashn-ai/fashn-vton-1.5 Space API.
//
//   dart tool/try_on.dart <person.jpg> <garment.jpg> [options]
//
// Options:
//   --category=one-pieces   tops | bottoms | one-pieces (dresses)
//   --photo-type=flat-lay   model (garment worn by someone) | flat-lay
//   --steps=50              10 to 50
//   --guidance=1.5          1.0 to 3.0
//   --seed=42
//   --[no-]segmentation-free
//   --out=result            output path without extension
//
// HF_TOKEN is read from the environment if set, and is never printed or saved.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const base = 'https://fashn-ai-fashn-vton-1-5.hf.space/gradio_api';
final baseUri = Uri.parse(base);

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

final _client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
final String? _token = () {
  final t = Platform.environment['HF_TOKEN']?.trim();
  return (t == null || t.isEmpty) ? null : t;
}();

Future<HttpClientResponse> _send(
  String method,
  Uri uri, {
  String? contentType,
  List<int>? body,
}) async {
  final req = await _client.openUrl(method, uri);
  // Only ever send the token to the Space itself.
  if (_token != null && uri.scheme == 'https' && uri.host == baseUri.host) {
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
  }
  if (contentType != null) {
    req.headers.set(HttpHeaders.contentTypeHeader, contentType);
  }
  if (body != null) {
    req.contentLength = body.length;
    req.add(body);
  }
  final res = await req.close().timeout(const Duration(minutes: 2));
  if (res.statusCode != 200) {
    final text = await res.transform(utf8.decoder).join();
    final short = text.length > 500 ? text.substring(0, 500) : text;
    throw ApiException('$method ${uri.path}: HTTP ${res.statusCode}\n$short');
  }
  return res;
}

Future<Uint8List> _bytes(HttpClientResponse res) async {
  final out = BytesBuilder(copy: false);
  await for (final chunk in res.timeout(const Duration(minutes: 1))) {
    out.add(chunk);
  }
  return out.takeBytes();
}

/// Identifies an image by its first bytes; file extensions can be wrong.
({String mime, String ext})? sniffImage(List<int> b) {
  bool at(int offset, String s) =>
      b.length >= offset + s.length &&
      String.fromCharCodes(b.sublist(offset, offset + s.length)) == s;
  if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return (mime: 'image/jpeg', ext: 'jpg');
  }
  if (at(1, 'PNG')) return (mime: 'image/png', ext: 'png');
  if (at(0, 'RIFF') && at(8, 'WEBP')) return (mime: 'image/webp', ext: 'webp');
  return null;
}

/// POST /upload (multipart field "files"). Returns the path on the server.
Future<String> upload(String filePath) async {
  final bytes = await File(filePath).readAsBytes();
  final type = sniffImage(bytes);
  if (type == null) {
    throw ApiException('$filePath is not a JPEG, PNG or WebP image. '
        'Convert HEIC photos to JPEG first.');
  }
  final boundary = 'dart-${DateTime.now().microsecondsSinceEpoch}';
  // A generic name, so the local file name is not sent to the Space.
  final body = BytesBuilder()
    ..add(utf8.encode('--$boundary\r\n'
        'Content-Disposition: form-data; name="files"; '
        'filename="image.${type.ext}"\r\n'
        'Content-Type: ${type.mime}\r\n\r\n'))
    ..add(bytes)
    ..add(utf8.encode('\r\n--$boundary--\r\n'));
  final res = await _send('POST', Uri.parse('$base/upload'),
      contentType: 'multipart/form-data; boundary=$boundary',
      body: body.takeBytes());
  final paths = jsonDecode(utf8.decode(await _bytes(res))) as List;
  return paths.single as String;
}

/// POST /call/try_on. Returns the event id.
Future<String> startTryOn(List<Object?> data) async {
  final res = await _send('POST', Uri.parse('$base/call/try_on'),
      contentType: 'application/json',
      body: utf8.encode(jsonEncode({'data': data})));
  final json = jsonDecode(utf8.decode(await _bytes(res))) as Map;
  return json['event_id'] as String;
}

/// GET /call/try_on/{event_id}: server-sent events until complete or error.
Future<Map<String, dynamic>> waitForResult(String eventId) async {
  final res = await _send('GET', Uri.parse('$base/call/try_on/$eventId'));
  var event = '';
  final lines = res
      .timeout(const Duration(minutes: 3)) // longest silence, not total time
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final line in lines) {
    if (line.startsWith('event:')) {
      event = line.substring(6).trim();
      stdout.writeln('  event: $event');
    } else if (line.startsWith('data:')) {
      final data = line.substring(5).trim();
      if (event == 'error') {
        throw ApiException('The Space reported an error: $data'
            '${data == 'null' ? ' (it gave no reason)' : ''}');
      }
      if (event == 'complete') {
        final first = (jsonDecode(data) as List).first;
        if (first is! Map<String, dynamic>) {
          throw ApiException('Completed without an image: $data');
        }
        return first;
      }
    }
  }
  throw ApiException('The event stream ended without a result.');
}

Map<String, Object> fileData(String path) => {
      'path': path,
      'meta': {'_type': 'gradio.FileData'},
    };

Future<void> main(List<String> args) async {
  final files = args.where((a) => !a.startsWith('--')).toList();
  final opts = <String, String>{};
  for (final a in args.where((a) => a.startsWith('--'))) {
    final i = a.indexOf('=');
    opts[i < 0 ? a.substring(2) : a.substring(2, i)] =
        i < 0 ? '' : a.substring(i + 1);
  }
  const known = {
    'category', 'photo-type', 'steps', 'guidance', 'seed', 'out',
    'segmentation-free', 'no-segmentation-free',
  };
  final category = opts['category'] ?? 'one-pieces';
  final photoType = opts['photo-type'] ?? 'flat-lay';
  final steps = int.tryParse(opts['steps'] ?? '50');
  final guidance = double.tryParse(opts['guidance'] ?? '1.5');
  final seed = int.tryParse(opts['seed'] ?? '42');
  if (files.length != 2 ||
      !known.containsAll(opts.keys) ||
      !const {'tops', 'bottoms', 'one-pieces'}.contains(category) ||
      !const {'model', 'flat-lay'}.contains(photoType) ||
      steps == null || steps < 10 || steps > 50 ||
      guidance == null || guidance < 1 || guidance > 3 ||
      seed == null) {
    stderr.writeln('Usage: dart tool/try_on.dart <person> <garment> '
        '[--category=tops|bottoms|one-pieces] [--photo-type=model|flat-lay] '
        '[--steps=10..50] [--guidance=1..3] [--seed=N] '
        '[--no-segmentation-free] [--out=result]');
    exitCode = 64;
    return;
  }

  final clock = Stopwatch()..start();
  try {
    stdout.writeln(_token == null
        ? 'HF_TOKEN is not set: calling anonymously.'
        : 'Using HF_TOKEN.');
    stdout.writeln('Uploading...');
    final person = await upload(files[0]);
    final garment = await upload(files[1]);
    stdout.writeln('Starting try-on...');
    // Order must match the parameters in GET /info.
    final eventId = await startTryOn([
      fileData(person),
      fileData(garment),
      category,
      photoType,
      steps,
      guidance,
      seed,
      !opts.containsKey('no-segmentation-free'),
    ]);
    final result = await waitForResult(eventId);
    final url = result['url'] as String? ?? '$base/file=${result['path']}';
    final image = await _bytes(await _send('GET', Uri.parse(url)));
    final type = sniffImage(image);
    if (type == null) throw ApiException('The result is not a known image.');
    final out = File('${opts['out'] ?? 'result'}.${type.ext}');
    await out.writeAsBytes(image);
    stdout.writeln('Saved ${out.path} (${image.length} bytes) '
        'in ${clock.elapsed.inSeconds}s');
  } on ApiException catch (e) {
    stderr.writeln('Failed: $e');
    exitCode = 1;
  } on TimeoutException {
    stderr.writeln('Failed: timed out waiting for the Space.');
    exitCode = 1;
  } on IOException catch (e) {
    stderr.writeln('Failed: $e');
    exitCode = 1;
  } finally {
    _client.close(force: true);
  }
}
