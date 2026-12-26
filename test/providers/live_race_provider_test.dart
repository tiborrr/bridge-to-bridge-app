import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:bridge_to_bridge_app/providers/live_race_provider.dart';
import 'package:bridge_to_bridge_app/services/gpx_replay_location_client.dart';
import 'package:bridge_to_bridge_app/utils/gpx_parser.dart';
import 'package:bridge_to_bridge_app/services/location_service.dart';
import 'package:bridge_to_bridge_app/services/data_recording_service.dart';
import 'package:bridge_to_bridge_app/services/user_preferences_service.dart';
import 'package:bridge_to_bridge_app/services/websocket_service.dart';
import 'package:bridge_to_bridge_app/repositories/telemetry_repository.dart';
import 'package:bridge_to_bridge_app/usecases/analyze_telemetry_usecase.dart';
import 'package:bridge_to_bridge_app/utils/catch_rotation_calculator.dart';
import 'package:bridge_to_bridge_app/models/trajectory.dart';
import 'package:bridge_to_bridge_app/models/rowing_models.dart';
import 'package:bridge_to_bridge_app/utils/result.dart';

class MockTelemetryRepository extends Mock implements TelemetryRepository {}

class FakePendingRaceUpload extends Fake implements PendingRaceUpload {}

class FakeActiveRaceSnapshot extends Fake implements ActiveRaceSnapshot {}

class FakeLocationClient implements LocationClient {
  final StreamController<Position> positionController = StreamController<Position>.broadcast();

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.always;

  @override
  Future<Position?> getCurrentPosition({LocationSettings? locationSettings}) async => null;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => positionController.stream;

  @override
  double distanceBetween(double startLat, double startLng, double endLat, double endLng) {
    final dLat = (endLat - startLat) * 111000.0;
    final dLng = (endLng - startLng) * 111000.0 * 0.61;
    return sqrt(dLat * dLat + dLng * dLng);
  }
}

