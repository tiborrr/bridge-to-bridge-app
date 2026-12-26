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
  final double offsetMs;
  final double? spm;

  SeatPrecision({
    required this.seat,
    this.side,
    this.role,
    required this.offsetMs,
    this.spm,
  });

  factory SeatPrecision.fromJson(Map<String, dynamic> json) {
    return SeatPrecision(
      seat: int.tryParse(json['seat'].toString()) ?? 0,
      side: json['side']?.toString(),
      role: json['role']?.toString(),
      offsetMs: (json['offset_ms'] as num? ?? 0).toDouble(),
      spm: (json['spm'] as num?)?.toDouble(),
    );
  }
}

class BoatStatus {
  final double? speedKmh;
  final String? raceState;
  final double? elapsedSeconds;
  final double? distanceToTargetMeters;

  const BoatStatus({
    this.speedKmh,
    this.raceState,
    this.elapsedSeconds,
    this.distanceToTargetMeters,
  });

  factory BoatStatus.fromJson(Map<String, dynamic> json) {
    return BoatStatus(
      speedKmh: (json['speed_kmh'] as num?)?.toDouble(),
      raceState: json['race_state']?.toString(),
      elapsedSeconds: (json['elapsed_seconds'] as num?)?.toDouble(),
      distanceToTargetMeters: (json['distance_to_target_m'] as num?)?.toDouble(),
    );
  }
}

class TeamData {
  final double strokeSpm;
  final int syncScore;
  final int activeRowers;
  final List<SeatPrecision> seatPrecisions;
  final BoatStatus? boatStatus;

  TeamData({
    required this.strokeSpm,
    this.syncScore = 0,
    int? activeRowers,
    required this.seatPrecisions,
    this.boatStatus,
  }) : activeRowers = activeRowers ?? seatPrecisions.length;

  factory TeamData.fromJson(Map<String, dynamic> json) {
    final precisionsList = json['seat_precisions'] as List? ?? [];
    final precisions =
        precisionsList.map((e) => SeatPrecision.fromJson(e as Map<String, dynamic>)).toList();
    return TeamData(
      strokeSpm: (json['stroke_spm'] as num? ?? 0).toDouble(),
      syncScore: (json['sync_score'] as num? ?? 0).toInt(),
      activeRowers: (json['active_rowers'] as num?)?.toInt() ?? precisions.length,
      seatPrecisions: precisions,
      boatStatus: json['boat_status'] is Map<String, dynamic>
          ? BoatStatus.fromJson(json['boat_status'] as Map<String, dynamic>)
          : null,
    );
  }
}

class WebsocketService {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _pingTimer;

  String? _activeTeamId;
  String? _staticAuthToken;
  Future<String?> Function()? _tokenProvider;
  int _reconnectAttempts = 0;
  bool _intentionallyDisconnected = false;

  WsConnectionState _connectionState = WsConnectionState.disconnected;
  WsConnectionState get connectionState => _connectionState;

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
    _reconnectTimer?.cancel();
    _openSocket();
  }

  Future<void> _openSocket() async {
    final teamId = _activeTeamId;
    if (teamId == null || _intentionallyDisconnected) return;

    _pingTimer?.cancel();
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
        // Proceed without token or retry if refresh temporarily fails offline.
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
          _setConnectionState(WsConnectionState.connected);
          _startPingKeepalive();
        }
      }).catchError((Object e) {
        debugPrint('Websocket ready error: $e');
        _scheduleReconnect();
      });

      _subscription = _channel!.stream.listen(
        (message) {
          if (_connectionState != WsConnectionState.connected) {
            _reconnectAttempts = 0;
            _setConnectionState(WsConnectionState.connected);
            _startPingKeepalive();
          }
          try {
            final data = jsonDecode(message.toString());
            if (data is Map<String, dynamic> && data['type'] == 'team_update') {
              _teamDataController.add(TeamData.fromJson(data));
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

  void _startPingKeepalive() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 22), (_) {
      if (_connectionState == WsConnectionState.connected) {
        sendTelemetry({
          'type': 'ping',
          'client_ms': DateTime.now().millisecondsSinceEpoch,
        });
      }
    });
  }

  void _scheduleReconnect() {
    _pingTimer?.cancel();
    _pingTimer = null;
    if (_intentionallyDisconnected || _activeTeamId == null) {
      _setConnectionState(WsConnectionState.disconnected);
      return;
    }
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
    _pingTimer?.cancel();
    _pingTimer = null;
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
