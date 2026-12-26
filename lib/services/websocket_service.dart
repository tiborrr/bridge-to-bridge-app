import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

enum WsConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
  simulated,
}

class SeatPrecision {
  final int seat;
  final String? side;
  final String? role;
  final double? offsetMs; // Null when no valid catch has been detected
  final double? spm;
  final String? name;
  final double? clockUncertaintyMs;

  SeatPrecision({
    required this.seat,
    this.side,
    this.role,
    this.offsetMs,
    this.spm,
    this.name,
    this.clockUncertaintyMs,
  });

  factory SeatPrecision.fromJson(Map<String, dynamic> json) {
    return SeatPrecision(
      seat: int.tryParse(json['seat'].toString()) ?? 0,
      side: json['side']?.toString(),
      role: json['role']?.toString(),
      offsetMs: (json['offset_ms'] as num?)?.toDouble(),
      spm: (json['spm'] as num?)?.toDouble(),
      name: json['name']?.toString(),
      clockUncertaintyMs: (json['clock_uncertainty_ms'] as num?)?.toDouble(),
    );
  }
}

class BoatStatus {
  final double? speedKmh;
  final String? raceState;
  final double? elapsedSeconds;
  final double? distanceToTargetMeters;
  final int? updatedAtMs;
  final bool steerConnected;
  final int? sequence;
  final String? savedSessionId;
  final String? runId;
  final bool startedByGate;
  final bool isReset;
  final String? cancelledRunId;
  final int? resetSequence;

  const BoatStatus({
    this.speedKmh,
    this.raceState,
    this.elapsedSeconds,
    this.distanceToTargetMeters,
    this.updatedAtMs,
    this.steerConnected = true,
    this.sequence,
    this.savedSessionId,
    this.runId,
    this.startedByGate = false,
    this.isReset = false,
    this.cancelledRunId,
    this.resetSequence,
  });

  factory BoatStatus.fromJson(Map<String, dynamic> json) {
    return BoatStatus(
      speedKmh: (json['speed_kmh'] as num?)?.toDouble(),
      raceState: json['race_state']?.toString(),
      elapsedSeconds: (json['elapsed_seconds'] as num?)?.toDouble(),
      distanceToTargetMeters: (json['distance_to_target_m'] as num?)?.toDouble(),
      updatedAtMs: (json['updated_at_ms'] as num?)?.toInt(),
      steerConnected: json['steer_connected'] != false,
      sequence: (json['sequence'] as num?)?.toInt(),
      savedSessionId: json['saved_session_id']?.toString(),
      runId: json['run_id']?.toString(),
      startedByGate: json['started_by_gate'] == true,
      isReset: json['is_reset'] == true,
      cancelledRunId: json['cancelled_run_id']?.toString(),
      resetSequence: (json['reset_sequence'] as num?)?.toInt(),
    );
  }
}

class TeamData {
  final double strokeSpm;
  final int? syncScore; // Null when < 2 valid rowers have catches
  final int activeRowers;
  final List<SeatPrecision> seatPrecisions;
  final BoatStatus? boatStatus;
  final String? referenceSource; // 'stroke', 'median', or null (for catch timing)
  final String? rateSource; // 'stroke', 'average', or null (for SPM display label)
  final double? referenceClockUncertaintyMs;
  final List<int> seatConflicts;
  final DateTime receivedAt;

  TeamData({
    required this.strokeSpm,
    this.syncScore,
    int? activeRowers,
    required this.seatPrecisions,
    this.boatStatus,
    this.referenceSource,
    this.rateSource,
    this.referenceClockUncertaintyMs,
    this.seatConflicts = const [],
    DateTime? receivedAt,
  })  : activeRowers = activeRowers ?? seatPrecisions.length,
        receivedAt = receivedAt ?? DateTime.now();

  factory TeamData.fromJson(Map<String, dynamic> json) {
    final precisionsList = json['seat_precisions'] as List? ?? [];
    final precisions =
        precisionsList.map((e) => SeatPrecision.fromJson(e as Map<String, dynamic>)).toList();
    final conflictsList = json['seat_conflicts'] as List? ?? const [];
    return TeamData(
      strokeSpm: (json['stroke_spm'] as num? ?? 0).toDouble(),
      syncScore: (json['sync_score'] as num?)?.toInt(),
      activeRowers: (json['active_rowers'] as num?)?.toInt() ?? precisions.length,
      seatPrecisions: precisions,
      boatStatus: json['boat_status'] is Map<String, dynamic>
          ? BoatStatus.fromJson(json['boat_status'] as Map<String, dynamic>)
          : null,
      referenceSource: json['reference_source']?.toString(),
      rateSource: json['rate_source']?.toString(),
      referenceClockUncertaintyMs: (json['reference_clock_uncertainty_ms'] as num?)?.toDouble(),
      seatConflicts: conflictsList.map((e) => int.tryParse(e.toString()) ?? 0).where((s) => s > 0).toList(),
      receivedAt: DateTime.now(),
    );
  }
}