Position createPosition({
  required double lat,
  required double lng,
  double speed = 3.5,
  DateTime? timestamp,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: timestamp ?? DateTime.now(),
    accuracy: 5.0,
    altitude: 10.0,
    altitudeAccuracy: 1.0,
    heading: 180.0,
    headingAccuracy: 1.0,
    speed: speed,
    speedAccuracy: 0.1,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(FakePendingRaceUpload());
    registerFallbackValue(FakeActiveRaceSnapshot());
  });

  group('LiveRaceProvider', () {
    late MockTelemetryRepository mockTelemetryRepo;
    late FakeLocationClient fakeLocationClient;
    late LocationService locationService;
    late DataRecordingService dataRecordingService;
    late AnalyzeTelemetryUseCase analyzeUseCase;
    late Trajectory testTrajectory;
    late Directory tempDir;

    late StreamController<UserAccelerometerEvent> accelController;
    late StreamController<AccelerometerEvent> rawAccelController;
    late StreamController<GyroscopeEvent> gyroController;
    late StreamController<TeamData> teamDataController;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('live_race_test');
      mockTelemetryRepo = MockTelemetryRepository();
      fakeLocationClient = FakeLocationClient();
      locationService = LocationService(locationClient: fakeLocationClient);
      dataRecordingService = DataRecordingService(directoryProvider: () async => tempDir);
      analyzeUseCase = AnalyzeTelemetryUseCase();

      accelController = StreamController<UserAccelerometerEvent>.broadcast(sync: true);
      rawAccelController = StreamController<AccelerometerEvent>.broadcast(sync: true);
      gyroController = StreamController<GyroscopeEvent>.broadcast(sync: true);
      teamDataController = StreamController<TeamData>.broadcast();

      testTrajectory = Trajectory(
        id: 'traj-1',
        name: 'Deventer Race',
        startBridgeName: 'Wilhelminabrug',
        startNorthLat: 52.2500,
        startNorthLng: 6.1500,
        startSouthLat: 52.2500,
        startSouthLng: 6.1700,
        startDirectionBearing: 180.0,
        finishBridgeName: 'Spoorfietsbrug',
        finishNorthLat: 52.2400,
        finishNorthLng: 6.1500,
        finishSouthLat: 52.2400,
        finishSouthLng: 6.1700,
        finishDirectionBearing: 180.0,
      );

      when(() => mockTelemetryRepo.getLiveDashboard()).thenAnswer(
        (_) async => Success(LiveTelemetry(
          speedKmh: 12.5,
          strokeRate: 32,
          heartRate: 155,
          distanceKm: 1.2,
          timeLeadSeconds: 5,
          userProgressPercent: 50,
          opponentProgressPercent: 48,
          opponent: TeamInfo(id: 'opp-1', name: 'Opponent', boatType: 'Sloep'),
        )),
      );
      when(() => mockTelemetryRepo.getTrajectoryBenchmark(
            any(),
            teamId: any(named: 'teamId'),
            boatType: any(named: 'boatType'),
          )).thenAnswer(
        (_) async => const Success(TrajectoryBenchmark(trajectoryId: 'traj-1')),
      );
      when(() => mockTelemetryRepo.connectToTeam(any())).thenReturn(null);
      when(() => mockTelemetryRepo.disconnectTeam()).thenReturn(null);
      when(() => mockTelemetryRepo.sendTelemetry(any())).thenReturn(null);
      when(() => mockTelemetryRepo.teamDataStream).thenAnswer((_) => teamDataController.stream);
      when(() => mockTelemetryRepo.connectionStateStream)
          .thenAnswer((_) => Stream.value(WsConnectionState.connected));
      when(() => mockTelemetryRepo.clockUncertaintyMs).thenReturn(15.0);
      when(() => mockTelemetryRepo.toServerTimeMs(any())).thenReturn(null);
      when(() => mockTelemetryRepo.loadActiveRaceSnapshot()).thenAnswer((_) async => null);
      when(() => mockTelemetryRepo.saveActiveRaceSnapshot(any())).thenAnswer((_) async {});
      when(() => mockTelemetryRepo.clearActiveRaceSnapshot()).thenAnswer((_) async {});
      when(() => mockTelemetryRepo.enqueueFailedUpload(any())).thenAnswer((_) async {});
      when(() => mockTelemetryRepo.removePendingUpload(any())).thenAnswer((_) async {});
      when(() => mockTelemetryRepo.saveCalibration(
            mountMode: any(named: 'mountMode'),
            pitchOffset: any(named: 'pitchOffset'),
            rollOffset: any(named: 'rollOffset'),
            lockedAxis: any(named: 'lockedAxis'),
            lockedPolarity: any(named: 'lockedPolarity'),
          )).thenAnswer((_) async {});
      when(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).thenAnswer((_) async => Success(HistorySession(
        id: 'session-1',
        date: DateTime.now(),
        segmentName: 'Deventer Race',
        timeStr: '02:00',
        averageSpeedKmh: 14.0,
        averageStrokeRate: 30,
      )));
    });

    tearDown(() async {
      await accelController.close();
      await rawAccelController.close();
      await gyroController.close();
      await teamDataController.close();
      fakeLocationClient.positionController.close();
      locationService.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('advances through gate-timed race lifecycle and marks valid for ranking', () async {
      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      final t0 = DateTime.utc(2026, 6, 14, 10, 0, 0);
      // 1. North of start line
      fakeLocationClient.positionController.add(createPosition(lat: 52.25004, lng: 6.1600, timestamp: t0));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.waiting));

      // 2. Cross start line
      fakeLocationClient.positionController.add(
        createPosition(lat: 52.24996, lng: 6.1600, timestamp: t0.add(const Duration(seconds: 2))),
      );
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.racing));
      expect(dataRecordingService.isRecording, isTrue);

      // 3. Approach & cross finish line
      final tFinish = t0.add(const Duration(seconds: 300));
      fakeLocationClient.positionController.add(createPosition(lat: 52.24004, lng: 6.1600, timestamp: tFinish));
      await pumpEventQueue();
      fakeLocationClient.positionController.add(
        createPosition(lat: 52.23996, lng: 6.1600, timestamp: tFinish.add(const Duration(seconds: 2))),
      );
      await pumpEventQueue();

      expect(provider.raceState, equals(RaceState.finished));
      expect(provider.completedSummary?.timingSource, equals('gate'));
      expect(provider.completedSummary?.isValidForRanking, isTrue);
      expect(provider.saveStatus, equals(SessionSaveStatus.saved));

      // Queue-first invariant: enqueued before upload, removed on success
      verify(() => mockTelemetryRepo.enqueueFailedUpload(any())).called(1);
      verify(() => mockTelemetryRepo.removePendingUpload(any())).called(1);
      verify(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: testTrajectory.id,
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: 'gate',
        isValidForRanking: true,
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).called(1);

      provider.dispose();
    });

    test('queue-first save preserves offline backup even when provider disposes mid-upload', () async {
      final uploadCompleter = Completer<Result<HistorySession, Exception>>();
      when(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).thenAnswer((_) => uploadCompleter.future);

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      provider.manualStartRace();
      await pumpEventQueue();
      provider.manualFinishRace();
      await pumpEventQueue();

      // User taps SLUITEN while upload is still hanging -> provider disposes!
      provider.dispose();

      // Upload fails after dispose — offline backup MUST already be queued!
      uploadCompleter.complete(Failure(Exception('Timeout under bridge')));
      await pumpEventQueue();

      verify(() => mockTelemetryRepo.enqueueFailedUpload(any())).called(1);
      verifyNever(() => mockTelemetryRepo.removePendingUpload(any()));
    });

    test('GPX simulation runs never upload to real team history or rankings', () async {
      final replayClient = GpxReplayLocationClient(
        points: [
          const GpxPoint(latitude: 52.25004, longitude: 6.1600),
          const GpxPoint(latitude: 52.24996, longitude: 6.1600),
        ],
      );
      locationService.setLocationClient(replayClient);

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        hapticsEnabled: false,
        enableSimulatedCrew: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      provider.manualStartRace();
      await pumpEventQueue();
      provider.manualFinishRace();
      await pumpEventQueue();

      expect(provider.completedSummary?.timingSource, equals('simulated'));
      expect(provider.completedSummary?.isValidForRanking, isFalse);
      expect(provider.saveStatus, equals(SessionSaveStatus.simulatedOnly));
      verifyNever(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      ));

      provider.dispose();
    });

    test('cancelFalseStart resets Steer without saving and broadcasts race_reset to crew', () async {
      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: true,
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      provider.manualStartRace();
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.racing));

      provider.cancelFalseStart();
      await pumpEventQueue();

      expect(provider.raceState, equals(RaceState.waiting));
      expect(provider.completedSummary, isNull);
      verify(() => mockTelemetryRepo.sendTelemetry(
        any(that: predicate<Map<String, dynamic>>((m) => m['type'] == 'race_reset')),
      )).called(1);

      provider.dispose();
    });

    test('rower handles stale steer disconnect, Run 2 auto-start, and never rewinds timer on replay', () async {
      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        isStroke: false,
        mountMode: 'oar',
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // Run 1 starts via fresh boat_status (runId: 'run-1', sequence 1)
      teamDataController.add(TeamData(
        strokeSpm: 29.0,
        syncScore: 90,
        activeRowers: 4,
        seatPrecisions: [SeatPrecision(seat: 4, side: 'port', role: 'rower', offsetMs: -40)],
        boatStatus: const BoatStatus(
          speedKmh: 12.8,
          raceState: 'racing',
          elapsedSeconds: 60.0,
          distanceToTargetMeters: 950.0,
          updatedAtMs: 1000001,
          steerConnected: true,
          sequence: 1,
          runId: 'run-1',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.racing));
      expect(provider.isSteerConnected, isTrue);

      // Advance local timer to 65s, then replay SAME stale updatedAtMs=1000001 -> must NOT rewind to 60s!
      provider.elapsedDuration = const Duration(seconds: 65);
      teamDataController.add(TeamData(
        strokeSpm: 29.0,
        syncScore: 90,
        activeRowers: 4,
        seatPrecisions: [SeatPrecision(seat: 4, side: 'port', role: 'rower', offsetMs: -35)],
        boatStatus: const BoatStatus(
          speedKmh: 12.8,
          raceState: 'racing',
          elapsedSeconds: 60.0,
          distanceToTargetMeters: 950.0,
          updatedAtMs: 1000001,
          steerConnected: true,
          sequence: 1,
          runId: 'run-1',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.elapsedDuration.inSeconds, equals(65));

      // Bow-first finish: rower finishes 'run-1' BEFORE Steer crosses!
      provider.manualFinishRace();
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.finished));
      expect(provider.saveStatus, equals(SessionSaveStatus.managedBySteer));
      final finishedSummary = provider.completedSummary;
      expect(finishedSummary, isNotNull);

      // Next 1 Hz Steer 'racing' frame for the SAME run_id='run-1' (higher sequence=2)
      // MUST NOT wipe the rower's finished summary or restart Run 1!
      teamDataController.add(TeamData(
        strokeSpm: 29.0,
        syncScore: 90,
        activeRowers: 4,
        seatPrecisions: [SeatPrecision(seat: 4, side: 'port', role: 'rower', offsetMs: -35)],
        boatStatus: const BoatStatus(
          speedKmh: 12.5,
          raceState: 'racing',
          elapsedSeconds: 66.0,
          distanceToTargetMeters: 8.0,
          updatedAtMs: 1000100,
          steerConnected: true,
          sequence: 2,
          runId: 'run-1',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.finished));
      expect(provider.completedSummary, equals(finishedSummary));

      // Steer starts genuinely NEW Run 2 (runId: 'run-2', sequence: 3) while Rower is on summary -> auto-starts Run 2!
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        syncScore: 92,
        activeRowers: 4,
        seatPrecisions: [SeatPrecision(seat: 4, side: 'port', role: 'rower', offsetMs: -20)],
        boatStatus: const BoatStatus(
          speedKmh: 13.0,
          raceState: 'racing',
          elapsedSeconds: 2.0,
          distanceToTargetMeters: 1200.0,
          updatedAtMs: 1000500,
          steerConnected: true,
          sequence: 3,
          runId: 'run-2',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.racing));
      expect(provider.completedSummary, isNull);

      provider.dispose();
    });

    test('resumeRecoveredRace preserves elapsed time, splits, and clientSessionId across async stream', () async {
      final recoveredStart = DateTime.now().toUtc().subtract(const Duration(seconds: 180));
      when(() => mockTelemetryRepo.loadActiveRaceSnapshot()).thenAnswer(
        (_) async => ActiveRaceSnapshot(
          clientSessionId: 'recovered-run-42',
          teamId: 'team-1',
          trajectoryId: testTrajectory.id,
          role: 'stuur',
          startTimeUtc: recoveredStart,
          timingSource: 'gate',
          splits: const [
            RaceSplit(distanceMeters: 500, elapsedSeconds: 135.0, speedKmh: 13.3),
          ],
        ),
      );

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: true,
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      expect(provider.recoverableRaceSnapshot, isNotNull);
      provider.resumeRecoveredRace();
      await pumpEventQueue();

      // Async _onRaceStarted MUST NOT wipe the recovered elapsed time or splits!
      expect(provider.raceState, equals(RaceState.racing));
      expect(provider.elapsedDuration.inSeconds, greaterThanOrEqualTo(175));
      expect(provider.currentSplits.length, equals(1));
      expect(provider.currentSplits.first.distanceMeters, equals(500));

      provider.manualFinishRace();
      await pumpEventQueue();

      expect(provider.completedSummary?.clientSessionId, equals('recovered-run-42'));
      expect(provider.completedSummary?.totalSeconds, greaterThanOrEqualTo(175));
      expect(provider.completedSummary?.splits.length, equals(1));

      provider.dispose();
    });

    test('rower shares Steer run_id and startedByGate when Steer drops mid-race', () async {
      String? savedClientId;
      when(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).thenAnswer((inv) async {
        savedClientId = inv.namedArguments[#clientSessionId] as String?;
        return Success(
          HistorySession(
            id: 'sess-fallback',
            date: DateTime.now(),
            segmentName: testTrajectory.name,
            timeStr: '4:00.0',
            averageSpeedKmh: 13.0,
            averageStrokeRate: 30,
          ),
        );
      });

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        isStroke: false,
        mountMode: 'hull',
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // Steer starts boat-wide run 'boat-run-77'
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          speedKmh: 13.0,
          raceState: 'racing',
          elapsedSeconds: 10.0,
          updatedAtMs: 2000001,
          steerConnected: true,
          sequence: 1,
          runId: 'boat-run-77',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();

      // Steer phone dies -> server broadcasts steerConnected: false
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          speedKmh: 13.0,
          raceState: 'racing',
          elapsedSeconds: 10.0,
          updatedAtMs: 2000002,
          steerConnected: false,
          sequence: 2,
          runId: 'boat-run-77',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.isSteerConnected, isFalse);

      // Rower finishes -> uploads fallback using Steer's shared run_id so all phones dedupe!
      provider.manualFinishRace();
      await pumpEventQueue();
      expect(savedClientId, equals('boat-run-77'));
      expect(provider.saveStatus, equals(SessionSaveStatus.saved));

      provider.dispose();
    });

    test('calibration rejects single sample, rejects noisy boat, never locks axis on idle noise, and succeeds when still', () async {
      DateTime fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 0);
      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'oar',
        hapticsEnabled: false,
        clock: () => fakeNow,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // Single sample MUST fail stillness duration check!
      rawAccelController.add(AccelerometerEvent(0.0, 1.5, 9.7, fakeNow));
      await pumpEventQueue();
      expect(provider.calibrateWithFeedback().success, isFalse);

      // Feed 3s of gentle idle noise on linear accel + run analyzeData -> MUST NOT lock axis!
      for (int i = 0; i < 150; i++) {
        fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 0).add(Duration(milliseconds: i * 20));
        accelController.add(UserAccelerometerEvent(
          0.08 * sin(i * 0.7),
          0.05 * cos(i * 0.4),
          0.04 * sin(i * 1.1),
          fakeNow,
        ));
      }
      await pumpEventQueue();
      provider.analyzeData();

      // Feed wildly moving samples -> must fail honestly
      for (int i = 0; i < 30; i++) {
        fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 3).add(Duration(milliseconds: i * 50));
        rawAccelController.add(AccelerometerEvent(
          i.isEven ? 3.5 : -3.5,
          1.0,
          9.8,
          fakeNow,
        ));
      }
      await pumpEventQueue();
      final noisy = provider.calibrateWithFeedback();
      expect(noisy.success, isFalse);

      // Feed steady still samples over 2.5s -> must succeed AND save lockedAxis: null (no noise lock!)
      for (int i = 0; i < 65; i++) {
        fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 6).add(Duration(milliseconds: i * 40));
        rawAccelController.add(AccelerometerEvent(
          0.0,
          1.5,
          9.7,
          fakeNow,
        ));
      }
      await pumpEventQueue();
      final still = provider.calibrateWithFeedback();
      expect(still.success, isTrue);
      expect(provider.isCalibrated, isTrue);
      verify(() => mockTelemetryRepo.saveCalibration(
        mountMode: 'oar',
        pitchOffset: any(named: 'pitchOffset'),
        rollOffset: any(named: 'rollOffset'),
        lockedAxis: null,
        lockedPolarity: null,
      )).called(1);

      provider.dispose();
    });

    test('time-based sensor buffer handles 400 Hz Android stream and re-anchors 32s iOS sleep clock drift', () async {
      DateTime fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 0);
      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        hapticsEnabled: false,
        clock: () => fakeNow,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // Feed 6.0s at 400 Hz (2400 samples — would have been truncated to 1.8s by old 750-sample cap!)
      // Simulate iOS systemUptime drifting 32 seconds behind wall clock: hardware timestamps lag by 32s,
      // yet _resolveSensorTimestampMs re-anchors cleanly so SPM & catch timestamps remain accurate!
      final start = DateTime.utc(2026, 6, 14, 10, 0, 0);
      const periodSec = 2.5; // 24 SPM
      for (int i = 0; i < 2400; i++) {
        final tSec = i / 400.0;
        fakeNow = start.add(Duration(microseconds: (tSec * 1e6).round()));
        final driftedHwTs = fakeNow.subtract(const Duration(seconds: 32));
        final surge = 2.2 * sin(2 * pi * tSec / periodSec) + 0.4 * sin(4 * pi * tSec / periodSec);
        accelController.add(UserAccelerometerEvent(0.0, surge, 0.0, driftedHwTs));
      }
      await pumpEventQueue();

      provider.analyzeData();
      expect(provider.currentMetrics?.spm, isNotNull);
      expect(provider.currentMetrics!.spm!, closeTo(24.0, 1.5));

      provider.dispose();
    });

    test('two consecutive rower runs without a Steer get distinct clientSessionIds and never overwrite Run 1', () async {
      final uploadedIds = <String>[];
      when(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).thenAnswer((inv) async {
        final cid = inv.namedArguments[#clientSessionId] as String? ?? '';
        uploadedIds.add(cid);
        return Success(
          HistorySession(
            id: 'sess-${uploadedIds.length}',
            date: DateTime.now(),
            segmentName: testTrajectory.name,
            timeStr: '4:00.0',
            averageSpeedKmh: 13.0,
            averageStrokeRate: 30,
          ),
        );
      });

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'hull',
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // Run 1 without Steer
      provider.manualStartRace();
      await pumpEventQueue();
      provider.manualFinishRace();
      await pumpEventQueue();
      expect(uploadedIds.length, equals(1));

      // Tap NIEUWE RUN -> Run 2 without Steer MUST mint a distinct clientSessionId!
      provider.resetRace();
      await pumpEventQueue();
      provider.manualStartRace();
      await pumpEventQueue();
      provider.manualFinishRace();
      await pumpEventQueue();

      expect(uploadedIds.length, equals(2));
      expect(uploadedIds[0], isNot(equals(uploadedIds[1])));

      provider.dispose();
    });

    test('NIEUWE RUN before Steer finishes does not restart Run 1, persistent cancelled_run_id cancels missed reset, and Steer disconnect auto-rescues managedBySteer', () async {
      final rescuedIds = <String>[];
      when(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).thenAnswer((inv) async {
        rescuedIds.add(inv.namedArguments[#clientSessionId] as String? ?? '');
        return Success(
          HistorySession(
            id: 'sess-rescued',
            date: DateTime.now(),
            segmentName: testTrajectory.name,
            timeStr: '4:00.0',
            averageSpeedKmh: 13.0,
            averageStrokeRate: 30,
          ),
        );
      });

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'hull',
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // 1. Steer starts run-A
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'racing',
          elapsedSeconds: 30.0,
          updatedAtMs: 5000001,
          steerConnected: true,
          sequence: 1,
          runId: 'run-A',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.racing));

      // Rower crosses finish first (Steer still connected -> managedBySteer)
      provider.manualFinishRace();
      await pumpEventQueue();
      expect(provider.saveStatus, equals(SessionSaveStatus.managedBySteer));
      expect(rescuedIds, isEmpty);

      // Steer phone dies right after rower finished (before Steer saved!) -> auto-rescues under 'run-A'!
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'racing',
          elapsedSeconds: 32.0,
          updatedAtMs: 5000002,
          steerConnected: false,
          sequence: 2,
          runId: 'run-A',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(rescuedIds, equals(['run-A']));
      expect(provider.saveStatus, equals(SessionSaveStatus.saved));

      // 2. Rower taps NIEUWE RUN while Steer is still finishing run-A -> MUST NOT restart run-A!
      provider.resetRace();
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.waiting));
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'racing',
          elapsedSeconds: 35.0,
          updatedAtMs: 5000003,
          steerConnected: true,
          sequence: 3,
          runId: 'run-A',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.waiting));

      // 3. Steer starts run-B, then rower misses is_reset=true, receives later waiting frame with cancelled_run_id='run-B'
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'racing',
          elapsedSeconds: 5.0,
          updatedAtMs: 5000010,
          steerConnected: true,
          sequence: 4,
          runId: 'run-B',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.racing));

      // Persistent cancelled_run_id on a regular waiting frame (isReset: false!) cancels run-B cleanly!
      teamDataController.add(TeamData(
        strokeSpm: 0.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'waiting',
          elapsedSeconds: 0.0,
          updatedAtMs: 5000020,
          steerConnected: true,
          sequence: 8,
          isReset: false,
          cancelledRunId: 'run-B',
          resetSequence: 1,
        ),
      ));
      await pumpEventQueue();
      expect(provider.raceState, equals(RaceState.waiting));
      expect(provider.completedSummary, isNull);

      provider.dispose();
    });

    test('rolling min-latency clock anchoring recovers from initial 250ms delayed event without permanent catch bias', () async {
      DateTime fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 0);
      int? sentCatchLocalMs;
      when(() => mockTelemetryRepo.sendTelemetry(any())).thenAnswer((inv) {
        final payload = inv.positionalArguments.first as Map<String, dynamic>;
        if (payload['pick_in_time_ms'] != null) {
          sentCatchLocalMs = payload['pick_in_time_ms'] as int;
        }
      });

      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'oar',
        hapticsEnabled: false,
        initialLockedAxis: const LockedAxisCalibration(axis: 1, polarity: 1.0),
        clock: () => fakeNow,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      // Simulate iOS 32s sleep drift + first 5 events delivered 250ms late, then normal 0ms delivery!
      final start = DateTime.utc(2026, 6, 14, 10, 0, 0);
      const periodSec = 2.0; // 30 SPM -> catch spikes at phase = 0.500s (i.e. t = 0.5, 2.5, 4.5, 6.5)
      for (int i = 0; i < 350; i++) {
        final tSec = i * 0.02; // 50 Hz over 7.0s
        final trueEventTime = start.add(Duration(milliseconds: (tSec * 1000).round()));
        final deliveryDelayMs = i < 5 ? 250 : 0;
        fakeNow = trueEventTime.add(Duration(milliseconds: deliveryDelayMs));
        final driftedHwTs = trueEventTime.subtract(const Duration(seconds: 32));
        final phase = tSec % periodSec;
        final spike = (phase - 0.5).abs() < 0.12 ? 3.5 * (1.0 - (phase - 0.5).abs() / 0.12) : 0.0;
        accelController.add(UserAccelerometerEvent(0.0, spike, 0.0, driftedHwTs));
        rawAccelController.add(AccelerometerEvent(0.0, spike, 9.81, driftedHwTs));
        gyroController.add(GyroscopeEvent(0.1, 0.0, 0.0, driftedHwTs));
      }
      await pumpEventQueue();

      provider.analyzeData();
      expect(sentCatchLocalMs, isNotNull);
      // True last catch was at t = 6.500s (start + 6500ms); must NOT have permanent +250ms bias!
      final expectedMs = start.add(const Duration(milliseconds: 6500)).millisecondsSinceEpoch;
      expect((sentCatchLocalMs! - expectedMs).abs(), lessThanOrEqualTo(50));

      provider.dispose();
    });

    test('periodic 0.9 m/s^2 dock rocking never locks axis while waiting at dock', () async {
      DateTime fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 0);
      final provider = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'oar',
        hapticsEnabled: false,
        clock: () => fakeNow,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      final start = DateTime.utc(2026, 6, 14, 10, 0, 0);
      for (int sec = 0; sec < 12; sec++) {
        for (int j = 0; j < 50; j++) {
          final tSec = sec + j * 0.02;
          fakeNow = start.add(Duration(milliseconds: (tSec * 1000).round()));
          final rock = 0.9 * sin(2 * pi * tSec / 2.0);
          accelController.add(UserAccelerometerEvent(0.0, rock, 0.0, fakeNow));
        }
        provider.analyzeData();
      }
      verifyNever(() => mockTelemetryRepo.saveCalibration(
        mountMode: any(named: 'mountMode'),
        pitchOffset: any(named: 'pitchOffset'),
        rollOffset: any(named: 'rollOffset'),
        lockedAxis: any(named: 'lockedAxis'),
        lockedPolarity: any(named: 'lockedPolarity'),
      ));

      provider.dispose();
    });

    test('Run 2 uploads under its own ID even when server replays Run 1 saved_session_id (Steer disconnected OR left on Run 1 summary)', () async {
      final uploadedIds = <String>[];
      when(() => mockTelemetryRepo.saveRaceSession(
        teamId: any(named: 'teamId'),
        trajectoryId: any(named: 'trajectoryId'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        totalTimeSeconds: any(named: 'totalTimeSeconds'),
        averageSpeedKmh: any(named: 'averageSpeedKmh'),
        averageStrokeRate: any(named: 'averageStrokeRate'),
        syncScore: any(named: 'syncScore'),
        windConditions: any(named: 'windConditions'),
        weatherConditions: any(named: 'weatherConditions'),
        notes: any(named: 'notes'),
        clientSessionId: any(named: 'clientSessionId'),
        timingSource: any(named: 'timingSource'),
        isValidForRanking: any(named: 'isValidForRanking'),
        splits: any(named: 'splits'),
        personalSyncPct: any(named: 'personalSyncPct'),
        personalAvgOffsetMs: any(named: 'personalAvgOffsetMs'),
      )).thenAnswer((inv) async {
        final cid = inv.namedArguments[#clientSessionId] as String? ?? '';
        uploadedIds.add(cid);
        return Success(
          HistorySession(
            id: 'sess-${uploadedIds.length}',
            date: DateTime.now(),
            segmentName: testTrajectory.name,
            timeStr: '4:00.0',
            averageSpeedKmh: 13.0,
            averageStrokeRate: 30,
          ),
        );
      });

      // Case A: Steer saves Run 1, then disconnects; server keeps replaying Run 1 saved_session_id during Run 2
      final providerA = LiveRaceProvider(
        mockTelemetryRepo,
        locationService,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'hull',
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'racing',
          elapsedSeconds: 20.0,
          updatedAtMs: 7000001,
          steerConnected: true,
          sequence: 1,
          runId: 'run-1',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();

      // Steer finishes & saves Run 1
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'finished',
          elapsedSeconds: 260.0,
          updatedAtMs: 7000100,
          steerConnected: true,
          sequence: 2,
          runId: 'run-1',
          savedSessionId: 'server-run1-id',
          startedByGate: true,
        ),
      ));
      await pumpEventQueue();
      expect(providerA.saveStatus, equals(SessionSaveStatus.managedBySteer));
      expect(uploadedIds, isEmpty);

      // Rower resets and starts Run 2 while Steer has disconnected, server keeps replaying Run 1's saved_session_id!
      providerA.resetRace();
      await pumpEventQueue();
      providerA.manualStartRace();
      await pumpEventQueue();
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'finished',
          elapsedSeconds: 260.0,
          updatedAtMs: 7000100,
          steerConnected: false,
          sequence: 3,
          runId: 'run-1',
          savedSessionId: 'server-run1-id',
        ),
      ));
      await pumpEventQueue();

      providerA.manualFinishRace();
      await pumpEventQueue();
      expect(providerA.saveStatus, equals(SessionSaveStatus.saved));
      expect(uploadedIds.length, equals(1));
      expect(uploadedIds.first, isNot(equals('run-1')));
      providerA.dispose();

      // Case B: Steer stays connected on Run 1 summary while rower runs Run 2!
      final locationServiceB = LocationService(locationClient: fakeLocationClient);
      final providerB = LiveRaceProvider(
        mockTelemetryRepo,
        locationServiceB,
        analyzeUseCase,
        dataRecordingService,
        testTrajectory,
        isSteer: false,
        seatNumber: 4,
        side: 'port',
        mountMode: 'hull',
        hapticsEnabled: false,
        accelerometerStream: accelController.stream,
        rawAccelerometerStream: rawAccelController.stream,
        gyroscopeStream: gyroController.stream,
        analysisInterval: null,
      );
      await pumpEventQueue();

      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'finished',
          elapsedSeconds: 260.0,
          updatedAtMs: 7000200,
          steerConnected: true,
          sequence: 4,
          runId: 'run-1',
          savedSessionId: 'server-run1-id',
        ),
      ));
      await pumpEventQueue();

      providerB.manualStartRace();
      await pumpEventQueue();
      teamDataController.add(TeamData(
        strokeSpm: 30.0,
        activeRowers: 4,
        seatPrecisions: const [],
        boatStatus: const BoatStatus(
          raceState: 'finished',
          elapsedSeconds: 260.0,
          updatedAtMs: 7000300,
          steerConnected: true,
          sequence: 5,
          runId: 'run-1',
          savedSessionId: 'server-run1-id',
        ),
      ));
      await pumpEventQueue();

      providerB.manualFinishRace();
      await pumpEventQueue();
      expect(providerB.saveStatus, equals(SessionSaveStatus.saved));
      expect(uploadedIds.length, equals(2));
      expect(uploadedIds.last, isNot(equals('run-1')));
      providerB.dispose();
      locationServiceB.dispose();
    });
  });
}
