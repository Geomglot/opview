// connection manager — the orchestrator
// discover → connect → parse → apply to UIState
//
// one class ties it all together:
//   1. discover comma device via mDNS
//   2. connect WebRTC (video + data channel)
//   3. parse incoming telemetry via adapter
//   4. dispatch to UIState
//   5. reconnect on failure

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/discovery.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/services/adapter.dart';
import 'package:opview/services/connection_log.dart';
import 'package:opview/services/data_watchdog.dart';
import 'package:opview/services/video_quality.dart';
import 'package:opview/services/impl/mdns_discovery.dart';
import 'package:opview/services/impl/subnet_scan_discovery.dart';
import 'package:opview/services/impl/webrtc_transport.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/services/system_service.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/system/webrtc/webrtcd_api.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// retry config
const _retryDelay = Duration(seconds: 2);

// delay before re-discovery after all retries exhausted
const _rediscoverDelay = Duration(seconds: 15);

// SharedPreferences key for cached host
const _cachedHostKey = 'last_known_host';

// SharedPreferences key for a host the user typed in (skips discovery)
const _manualHostKey = 'manual_host';

// camera switching thresholds (augmented_road_view.py:36-37)
// older branches, in Experimental mode
const wideCamMaxSpeed = 10.0;  // m/s — switch to wide below this
const roadCamMinSpeed = 15.0;  // m/s — switch to road above this
// branches without Experimental mode (geo-dev10-a, geo-dev10plus-a), whenever openpilot controls longitudinal
const longWideCamMaxSpeed = 5.0;
const longRoadCamMinSpeed = 10.0;

/// the camera the comma's own screen would show ('road' or 'wideRoad'), from the one showing now
/// (augmented_road_view.py _switch_stream_if_needed). Branches without Experimental mode say whether openpilot
/// controls longitudinal; older ones leave it out and use Experimental mode, with higher speeds.
String cameraTarget(UIState st, String current) {
  final long = st.openpilotLongitudinal;
  final useWide = long ?? st.experimentalMode;
  if (!useWide) return 'road';
  final below = long == null ? wideCamMaxSpeed : longWideCamMaxSpeed;
  final above = long == null ? roadCamMinSpeed : longRoadCamMinSpeed;
  if (st.vEgo < below) return 'wideRoad';
  if (st.vEgo > above) return 'road';
  return current;  // hysteresis zone — keep current
}

class ConnectionManager {
  final UIState _uiState;
  final Discovery _discovery;
  final Transport _transport;
  final TelemetryAdapter _adapter;
  final ConnectionLog? log;

  dynamic get videoRenderer => _transport.videoRenderer;

  ConnectionManager(
    this._uiState, {
    Discovery? discovery,
    Transport? transport,
    TelemetryAdapter? adapter,
    this.log,
  })  : _discovery = discovery ??
            MultiDiscovery([MdnsDiscovery(), SubnetScanDiscovery()]),
        _transport = transport ?? WebRTCTransport(),
        _adapter = adapter ?? CerealAdapter();

  String? _host;

  /// address of the comma in use or being tried, if any
  String? get host => _host;
  StreamSubscription? _deviceSub;
  StreamSubscription? _dataSub;
  StreamSubscription? _stateSub;
  Timer? _retryTimer;
  final _connectivity = Connectivity();
  StreamSubscription? _connectivitySub;
  bool _hadWifi = false;
  bool _connecting = false;
  bool _paused = false;
  bool _discovering = false;   // guard against duplicate _startDiscovery() (start() + connectivity race)
  bool _reconnecting = false;  // guard against re-entrant _scheduleReconnect
  int _connectEpoch = 0;       // invalidate stale in-flight connects
  int _retryCount = 0;
  static const _maxRetries = 3;

  // telemetry that stops while the video keeps playing: flag it, wait for it to recover, then rebuild
  final _watchdog = DataWatchdog();
  Timer? _watchdogTimer;

  // how the stream arrives, read every [_statsEvery] checks: for the log, and to know whether the video still plays
  static const _checkEvery = Duration(milliseconds: 500);
  static const _statsEvery = 4;
  final _load = AppLoad();
  int _checks = 0;
  DateTime? _lastCheck;
  LinkStats? _lastStats;
  bool _readingStats = false;
  bool _videoPlaying = false;
  int _messages = 0;
  int _worstGapMs = 0;
  DateTime? _lastMessage;
  bool _firstDataLogged = false;  // in this session
  String _streamType = 'road';
  final _quality = VideoQualityControl();
  int _cameraRepeats = 0;  // the camera request is not answered either: say it again at the next readings

