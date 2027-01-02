// Talks to the local replay server (replay/oprivview_replay/server.py)

import 'dart:convert';
import 'dart:io';

class StudioError implements Exception {
  final String message;
  StudioError(this.message);
  @override
  String toString() => message;
}

class ParamSpec {
  final String name, label, help, kind;
  final Object? defaultValue;
  final List<String>? choices;
  final bool many, advanced;

  /// about the video being made, not the screen in it
  final bool videoOnly;
  ParamSpec(Map<String, dynamic> j)
      : name = j['name'],
        label = j['label'],
        help = j['help'],
        kind = j['kind'],
        defaultValue = j['default'],
        choices = (j['choices'] as List?)?.cast<String>(),
        many = j['many'] as bool,
        advanced = j['advanced'] == true,
        videoOnly = j['video_only'] == true;
}

class RouteInfo {
  final String route;
  final int first, last;
  final bool onDevice, onConnect, onArchive;
  final String? localStart;
  final double? km;
  /// 'full' when the comma, an archive folder or Connect has everything, 'logs' for the full log with the small video, 'quick' for the
  /// small files only, 'small' for a drive on Connect whose files have not been looked at yet
  final String detail;
  /// the towns it started and ended in, when they are known
  final String? place;
  /// set on someone else's public drive: what to give [StudioApi.removeDrive] to take it off the list
  final String? addedAs;

  /// for the list's filters: the day it started in its own time, the towns at each end, whether the sun was up at the
  /// start, and the most detail this computer already has for all of it ('full', 'logs', 'quick'); each null when not
  /// known
  final DateTime? localDate;
  final String? startPlace, endPlace;
  final bool? daylight;
  final String? stored;
  RouteInfo(Map<String, dynamic> j)
      : route = j['route'],
        first = j['first'],
        last = j['last'],
        onDevice = j['on_device'] == true,
        onConnect = j['on_connect'] == true,
        onArchive = j['on_archive'] == true,
        localStart = j['local_start'] as String?,
        km = (j['km'] as num?)?.toDouble(),
        detail = j['detail'] as String? ?? 'full',
        place = j['place'] as String?,
        addedAs = j['entry'] as String?,
        localDate = DateTime.tryParse(j['local_date'] as String? ?? ''),
        startPlace = j['start_place'] as String?,
        endPlace = j['end_place'] as String?,
        daylight = j['daylight'] as bool?,
        stored = j['stored'] as String?;
}

class RangeRequest {
  final String route;
  final int? startSegment, endSegment;
  final String? startTime, endTime;
  RangeRequest(this.route, {this.startSegment, this.endSegment, this.startTime, this.endTime});
  Map<String, dynamic> toJson() => {
        'route': route,
        'start_segment': startSegment,
        'end_segment': endSegment,
        'start_time': startTime,
        'end_time': endTime,
      };
}

class StudioApi {
  final Uri base;
  StudioApi(this.base);
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);

  Future<dynamic> _call(String method, String path, [Object? body]) async {
    final req = await _client.openUrl(method, base.resolve(path));
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode >= 400) {
      String detail = text;
      try {
        detail = (jsonDecode(text) as Map)['detail'].toString();
      } catch (_) {}
      throw StudioError(detail);
    }
    return jsonDecode(text);
  }

  Future<bool> healthy() async {
    try {
      await _call('GET', '/health');
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<ParamSpec>> params() async => [for (final j in await _call('GET', '/params')) ParamSpec(j)];

  /// [error] says what could not be reached (the comma, Connect, or both); the routes found are returned anyway.
  /// [metric] is the comma's km or miles setting when it last answered, null when it never has.
  /// [waiting]: the comma has not answered yet, and these are the drives from elsewhere; [waitForComma] then gives all.
  Future<({List<RouteInfo> routes, String? error, bool? metric, bool waiting})> routes({bool waitForComma = false}) async {
    final j = await _call('GET', waitForComma ? '/routes?wait=true' : '/routes');
    return (
      routes: [for (final r in j['routes']) RouteInfo(r)],
      error: j['error'] as String?,
      metric: j['metric'] as bool?,
      waiting: j['waiting'] == true
    );
  }

  /// [preview] prepares the drive for the window to play instead of encoding an MP4; [check] only finds the range, and
  /// the job ends with it in 'range'
  Future<Map<String, dynamic>> startJob(RangeRequest r, Map<String, Object?> options, String? output,
          {bool preview = false, bool check = false}) async =>
      await _call('POST', '/jobs', {...r.toJson(), 'options': options, 'output': output, 'preview': preview, 'check': check});

  Future<Map<String, dynamic>> job(String id) async => await _call('GET', '/jobs/$id');

  Future<Map<String, dynamic>> seek(String jobFile, int frame) async =>
      (await _call('POST', '/preview/seek', {'job_file': jobFile, 'frame': frame})) as Map<String, dynamic>;

  Future<void> addDrive(String text) async => await _call('POST', '/drives/add', {'text': text});

  Future<void> removeDrive(String entry) async => await _call('POST', '/drives/remove', {'text': entry});

  /// how an upload of [route]'s full files to Connect, asked for by the app, is going (server.py upload_status)
  Future<Map<String, dynamic>> uploadStatus(String route) async => await _call('GET', '/uploads/$route');

  Future<Map<String, dynamic>> settings() async => await _call('GET', '/settings');

  Future<Map<String, dynamic>> changeSettings(Map<String, Object?> changes) async => await _call('PUT', '/settings', changes);

  Future<Map<String, dynamic>> checkHost(String address) async => await _call('POST', '/settings/check-host', {'address': address});

  /// how each archive folder is now: {path, drives, error}; [again] has one that would not connect tried once more
  Future<List<dynamic>> checkArchives({bool again = false}) async => await _call('POST', '/settings/archives/check', {'again': again});

  /// throws [StudioError] when the folder cannot be read or has no drives in it
  Future<void> addArchive(String path) async => await _call('POST', '/settings/archives/add', {'path': path});

  Future<void> removeArchive(String path) async => await _call('POST', '/settings/archives/remove', {'path': path});

  Future<List<dynamic>> findComma() async => await _call('POST', '/settings/find-comma', {});

  Future<Map<String, dynamic>> createSshKey() async => await _call('POST', '/settings/ssh-key', {});

  Future<Map<String, dynamic>> saveToken(String token) async => await _call('POST', '/settings/token', {'token': token});

  Future<Map<String, dynamic>> clearCache() async => await _call('POST', '/settings/clear-cache', {});

  Future<Map<String, dynamic>> cancel(String id) async => await _call('POST', '/jobs/$id/cancel', {});

  /// the user's answer to a job's question: whether to copy over the comma's metered connection now
  Future<Map<String, dynamic>> answer(String id, bool copyNow) async =>
      await _call('POST', '/jobs/$id/answer', {'copy_now': copyNow});

  /// stop a render early but keep the frames made so far, as a clip marked partial
  Future<Map<String, dynamic>> finish(String id) async => await _call('POST', '/jobs/$id/finish', {});

  void close() => _client.close(force: true);
}