class _ClockSample {
  final double offsetMs;
  final double rttMs;
  const _ClockSample({required this.offsetMs, required this.rttMs});
}

class WebsocketService {
  static const Duration _pingInterval = Duration(seconds: 8);
  static const Duration _pongTimeout = Duration(seconds: 18);

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  Timer? _watchdogTimer;

  String? _activeTeamId;
  String? _staticAuthToken;
  Future<String?> Function()? _tokenProvider;
  int _reconnectAttempts = 0;
  bool _reconnectScheduled = false;
  bool _intentionallyDisconnected = false;

  DateTime? _lastServerActivityAt;
  final List<_ClockSample> _clockSamples = [];
  double? _clockOffsetMs;
  double? _clockUncertaintyMs;

  WsConnectionState _connectionState = WsConnectionState.disconnected;
  WsConnectionState get connectionState => _connectionState;

  /// Best-estimate NTP offset `serverMs - clientMs` from lowest-RTT pong samples.
  double? get clockOffsetMs => _clockOffsetMs;

  /// One-way timing uncertainty `minRttMs / 2` in milliseconds.
  double? get clockUncertaintyMs => _clockUncertaintyMs;

  /// Converts a local Unix ms timestamp to server clock using the calibrated NTP offset.
  int? toServerTimeMs(int clientMs) {
    if (_clockOffsetMs == null) return null;
    return (clientMs + _clockOffsetMs!).round();
  }

  final _teamDataController = StreamController<TeamData>.broadcast();
  final _connectionStateController = StreamController<WsConnectionState>.broadcast();

  Stream<TeamData> get teamDataStream => _teamDataController.stream;
  Stream<WsConnectionState> get connectionStateStream => _connectionStateController.stream;

