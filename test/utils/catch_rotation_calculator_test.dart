import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_to_bridge_app/utils/stroke_rate_calculator.dart';
import 'package:bridge_to_bridge_app/utils/catch_rotation_calculator.dart';

void main() {
  group('CatchRotationCalculator', () {
    test('Calculates catch rotations correctly from synced CSV data', () async {
      // 1. Load Accelerometer Data
      final accelFile = File('test/input/lsm6dso_LSM6DSO_Accelerometer_Non-wakeup.csv');
      final accelLines = await accelFile.readAsLines();
      final accelData = <AccelerometerData>[];

      for (int i = 1; i < accelLines.length; i++) {
        final parts = accelLines[i].split(',');
        if (parts.length >= 4) {
          final t = int.tryParse(parts[0]);
          final x = double.tryParse(parts[1]);
          final y = double.tryParse(parts[2]);
          final z = double.tryParse(parts[3]);
          if (t != null && x != null && y != null && z != null) {
            accelData.add(AccelerometerData(timestamp: t, x: x, y: y, z: z));
          }
        }
      }

      // 2. Load Gyroscope Data
      final gyroFile = File('test/input/lsm6dso_LSM6DSO_Gyroscope_Non-wakeup.csv');
      final gyroLines = await gyroFile.readAsLines();
      final gyroData = <GyroscopeData>[];

      for (int i = 1; i < gyroLines.length; i++) {
        final parts = gyroLines[i].split(',');
        if (parts.length >= 4) {
          final t = int.tryParse(parts[0]);
          final x = double.tryParse(parts[1]);
          final y = double.tryParse(parts[2]);
          final z = double.tryParse(parts[3]);
          if (t != null && x != null && y != null && z != null) {
            gyroData.add(GyroscopeData(timestamp: t, x: x, y: y, z: z));
          }
        }
      }

      // 3. First, calculate SPM (needed for catch peak windowing)
      final expectedSpm = StrokeRateCalculator.calculateSPM(accelData);
      expect(expectedSpm, isNotNull);

      // 4. Calculate Strokes
      final strokes = CatchRotationCalculator.calculateStrokes(
        accelData,
        gyroData,
        expectedSpm!,
      );

      // We expect around 9-10 strokes based on our Python analysis
      expect(strokes.length, inInclusiveRange(8, 12));

      // Check the output values are sensible numbers
      for (var stroke in strokes) {
        final pickIn = stroke.pickIn;
        expect(pickIn.timestamp, greaterThan(0));
        expect(pickIn.pitch, isNotNull);
        expect(pickIn.roll, isNotNull);
        
        // Pitch and roll should be valid degrees
        expect(pickIn.pitch.isNaN, isFalse);
        expect(pickIn.roll.isNaN, isFalse);
        expect(pickIn.pitch.isInfinite, isFalse);
        expect(pickIn.roll.isInfinite, isFalse);

        if (stroke.pickOut != null) {
          final pickOut = stroke.pickOut!;
          expect(pickOut.timestamp, greaterThanOrEqualTo(pickIn.timestamp));
          expect(pickOut.pitch.isNaN, isFalse);
          expect(pickOut.roll.isNaN, isFalse);
          expect(pickOut.pitch.isInfinite, isFalse);
          expect(pickOut.roll.isInfinite, isFalse);
        }
      }
    });

    test('Handles unsynchronized accel and gyro timestamps within tolerance', () {
      // Simulate real-device streams where gyro timestamps lag accel by 6ms
      final accel = <AccelerometerData>[];
      final gyro = <GyroscopeData>[];
      for (int i = 0; i < 400; i++) {
        final t = 10000 + i * 20; // 50 Hz over 8 seconds (~4 strokes at 30 SPM)
        final phase = (i * 20) % 2000;
        final spike = phase == 220
            ? 8.0
            : (phase == 200 || phase == 240)
                ? 4.0
                : 0.0;
        accel.add(AccelerometerData(timestamp: t, x: 0.5, y: 2.0 + spike, z: 9.5));
        gyro.add(GyroscopeData(timestamp: t + 6, x: 0.1, y: 0.05, z: 0.0));
      }

      final strokes = CatchRotationCalculator.calculateStrokes(accel, gyro, 30.0);
      expect(strokes, isNotEmpty);
      expect(strokes.first.pickIn.pitch.isFinite, isTrue);
      expect(strokes.first.pickIn.roll.isFinite, isTrue);
    });

    test('Locked axis calibration eliminates window-to-window polarity flips and wraps roll at ±180°', () {
      expect(CatchRotationCalculator.wrapDegrees(179.0 - (-179.0)), closeTo(-2.0, 1e-6));
      expect(CatchRotationCalculator.wrapDegrees(-179.0 - 179.0), closeTo(2.0, 1e-6));

      // Build 14s of 30 SPM (period = 2000ms) linear + gravity + gyro data
      final rawAccel = <AccelerometerData>[];
      final linAccel = <AccelerometerData>[];
      final gyro = <GyroscopeData>[];
      for (int i = 0; i < 700; i++) {
        final t = 10000 + i * 20;
        final phase = (i * 20) % 2000;
        // Sharp positive catch surge at phase=400, softer negative return at phase=1400
        double surge = 0.0;
        if (phase >= 340 && phase <= 460) {
          surge = 3.2 * (1.0 - (phase - 400).abs() / 70.0);
        } else if (phase >= 1340 && phase <= 1460) {
          surge = -2.9 * (1.0 - (phase - 1400).abs() / 70.0);
        }
        linAccel.add(AccelerometerData(timestamp: t, x: surge, y: 0.1, z: 0.0));
        rawAccel.add(AccelerometerData(timestamp: t, x: surge, y: 0.1, z: 9.81));
        gyro.add(GyroscopeData(timestamp: t, x: 0.1, y: 0.05, z: 0.0));
      }

      const locked = LockedAxisCalibration(axis: 0, polarity: 1.0);
      final phases = <int>[];
      for (int start = 0; start <= 200; start += 50) {
        final strokes = CatchRotationCalculator.calculateStrokes(
          rawAccel.sublist(start, start + 400),
          gyro.sublist(start, start + 400),
          30.0,
          linearAccelData: linAccel.sublist(start, start + 400),
          lockedAxis: locked,
        );
        expect(strokes, isNotEmpty);
        phases.add((strokes.last.pickIn.timestamp - 10000) % 2000);
      }

      // Every shifted window detects the exact same catch phase (~400ms), zero 1000ms polarity jumps!
      for (final p in phases) {
        expect(p, closeTo(400, 40));
      }
    });

    test('Returns empty when data is empty', () {
      expect(CatchRotationCalculator.calculateStrokes([], [], 30.0), isEmpty);
    });
  });
}
