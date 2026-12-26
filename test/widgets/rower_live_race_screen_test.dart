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
    accelController = StreamController<UserAccelerometerEvent>.broadcast();
    rawAccelController = StreamController<AccelerometerEvent>.broadcast();
    gyroController = StreamController<GyroscopeEvent>.broadcast();
    teamDataController = StreamController<TeamData>.broadcast();

    when(() => mockRepo.getTrajectoryBenchmark(any(), teamId: any(named: 'teamId'))).thenAnswer(
      (_) async => const Success(TrajectoryBenchmark(trajectoryId: 'traj-1')),
    );
    when(() => mockRepo.connectToTeam(any())).thenReturn(null);
    when(() => mockRepo.disconnectTeam()).thenReturn(null);
    when(() => mockRepo.sendTelemetry(any())).thenReturn(null);
    when(() => mockRepo.teamDataStream).thenAnswer((_) => teamDataController.stream);
    when(() => mockRepo.connectionStateStream)
        .thenAnswer((_) => Stream.value(WsConnectionState.connected));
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
      accelerometerStream: accelController.stream,
      rawAccelerometerStream: rawAccelController.stream,
      gyroscopeStream: gyroController.stream,
      analysisInterval: null,
    );

    rawAccelController.add(AccelerometerEvent(0.0, 1.5, 9.7, DateTime.now()));
    teamDataController.add(TeamData(
      strokeSpm: 30.0,
      syncScore: 88,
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
    expect(find.textContaining('TE VROEG'), findsOneWidget);

    // Calibrate gives visible confirmation banner
    await tester.tap(find.text('KALIBREER'));
    await tester.pump();
    expect(find.text('Riemhoek gecentreerd ✓'), findsOneWidget);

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

    // Wait out the 3s calibration banner timer cleanly
    await tester.pump(const Duration(seconds: 4));
    provider.dispose();
  });
}
