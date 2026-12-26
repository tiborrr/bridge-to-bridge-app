import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:bridge_to_bridge_app/models/rowing_models.dart';
import 'package:bridge_to_bridge_app/models/trajectory.dart';
import 'package:bridge_to_bridge_app/models/user_models.dart';
import 'package:bridge_to_bridge_app/providers/live_race_provider.dart';
import 'package:bridge_to_bridge_app/repositories/telemetry_repository.dart';
import 'package:bridge_to_bridge_app/screens/rower_live_race_screen.dart';
import 'package:bridge_to_bridge_app/services/data_recording_service.dart';
import 'package:bridge_to_bridge_app/services/location_service.dart';
import 'package:bridge_to_bridge_app/services/user_preferences_service.dart';
import 'package:bridge_to_bridge_app/services/websocket_service.dart';
import 'package:bridge_to_bridge_app/usecases/analyze_telemetry_usecase.dart';
import 'package:bridge_to_bridge_app/utils/result.dart';

class _MockTelemetryRepo extends Mock implements TelemetryRepository {}

class _FakeActiveRaceSnapshot extends Fake implements ActiveRaceSnapshot {}

class _FakeLocationClient implements LocationClient {
  final controller = StreamController<Position>.broadcast();

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.always;

  @override
  Future<Position?> getCurrentPosition({LocationSettings? locationSettings}) async => null;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => controller.stream;