  void _setConnectionState(WsConnectionState next) {
    if (_connectionState == next) return;
    _connectionState = next;
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(next);
    }
  }

  /// Processes a `pong` payload (exposed for unit testing NTP clock sync).
  @visibleForTesting
  void handlePongPayload(Map<String, dynamic> data, {int? nowClientMs}) {
    final clientSent = (data['client_ms'] as num?)?.toDouble();
    final serverMs = (data['server_ms'] as num?)?.toDouble();
    if (clientSent == null || serverMs == null) return;

    final receivedMs = (nowClientMs ?? DateTime.now().millisecondsSinceEpoch).toDouble();
    final rttMs = receivedMs - clientSent;
    if (rttMs < 0 || rttMs > 5000) return;

    final offsetMs = serverMs - (clientSent + rttMs / 2.0);
    _clockSamples.add(_ClockSample(offsetMs: offsetMs, rttMs: rttMs));
    if (_clockSamples.length > 6) {
      _clockSamples.removeAt(0);
    }

    // NTP-style filter: prefer lowest-RTT sample because it has minimal asymmetric queue delay.
    _ClockSample best = _clockSamples.first;
    for (final s in _clockSamples) {
      if (s.rttMs < best.rttMs) best = s;
    }
    _clockOffsetMs = best.offsetMs;
    _clockUncertaintyMs = best.rttMs / 2.0;
  }

  /// Connects to the team sync WebSocket room.
  /// Pass [tokenProvider] so automatic reconnects always fetch a fresh, non-expired JWT.
  void connect(
    String teamId, {
    String? authToken,
    Future<String?> Function()? tokenProvider,
  }) {
    _intentionallyDisconnected = false;
    _activeTeamId = teamId;
    _staticAuthToken = authToken;
    _tokenProvider = tokenProvider;
    _reconnectAttempts = 0;
    _reconnectScheduled = false;
    _reconnectTimer?.cancel();
    _clockSamples.clear();
    _clockOffsetMs = null;
    _clockUncertaintyMs = null;
    _openSocket();
  }

  Future<void> _openSocket() async {
    final teamId = _activeTeamId;
    if (teamId == null || _intentionallyDisconnected) return;

    _reconnectScheduled = false;
    _pingTimer?.cancel();
    _watchdogTimer?.cancel();
    _subscription?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}

    _setConnectionState(
      _reconnectAttempts == 0 ? WsConnectionState.connecting : WsConnectionState.reconnecting,
    );

    String? token = _staticAuthToken;
    if (_tokenProvider != null) {
      try {
        token = await _tokenProvider!();
      } catch (_) {
        // Keep last known token if offline refresh fails transiently.
      }
    }
    if (_intentionallyDisconnected || _activeTeamId != teamId) return;

    final baseUrl = dotenv.env['API_BASE_URL'] ?? 'https://brug-tot-brug.casteleijn.com';
    final wsBase = baseUrl.startsWith('https')
        ? baseUrl.replaceFirst('https', 'wss')
        : baseUrl.replaceFirst('http', 'ws');
    final tokenQuery = (token != null && token.isNotEmpty)
        ? '?token=${Uri.encodeQueryComponent(token)}'
        : '';

    try {
      _channel = WebSocketChannel.connect(Uri.parse('$wsBase/ws/team/$teamId$tokenQuery'));
      _channel!.ready.then((_) {
        if (!_intentionallyDisconnected) {
          _reconnectAttempts = 0;
          _reconnectScheduled = false;
          _lastServerActivityAt = DateTime.now();
          _setConnectionState(WsConnectionState.connected);
          _sendPing();
          _startPingAndWatchdog();
        }
      }).catchError((Object e) {
        debugPrint('Websocket ready error: $e');
        _scheduleReconnect();
      });

      _subscription = _channel!.stream.listen(
        (message) {
          _lastServerActivityAt = DateTime.now();
          if (_connectionState != WsConnectionState.connected) {
            _reconnectAttempts = 0;
            _reconnectScheduled = false;
            _setConnectionState(WsConnectionState.connected);
            _startPingAndWatchdog();
          }
          try {
            final data = jsonDecode(message.toString());
            if (data is Map<String, dynamic>) {
              if (data['type'] == 'pong') {
                handlePongPayload(data);
              } else if (data['type'] == 'team_update') {
                _teamDataController.add(TeamData.fromJson(data));
              }
            }
          } catch (e) {
            debugPrint('Error parsing websocket message: $e');
          }
        },
        onError: (Object error) {
          debugPrint('Websocket Error: $error');
          _scheduleReconnect();
        },
        onDone: () {
          debugPrint('Websocket closed');
          _scheduleReconnect();
        },
      );
    } catch (e) {
      debugPrint('Failed to connect to websocket: $e');
      _scheduleReconnect();
    }
  }

  void _sendPing() {
    if (_connectionState != WsConnectionState.connected) return;
    sendTelemetry({
      'type': 'ping',
      'client_ms': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void _startPingAndWatchdog() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(_pingInterval, (_) => _sendPing());

    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_connectionState != WsConnectionState.connected) return;
      final lastActivity = _lastServerActivityAt;
      if (lastActivity != null && DateTime.now().difference(lastActivity) > _pongTimeout) {
        debugPrint('Websocket pong watchdog triggered — forcing reconnect.');
        try {
          _channel?.sink.close();
        } catch (_) {}
        _scheduleReconnect();
      }
    });
  }

  void _scheduleReconnect() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    if (_intentionallyDisconnected || _activeTeamId == null) {
      _setConnectionState(WsConnectionState.disconnected);
      return;
    }
    // Guard against ready.catchError + onError + onDone incrementing backoff multiple times.
    if (_reconnectScheduled) return;
    _reconnectScheduled = true;
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySec = (1 << (_reconnectAttempts - 1).clamp(0, 4)).clamp(1, 15);
    _setConnectionState(WsConnectionState.reconnecting);
    _reconnectTimer = Timer(Duration(seconds: delaySec), _openSocket);
  }

  void sendTelemetry(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || _connectionState == WsConnectionState.disconnected) return;
    try {
      channel.sink.add(jsonEncode(payload));
    } catch (e) {
      debugPrint('Failed to send websocket telemetry: $e');
    }
  }

  void disconnect() {
    _intentionallyDisconnected = true;
    _activeTeamId = null;
    _staticAuthToken = null;
    _tokenProvider = null;
    _reconnectScheduled = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _subscription?.cancel();
    _subscription = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _setConnectionState(WsConnectionState.disconnected);
  }

  void dispose() {
    disconnect();
    _teamDataController.close();
    _connectionStateController.close();
  }
}