  /// update status line shown on the connecting overlay
  void _setStatus(String msg) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    debugPrint('[opview] $msg');
    log?.add(msg);
    log?.flush();
    _uiState.addConnectionStatus('[$ts] $msg');
    if (!_uiState.isConnected) _uiState.notifyNow();
  }

  /// start discovery + auto-connect + network monitoring
  /// tries cached host first for fast reconnect, mDNS in parallel as fallback
  void start() async {
    _listenConnectivity();

    // a typed address is only used on the network it belongs to; on any other, search as usual
    final manualHost = await loadManualHost();
    if (manualHost != null && await _isOnSameSubnet(manualHost)) {
      _setStatus('using manual host $manualHost');
      _host = manualHost;
      _connect();
      return;
    }
    if (manualHost != null) {
      _setStatus('manual host $manualHost on different subnet, searching instead');
    }

    final cachedHost = await _loadCachedHost();
    if (cachedHost != null && await _isOnSameSubnet(cachedHost)) {
      _setStatus('trying cached host $cachedHost');
      _host = cachedHost;
      _startDiscovery(); // mDNS in parallel as fallback
      _connect();
    } else {
      if (cachedHost != null) {
        _setStatus('cached host $cachedHost on different subnet, skipping');
      }
      _setStatus('searching for comma device…');
      _startDiscovery();
    }
  }

  /// monitor WiFi state — restart discovery when WiFi connects
  void _listenConnectivity() {
    _connectivitySub?.cancel();
    _connectivitySub = _connectivity.onConnectivityChanged.listen((result) {
      final hasWifi = result.contains(ConnectivityResult.wifi);
      if (hasWifi && !_hadWifi) {
        _setStatus('WiFi connected, searching…');
        _hadWifi = true;
        if (_host == null && !_paused) {
          _startDiscovery();
        }
      } else if (!hasWifi && _hadWifi) {
        _hadWifi = false;
      }
    });
  }

  Future<void> _startDiscovery() async {
    if (_discovering) return; // already searching — avoid duplicate mDNS sessions
    _discovering = true;
    _deviceSub?.cancel();
    _deviceSub = _discovery.devices.listen(_onDeviceFound);
    await _discovery.start();
  }

  void _stopDiscovery() {
    if (!_discovering) return;
    _discovering = false;
    _discovery.stop();
  }

  /// first device found → connect, dropping any attempt still waiting on an old address
  void _onDeviceFound(DiscoveredDevice device) {
    if (_uiState.isConnected) return; // already connected via cached host
    _stopDiscovery();
    if (_connecting && _host == device.host) return; // already trying it
    _setStatus('found ${device.displayName} at ${device.host}');
    if (_connecting || _reconnecting) {
      // the old address can take 20 s to time out; there is no point waiting for it
      _teardown();
      _retryCount = 0;
    }
    _host = device.host;
    _connect();
  }

  Future<void> _connect() async {
    if (_connecting || _host == null || _paused) return;
    _connecting = true;
    _reconnecting = false;
    final epoch = ++_connectEpoch;

    // cancel stale listeners before attempting new connection
    _stateSub?.cancel();
    _stateSub = null;

    try {
      _setStatus('connecting to $_host (camera: $_streamType)');
      await _transport.connect(_host!, camera: _streamType);
      if (epoch != _connectEpoch) return; // superseded by newer connect
      _retryCount = 0;
      _listenData();
      _listenState();
      _startWatchdog();
      _setConnected(true);
      _uiState.notifyNow(); // the video has a new renderer, also when the screen never saw the break
      _stopDiscovery(); // connected — stop any parallel mDNS
      _saveCachedHost(_host!);
      _setStatus('connected');
    } catch (e) {
      if (epoch != _connectEpoch) return; // superseded, don't reconnect
      _setStatus('connection failed: $e');
      _scheduleReconnect();
    } finally {
      if (epoch == _connectEpoch) _connecting = false;
    }
  }

  /// listen to data channel → adapter → UIState
  void _listenData() {
    _dataSub?.cancel();
    _dataSub = _transport.dataStream.listen((chunk) {
      final reason = parseDisconnect(chunk);
      if (reason != null) {
        _onServerDisconnect(reason);
        return;
      }
      _countMessage();
      if (_watchdog.onData()) {
        log?.add('data is back');
        _setDataStale(false);
      }
      _adapter.apply(_uiState, chunk);
      _switchStreamIfNeeded();
    });
  }

  void _startWatchdog() {
    _watchdog.connected();
    _watchdogTimer?.cancel();
    _checks = 0;
    _lastCheck = null;
    _lastStats = null;
    _videoPlaying = false;
    _messages = 0;
    _worstGapMs = 0;
    _lastMessage = DateTime.now();
    _firstDataLogged = false;
    _cameraRepeats = 0;
    if (log != null) _load.start();
    _watchdogTimer = Timer.periodic(_checkEvery, (_) => _checkData());
  }

  /// the longest wait between two messages, for the log
  void _noteGap(DateTime now) {
    final last = _lastMessage;
    if (last == null) return;
    final gap = now.difference(last).inMilliseconds;
    if (gap > _worstGapMs) _worstGapMs = gap;
  }

  void _countMessage() {
    final now = DateTime.now();
    if (!_firstDataLogged) {
      _firstDataLogged = true;
      log?.add('first data');
      _askQuality(_quality.started());
    }
    _noteGap(now);
    _messages++;
    _lastMessage = now;
  }

  Future<void> _readStats() async {
    if (_readingStats) return;
    _readingStats = true;
    final epoch = _connectEpoch;
    try {
      final stats = await _transport.stats().timeout(const Duration(seconds: 3), onTimeout: () => null);
      final wifi = log == null ? null : await readWifi();
      if (stats == null || epoch != _connectEpoch) return;
      _videoPlaying = stats.framesDecoded > (_lastStats?.framesDecoded ?? 0);
      _noteGap(DateTime.now());
      log?.add('${describeLink(stats, _lastStats, messages: _messages, worstGapMs: _worstGapMs, wifi: wifi)} | ${_load.take()}');
      if (_firstDataLogged) {
        final before = _quality.quality;
        final ask = _quality.reading(
          worstGapMs: _worstGapMs,
          roundTripMs: stats.roundTripMs,
          packets: stats.packets - (_lastStats?.packets ?? 0),
          lost: stats.lost - (_lastStats?.lost ?? 0),
        );
        if (_quality.quality != before) log?.add('video quality ${before.name} to ${_quality.quality.name}');
        if (ask != null) _askQuality(ask);
        if (_cameraRepeats > 0) {
          _cameraRepeats--;
          _askCamera();
        }
      }
      _lastStats = stats;
      _messages = 0;
      _worstGapMs = 0;
      log?.flush();
    } finally {
      _readingStats = false;
    }
  }

  void _checkData() {
    if (_paused || _connecting || !_uiState.isConnected) return;
    final now = DateTime.now();
    final last = _lastCheck;
    if (last != null) _load.addLate(now.difference(last) - _checkEvery);
    _lastCheck = now;
    if (++_checks % _statsEvery == 0) _readStats();
    switch (_watchdog.check(videoPlaying: _videoPlaying)) {
      case WatchdogAction.none:
        return;
      case WatchdogAction.stale:
        _setStatus('no data for ${DataWatchdog.staleAfter.inMilliseconds} ms, video ${_videoPlaying ? 'still playing' : 'not playing'}');
        _setDataStale(true);
        final ask = _quality.stalled();
        if (ask != null) {
          log?.add('video quality to ${ask.name}');
          _askQuality(ask);
        }
      case WatchdogAction.restart:
        // it did not recover: the same as reopening the app, a fresh session with the same camera
        _setStatus('no data, rebuilding the session (${_watchdog.restarts})');
        _setDataStale(true);
        _teardown();
        _retryCount = 0;
        _connect();
    }
  }

  void _setDataStale(bool stale) {
    if (_uiState.dataStale == stale) return;
    _uiState.dataStale = stale;
    _uiState.notifyNow();
  }

  /// webrtcd ended the session: reconnect at once after a timeout (it shuts
  /// down 5 s after the last session ends), but do not fight another viewer
  void _onServerDisconnect(String reason) {
    if (isTakeover(reason)) {
      _setStatus('another viewer took over, reopen opview to reconnect');
      _setConnected(false);
      pause();
      return;
    }
    _setStatus('device ended session ($reason), reconnecting');
    _teardown();
    _retryCount = 0;
    _connect();
  }

  void _askQuality(VideoQuality quality) =>
      _transport.send(jsonEncode({'type': 'livestreamSettings', 'data': {'quality': quality.name}}));

  bool _askCamera() =>
      _transport.send(jsonEncode({'type': 'livestreamCameraSwitch', 'data': {'camera': _streamType}}));

  /// switch camera as the comma's screen does (cameraTarget), within the session: a new one costs a second or more
  void _switchStreamIfNeeded() {
    final target = cameraTarget(_uiState, _streamType);
    if (target == _streamType) return;
    _streamType = target;
    _uiState.streamType = target;
    _setStatus('camera switch → $_streamType');
    if (_askCamera()) {
      _cameraRepeats = 2;
      _uiState.notifyNow();
      return;
    }
    // no open channel: reconnect with the new camera, no retry counting
    _teardown();
    _retryCount = 0;
    _connect();
  }

  /// listen for connection state → reconnect on failure
  void _listenState() {
    _stateSub?.cancel();
    _stateSub = _transport.stateStream.listen((state) {
      if (state == TransportState.failed) {
        _setStatus('connection lost');
        _scheduleReconnect();
      } else if (state == TransportState.disconnected) {
        // wait for it to come back; the watchdog rebuilds the session if no data arrives
        _setStatus('the comma is not answering');
      } else if (state == TransportState.connected) {
        log?.add('link up');
      }
    });
  }

  /// update connection state + toggle screen wake lock
  void _setConnected(bool connected) {
    if (_uiState.isConnected == connected) return;
    _uiState.isConnected = connected;
    _uiState.notifyNow();
    wake_lock.setKeepScreenOn(connected);
  }

  /// cancel all timers and subscriptions (but keep _host and _deviceSub)
  void _teardown() {
    _connectEpoch++;  // invalidate any in-flight _transport.connect()
    _retryTimer?.cancel();
    _watchdogTimer?.cancel();
    _dataSub?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    _adapter.reset();
    _connecting = false;
    _reconnecting = false;
    _transport.close();  // close current connection immediately
  }

  /// exponential backoff reconnect, fall back to re-discovery after max retries
  void _scheduleReconnect() {
    // prevent re-entrant calls (state listener + catch block firing together)
    if (_reconnecting || _paused) return;
    _reconnecting = true;

    _retryTimer?.cancel();
    _watchdogTimer?.cancel();
    _dataSub?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    _adapter.reset();
    _transport.close();  // free server-side session
    _setDataStale(false);
    _setConnected(false);

    _retryCount++;

    if (_retryCount > _maxRetries) {
      // give up on this host, wait then re-discover
      _setStatus('$_maxRetries retries failed, re-discovering in ${_rediscoverDelay.inSeconds}s');
      _host = null;
      _retryCount = 0;
      _retryTimer = Timer(_rediscoverDelay, () {
        if (_paused) return;
        _reconnecting = false;
        _startDiscovery();
      });
      return;
    }

    _setStatus('retry $_retryCount/$_maxRetries in ${_retryDelay.inSeconds}s');
    _retryTimer = Timer(_retryDelay, () {
      _reconnecting = false;
      _connect();
    });
  }

  /// stop all activity — call when app goes to background
  void pause() {
    if (_paused) return;
    _paused = true;
    _setStatus('paused');
    _teardown();
    _load.stop();
    log?.flush();
  }

  /// tear down current connection and re-discover
  /// tries cached host first, mDNS in parallel (handles IP changes)
  void reconnect() {
    _paused = false;
    _setStatus('reconnecting…');
    _teardown();
    _retryCount = 0;
    _host = null;
    start();
  }

  /// host the user typed in, or null to use discovery
  Future<String?> loadManualHost() async {
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString(_manualHostKey)?.trim();
    return (host == null || host.isEmpty) ? null : host;
  }

  /// set (or clear with null/empty) the manual host, then reconnect
  Future<void> setManualHost(String? host) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = host?.trim() ?? '';
    if (trimmed.isEmpty) {
      await prefs.remove(_manualHostKey);
    } else {
      await prefs.setString(_manualHostKey, trimmed);
    }
    _stopDiscovery();
    reconnect();
  }

  static Future<String?> _loadCachedHost() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_cachedHostKey);
  }

  void _saveCachedHost(String host) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cachedHostKey, host);
  }

  /// check if a host IP is on the same /24 subnet as any local interface
  /// catches network switches (e.g. home wifi → hotspot, even within 192.168.x.x)
  Future<bool> _isOnSameSubnet(String host) async {
    try {
      final hostAddr = InternetAddress.tryParse(host);
      if (hostAddr == null) return true; // hostname, not IP — let it try

      final hostBytes = hostAddr.rawAddress;
      if (hostBytes.length != 4) return true; // IPv6 — skip check

      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type != InternetAddressType.IPv4) continue;
          final localBytes = addr.rawAddress;
          // /24 match: same first three octets
          if (localBytes[0] == hostBytes[0] &&
              localBytes[1] == hostBytes[1] &&
              localBytes[2] == hostBytes[2]) {
            return true;
          }
        }
      }
      return false;
    } catch (e) {
      debugPrint('[opview] subnet check failed: $e');
      return true; // fail open — let it try
    }
  }

  Future<void> dispose() async {
    _load.stop();
    log?.flush();
    _retryTimer?.cancel();
    _connectivitySub?.cancel();
    _teardown();
    _deviceSub?.cancel();
    _discovery.dispose();
    await _transport.dispose();
  }
}