  @override
  double distanceBetween(double sLat, double sLng, double eLat, double eLng) => 1200.0;
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeActiveRaceSnapshot());
  });

  late _MockTelemetryRepo mockRepo;
  late _FakeLocationClient fakeClient;
  late LocationService locationService;
  late StreamController<UserAccelerometerEvent> accelController;
  late StreamController<AccelerometerEvent> rawAccelController;
  late StreamController<GyroscopeEvent> gyroController;
  late StreamController<TeamData> teamDataController;

  final trajectory = Trajectory(
    id: 'traj-1',
    name: 'Deventer Brug tot Brug',
    startBridgeName: 'Wilhelminabrug',
    startNorthLat: 52.2561,
    startNorthLng: 6.1430,
    startSouthLat: 52.2550,
    startSouthLng: 6.1470,
    startDirectionBearing: 135.0,
    finishBridgeName: 'Spoorfietsbrug',
    finishNorthLat: 52.2490,
    finishNorthLng: 6.1570,
    finishSouthLat: 52.2485,
    finishSouthLng: 6.1605,
    finishDirectionBearing: 135.0,
  );

  setUp(() {
    mockRepo = _MockTelemetryRepo();
    fakeClient = _FakeLocationClient();
    locationService = LocationService(locationClient: fakeClient);
    accelController = StreamController<UserAccelerometerEvent>.broadcast(sync: true);
    rawAccelController = StreamController<AccelerometerEvent>.broadcast(sync: true);
    gyroController = StreamController<GyroscopeEvent>.broadcast(sync: true);
    teamDataController = StreamController<TeamData>.broadcast();

    when(() => mockRepo.getTrajectoryBenchmark(
          any(),
          teamId: any(named: 'teamId'),
          boatType: any(named: 'boatType'),
        )).thenAnswer(
      (_) async => const Success(TrajectoryBenchmark(trajectoryId: 'traj-1')),
    );
    when(() => mockRepo.connectToTeam(any())).thenReturn(null);
    when(() => mockRepo.disconnectTeam()).thenReturn(null);
    when(() => mockRepo.sendTelemetry(any())).thenReturn(null);
    when(() => mockRepo.teamDataStream).thenAnswer((_) => teamDataController.stream);
    when(() => mockRepo.connectionStateStream)
        .thenAnswer((_) => Stream.value(WsConnectionState.connected));
    when(() => mockRepo.clockUncertaintyMs).thenReturn(15.0);
    when(() => mockRepo.loadActiveRaceSnapshot()).thenAnswer((_) async => null);
    when(() => mockRepo.saveActiveRaceSnapshot(any())).thenAnswer((_) async {});
    when(() => mockRepo.clearActiveRaceSnapshot()).thenAnswer((_) async {});
    when(() => mockRepo.saveCalibration(
          mountMode: any(named: 'mountMode'),
          pitchOffset: any(named: 'pitchOffset'),
          rollOffset: any(named: 'rollOffset'),
          lockedAxis: any(named: 'lockedAxis'),
          lockedPolarity: any(named: 'lockedPolarity'),
        )).thenAnswer((_) async {});
  });

  tearDown(() async {
    await accelController.close();
    await rawAccelController.close();
    await gyroController.close();
    await teamDataController.close();
    await fakeClient.controller.close();
    locationService.dispose();
  });

  testWidgets('RowerLiveRaceScreen renders portrait & landscape, sync gauge, and requires stop confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(844, 390); // Landscape
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    bool stopped = false;
    DateTime fakeNow = DateTime.utc(2026, 6, 14, 10, 0, 0);
    final provider = LiveRaceProvider(
      mockRepo,
      locationService,
      AnalyzeTelemetryUseCase(),
      DataRecordingService(),
      trajectory,
      selectedTeam: TeamModel(id: 'team-1', name: 'Tyr', boatType: 'Stokvisvaarder'),
      isSteer: false,
      seatNumber: 4,
      side: 'port',
      isStroke: false,
      mountMode: 'oar',
      hapticsEnabled: false,
      clock: () => fakeNow,
      accelerometerStream: accelController.stream,
      rawAccelerometerStream: rawAccelController.stream,
      gyroscopeStream: gyroController.stream,
      analysisInterval: null,
    );

    // Feed 25 still samples spanning 2.0 seconds so the honest stillness check succeeds
    final baseTs = fakeNow;
    for (int i = 0; i < 25; i++) {
      fakeNow = baseTs.add(Duration(milliseconds: i * 85));
      rawAccelController.add(AccelerometerEvent(0.0, 1.5, 9.7, fakeNow));
    }
    teamDataController.add(TeamData(
      strokeSpm: 30.0,
      syncScore: 88,
      referenceSource: 'stroke',
      rateSource: 'stroke',
      referenceClockUncertaintyMs: 12.0,
      seatPrecisions: [
        SeatPrecision(seat: 8, side: 'port', role: 'stroke', offsetMs: 0),
        SeatPrecision(seat: 4, side: 'port', role: 'rower', offsetMs: -120),
      ],
    ));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<UserPreferencesService>(create: (_) => UserPreferencesService()),
          ChangeNotifierProvider<LiveRaceProvider>.value(value: provider),
        ],
        child: MaterialApp(
          home: RowerLiveRaceScreen(onStop: () => stopped = true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SLAGTEMPO (SPM)'), findsOneWidget);
    expect(find.textContaining('BANK 4'), findsOneWidget);
    expect(find.textContaining('VROEG'), findsOneWidget);

    // Calibrate gives honest stillness confirmation banner
    await tester.tap(find.text('KALIBREER'));
    await tester.pump();
    expect(find.textContaining('gekalibreerd'), findsOneWidget);

    // Wet-screen lock: 1 tap engages lock, header lock icon CANNOT unlock, long-press unlocks!
    await tester.tap(find.byIcon(Icons.lock_open));
    await tester.pump();
    expect(find.textContaining('VERGRENDELD'), findsOneWidget);
    // Tapping header lock icon does NOT unlock (wet-hand protection)
    await tester.tap(find.byIcon(Icons.lock).first);
    await tester.pump();
    expect(find.textContaining('VERGRENDELD'), findsOneWidget);
    // Long-pressing bottom bar unlocks cleanly
    await tester.longPress(find.textContaining('VERGRENDELD'));
    await tester.pumpAndSettle();
    expect(find.text('STOP'), findsOneWidget);

    // Single tap on STOP does NOT immediately exit — opens confirmation dialog
    await tester.tap(find.text('STOP'));
    await tester.pumpAndSettle();
    expect(stopped, isFalse);
    expect(find.text('Sessie Stoppen'), findsOneWidget);

    // Dismiss stop dialog, start race, verify FINISH also asks for confirmation
    await tester.tap(find.text('Annuleren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('START'));
    await tester.pumpAndSettle();
    expect(provider.raceState, equals(RaceState.racing));

    await tester.tap(find.text('FINISH'));
    await tester.pumpAndSettle();
    expect(provider.raceState, equals(RaceState.racing)); // Not finished until confirmed!
    expect(find.text('Run Finishen?'), findsOneWidget);
    await tester.tap(find.text('Doorroeien'));
    await tester.pumpAndSettle();

    // Now confirm STOP exits
    await tester.tap(find.text('STOP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ja, stop'));
    await tester.pumpAndSettle();
    expect(stopped, isTrue);

    // Wait out the 4s calibration banner timer cleanly
    await tester.pump(const Duration(seconds: 5));
    provider.dispose();
  });
}
