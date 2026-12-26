import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:bridge_to_bridge_app/services/location_service.dart';
import 'package:bridge_to_bridge_app/models/trajectory.dart';

class FakeLocationClient implements LocationClient {
  bool serviceEnabled = true;
  LocationPermission permission = LocationPermission.always;
  Position? currentPosition;
  final StreamController<Position> positionController = StreamController<Position>.broadcast();

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async => permission;

  @override
  Future<Position?> getCurrentPosition({LocationSettings? locationSettings}) async => currentPosition;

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
  required double latitude,
  required double longitude,
  double speed = 3.5,
  double accuracy = 5.0,
  DateTime? timestamp,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: timestamp ?? DateTime.now(),
    accuracy: accuracy,
    altitude: 10.0,
    altitudeAccuracy: 1.0,
    heading: 180.0,
    headingAccuracy: 1.0,
    speed: speed,
    speedAccuracy: 0.1,
  );
}

void main() {
  group('LocationService', () {
    late FakeLocationClient fakeClient;
    late LocationService locationService;
    late Trajectory testTrajectory;

    setUp(() {
      fakeClient = FakeLocationClient();
      locationService = LocationService(locationClient: fakeClient);

      testTrajectory = Trajectory(
        id: 'traj-1',
        name: 'Brug tot Brug',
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
    });

    tearDown(() {
      locationService.dispose();
      fakeClient.positionController.close();
    });

    test('fetchCurrentLocation updates currentLocation when permission is granted', () async {
      fakeClient.currentPosition = createPosition(latitude: 52.2550, longitude: 6.1600);

      await locationService.fetchCurrentLocation();

      expect(locationService.currentLocation, isNotNull);
      expect(locationService.currentLocation!.latitude, equals(52.2550));
      expect(locationService.currentLocation!.longitude, equals(6.1600));
    });

    test('fetchCurrentLocation does nothing when service is disabled', () async {
      fakeClient.serviceEnabled = false;
      fakeClient.currentPosition = createPosition(latitude: 52.2550, longitude: 6.1600);

      await locationService.fetchCurrentLocation();

      expect(locationService.currentLocation, isNull);
    });

    test('simulates entire race with interpolated gate crossing timestamps', () async {
      final states = <RaceState>[];
      final distances = <double?>[];

      locationService.raceStateStream.listen(states.add);
      locationService.distanceToTargetStream.listen(distances.add);

      await locationService.startTracking([testTrajectory]);
      expect(locationService.currentState, equals(RaceState.waiting));

      final t0 = DateTime.utc(2026, 6, 14, 10, 0, 0);

      // 1. Approach start line (52.25004 is ~4.4m north of 52.25000)
      fakeClient.positionController.add(createPosition(
        latitude: 52.25004,
        longitude: 6.1600,
        speed: 4.0,
        timestamp: t0,
      ));
      await pumpEventQueue();
      expect(locationService.currentState, equals(RaceState.waiting));

      // 2. Cross start line 2 seconds later (52.24996 is ~4.4m south -> midpoint u = 0.5 -> t0 + 1.0s)
      fakeClient.positionController.add(createPosition(
        latitude: 52.24996,
        longitude: 6.1600,
        speed: 4.4,
        timestamp: t0.add(const Duration(seconds: 2)),
      ));
      await pumpEventQueue();

      expect(locationService.currentState, equals(RaceState.racing));
      expect(locationService.lastTransitionWasGateTriggered, isTrue);
      expect(
        locationService.lastGateCrossingTimestamp!.difference(t0).inMilliseconds,
        closeTo(1000, 30),
      );

      // 3. Approach finish line
      final t2 = t0.add(const Duration(seconds: 10));
      fakeClient.positionController.add(createPosition(
        latitude: 52.24002,
        longitude: 6.1600,
        speed: 4.0,
        timestamp: t2,
      ));
      await pumpEventQueue();

      // 4. Cross finish line with speed = -1.0 (Android/iOS sometimes emits -1 when speed unknown)
      // Implied segment speed (~4.4 m/s) still triggers the crossing cleanly!
      fakeClient.positionController.add(createPosition(
        latitude: 52.23994,
        longitude: 6.1600,
        speed: -1.0,
        timestamp: t2.add(const Duration(seconds: 2)),
      ));
      await pumpEventQueue();

      expect(locationService.currentState, equals(RaceState.finished));
      expect(locationService.lastTransitionWasGateTriggered, isTrue);
      // 0.00002 / 0.00008 = 0.25 -> t2 + 500ms
      expect(
        locationService.lastGateCrossingTimestamp!.difference(t2).inMilliseconds,
        closeTo(500, 30),
      );
    });

    test('rejects poor-accuracy and teleport fixes without false start', () async {
      await locationService.startTracking([testTrajectory]);
      final t0 = DateTime.utc(2026, 6, 14, 10, 0, 0);

      fakeClient.positionController.add(createPosition(
        latitude: 52.25005,
        longitude: 6.1600,
        accuracy: 5.0,
        timestamp: t0,
      ));
      await pumpEventQueue();

      // Poor accuracy fix across start line -> ignored!
      fakeClient.positionController.add(createPosition(
        latitude: 52.24990,
        longitude: 6.1600,
        accuracy: 45.0,
        timestamp: t0.add(const Duration(seconds: 1)),
      ));
      await pumpEventQueue();
      expect(locationService.currentState, equals(RaceState.waiting));

      // Impossible 1km teleport in 1 second -> ignored!
      fakeClient.positionController.add(createPosition(
        latitude: 52.24100,
        longitude: 6.1600,
        accuracy: 5.0,
        timestamp: t0.add(const Duration(seconds: 2)),
      ));
      await pumpEventQueue();
      expect(locationService.currentState, equals(RaceState.waiting));
    });

    test('lying stationary >10s near start bridge then crossing still triggers start gate', () async {
      await locationService.startTracking([testTrajectory]);
      final t0 = DateTime.utc(2026, 6, 14, 10, 0, 0);

      // Boat waits stationary just before the start line for 20 seconds (1 Hz tiny jitter < 1m)
      for (int s = 0; s <= 20; s++) {
        fakeClient.positionController.add(createPosition(
          latitude: 52.25003,
          longitude: 6.1600,
          speed: 0.0,
          accuracy: 4.0,
          timestamp: t0.add(Duration(seconds: s)),
        ));
        await pumpEventQueue();
      }
      expect(locationService.currentState, equals(RaceState.waiting));

      // Boat accelerates cleanly across start line at t = 21s
      fakeClient.positionController.add(createPosition(
        latitude: 52.24995,
        longitude: 6.1600,
        speed: 3.5,
        accuracy: 4.0,
        timestamp: t0.add(const Duration(seconds: 21)),
      ));
      await pumpEventQueue();
      expect(locationService.currentState, equals(RaceState.racing));
      expect(locationService.lastTransitionWasGateTriggered, isTrue);
    });

    test('stopTracking cancels tracking and resets state', () async {
      await locationService.startTracking([testTrajectory]);
      locationService.stopTracking();

      expect(locationService.currentState, equals(RaceState.waiting));
      expect(locationService.currentTrajectory, isNull);
      expect(locationService.currentLocation, isNull);
    });

    test('platform GPS settings match AndroidManifest WAKE_LOCK/foreground and iOS Info.plist background keys', () {
      final android = LocationService.buildTrackingSettingsForPlatform(TargetPlatform.android);
      expect(android, isA<AndroidSettings>());
      final androidSettings = android as AndroidSettings;
      expect(androidSettings.intervalDuration, equals(const Duration(milliseconds: 1000)));
      expect(androidSettings.distanceFilter, equals(0));
      expect(androidSettings.foregroundNotificationConfig?.enableWakeLock, isTrue);

      final ios = LocationService.buildTrackingSettingsForPlatform(TargetPlatform.iOS);
      expect(ios, isA<AppleSettings>());
      final appleSettings = ios as AppleSettings;
      expect(appleSettings.allowBackgroundLocationUpdates, isTrue);
      expect(appleSettings.pauseLocationUpdatesAutomatically, isFalse);

      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android.permission.INTERNET'));
      expect(manifest, contains('android.permission.ACCESS_FINE_LOCATION'));
      expect(manifest, contains('android.permission.FOREGROUND_SERVICE'));
      expect(manifest, contains('android.permission.FOREGROUND_SERVICE_LOCATION'));
      expect(manifest, contains('android.permission.WAKE_LOCK'));

      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('NSMotionUsageDescription'));
      expect(plist, contains('UIBackgroundModes'));
      expect(plist, contains('<string>location</string>'));
    });
  });
}
