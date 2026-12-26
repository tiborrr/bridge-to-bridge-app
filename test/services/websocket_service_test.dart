import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_to_bridge_app/services/websocket_service.dart';

void main() {
  group('WebsocketService NTP clock sync & payload parsing', () {
    test('computes server clock offset and prefers lowest-RTT pong sample', () {
      final ws = WebsocketService();
      addTearDown(ws.dispose);

      // Sample 1: high RTT (160ms), server ahead by +500ms
      ws.handlePongPayload(
        {'type': 'pong', 'client_ms': 10000, 'server_ms': 10580},
        nowClientMs: 10160,
      );
      expect(ws.clockOffsetMs, closeTo(500.0, 0.1));
      expect(ws.clockUncertaintyMs, closeTo(80.0, 0.1));

      // Sample 2: low RTT (30ms), server ahead by +510ms -> becomes best sample!
      ws.handlePongPayload(
        {'type': 'pong', 'client_ms': 20000, 'server_ms': 20525},
        nowClientMs: 20030,
      );
      expect(ws.clockOffsetMs, closeTo(510.0, 0.1));
      expect(ws.clockUncertaintyMs, closeTo(15.0, 0.1));
      expect(ws.toServerTimeMs(30000), equals(30510));

      // Sample 3: jittery spike (200ms RTT) -> ignored in favor of 30ms sample
      ws.handlePongPayload(
        {'type': 'pong', 'client_ms': 40000, 'server_ms': 40700},
        nowClientMs: 40200,
      );
      expect(ws.clockOffsetMs, closeTo(510.0, 0.1));
      expect(ws.clockUncertaintyMs, closeTo(15.0, 0.1));
    });

    test('parses nullable offset_ms, nullable sync_score, seat_conflicts, and enriched boat_status', () {
      final data = TeamData.fromJson({
        'type': 'team_update',
        'stroke_spm': 30.5,
        'sync_score': null,
        'active_rowers': 1,
        'reference_source': 'median',
        'seat_conflicts': [4],
        'seat_precisions': [
          {'seat': 4, 'side': 'port', 'role': 'rower', 'offset_ms': null, 'spm': 30.5},
        ],
        'boat_status': {
          'speed_kmh': 13.2,
          'race_state': 'racing',
          'elapsed_seconds': 42.5,
          'distance_to_target_m': 810.0,
          'updated_at_ms': 1700000123456,
          'steer_connected': false,
          'sequence': 7,
          'saved_session_id': 'sess-99',
        },
      });

      expect(data.syncScore, isNull);
      expect(data.referenceSource, equals('median'));
      expect(data.seatConflicts, equals([4]));
      expect(data.seatPrecisions.first.offsetMs, isNull);
      expect(data.boatStatus, isNotNull);
      expect(data.boatStatus!.steerConnected, isFalse);
      expect(data.boatStatus!.updatedAtMs, equals(1700000123456));
      expect(data.boatStatus!.sequence, equals(7));
      expect(data.boatStatus!.savedSessionId, equals('sess-99'));
    });
  });
}
