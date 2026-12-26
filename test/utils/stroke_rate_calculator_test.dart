import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_to_bridge_app/utils/stroke_rate_calculator.dart';

void main() {
  group('StrokeRateCalculator', () {
    test('Calculates SPM correctly from raw accelerometer CSV AND gravity-removed windows', () async {
      final file = File('test/input/lsm6dso_LSM6DSO_Accelerometer_Non-wakeup.csv');
      expect(await file.exists(), isTrue, reason: 'Test CSV file not found');

      final lines = await file.readAsLines();
      final data = <AccelerometerData>[];

      for (int i = 1; i < lines.length; i++) {
        final row = lines[i];
        if (row.trim().isEmpty) continue;
        final parts = row.split(',');
        if (parts.length >= 4) {
          final timestamp = int.tryParse(parts[0]);
          final x = double.tryParse(parts[1]);
          final y = double.tryParse(parts[2]);
          final z = double.tryParse(parts[3]);
          if (timestamp != null && x != null && y != null && z != null) {
            data.add(AccelerometerData(timestamp: timestamp, x: x, y: y, z: z));
          }
        }
      }

      expect(data.isNotEmpty, isTrue);

      // Raw gravity-included path
      final spm = StrokeRateCalculator.calculateSPM(data);
      expect(spm, isNotNull);
      expect(spm!, closeTo(34.3, 1.5));

      // Gravity-removed (linear) approximation across sliding 6.2s windows:
      // ZERO half-rate (~17 SPM) windows allowed!
      double mx = 0, my = 0, mz = 0;
      for (final d in data) {
        mx += d.x;
        my += d.y;
        mz += d.z;
      }
      mx /= data.length;
      my /= data.length;
      mz /= data.length;
      final linearData = data
          .map((d) => AccelerometerData(
                timestamp: d.timestamp,
                x: d.x - mx,
                y: d.y - my,
                z: d.z - mz,
              ))
          .toList();

      // Gravity-removed (linear) approximation across sliding 6.2s windows:
      // 1) Never half-rate locks (~17 SPM) anywhere in the recording.
      // 2) Every steady-rowing window (sec 10..16, where naive global-max locks to 16.9 SPM)
      //    resolves accurately to ~34 SPM.
      final t0 = linearData.first.timestamp;
      int steadyWindows = 0;
      for (int sec = 6; sec <= 17; sec++) {
        final endTs = t0 + sec * 1000;
        final sub = linearData.where((d) => d.timestamp <= endTs).toList();
        if (sub.length < 100) continue;
        final wSpm = StrokeRateCalculator.calculateSPM(sub);
        if (wSpm != null) {
          expect(
            wSpm,
            greaterThan(28.0),
            reason: 'Window sec=$sec must not half-rate lock (~17 SPM)',
          );
        }
        if (sec >= 10 && sec <= 16) {
          steadyWindows++;
          expect(wSpm, isNotNull, reason: 'Steady rowing window sec=$sec must produce SPM');
          expect(wSpm!, closeTo(34.3, 3.0));
        }
      }
      expect(steadyWindows, equals(7));
    });

    test('No half-rate locking across 20-38 SPM with random phase, noise & wave chop (>= 99% within ±1 SPM)', () {
      final rng = math.Random(42);
      const rates = [20.0, 22.0, 26.0, 28.0, 30.0, 32.0, 34.0, 36.0, 38.0];
      int totalTrials = 0;
      int withinOneSpm = 0;

      for (final targetSpm in rates) {
        final periodSec = 60.0 / targetSpm;
        for (int trial = 0; trial < 20; trial++) {
          final phase = rng.nextDouble() * 2 * math.pi;
          final chopFreq = 0.25 + rng.nextDouble() * 0.2;
          // 10 seconds at 50 Hz with asymmetric drive/recovery surge + wave chop + sensor noise
          final data = List.generate(500, (i) {
            final tSec = i * 0.02;
            final fundamental = 2.6 * math.sin(2 * math.pi * tSec / periodSec + phase);
            final harmonic = 0.55 * math.sin(4 * math.pi * tSec / periodSec + 2 * phase);
            final chop = 0.35 * math.sin(2 * math.pi * chopFreq * tSec);
            final noise = (rng.nextDouble() - 0.5) * 0.8;
            return AccelerometerData(
              timestamp: 100000 + i * 20,
              x: fundamental + harmonic + chop + noise,
              y: 0.25 * math.sin(2 * math.pi * 0.3 * tSec) + (rng.nextDouble() - 0.5) * 0.4,
              z: (rng.nextDouble() - 0.5) * 0.4,
            );
          });

          final estimated = StrokeRateCalculator.calculateSPM(data);
          totalTrials++;
          if (estimated != null && (estimated - targetSpm).abs() <= 1.0) {
            withinOneSpm++;
          }
        }
      }

      final accuracy = withinOneSpm / totalTrials;
      expect(
        accuracy,
        greaterThanOrEqualTo(0.99),
        reason: 'Expected >= 99% within ±1 SPM across 20-38 SPM, got ${(accuracy * 100).toStringAsFixed(1)}%',
      );
    });

    test('Rejects stationary boat with wave rocking (returns null, zero false SPM)', () {
      final rng = math.Random(123);
      int falsePositives = 0;
      for (int trial = 0; trial < 50; trial++) {
        // Non-periodic multi-frequency wave chop + random splash noise (no rhythmic rowing)
        final data = List.generate(350, (i) {
          final tSec = i * 0.02;
          final rock = 0.35 * math.sin(2 * math.pi * 0.17 * tSec + trial) +
              0.25 * math.sin(2 * math.pi * 0.43 * tSec) +
              (rng.nextDouble() - 0.5) * 0.9;
          return AccelerometerData(
            timestamp: 100000 + i * 20,
            x: rock,
            y: 0.3 * math.cos(2 * math.pi * 0.21 * tSec) + (rng.nextDouble() - 0.5) * 0.6,
            z: (rng.nextDouble() - 0.5) * 0.5,
          );
        });
        if (StrokeRateCalculator.calculateSPM(data) != null) {
          falsePositives++;
        }
      }
      expect(falsePositives, equals(0), reason: 'Stationary rocking boat must not report a fake SPM');
    });

    test('Responds quickly to a 26 -> 34 SPM step change within ~5 seconds (~2-3 strokes)', () {
      // 8 seconds at 26 SPM followed by 5 seconds at 34 SPM (50 Hz)
      final data = <AccelerometerData>[];
      double phase = 0.0;
      for (int i = 0; i < 650; i++) {
        final tSec = i * 0.02;
        final curSpm = tSec < 8.0 ? 26.0 : 34.0;
        phase += 2 * math.pi * (curSpm / 60.0) * 0.02;
        data.add(AccelerometerData(
          timestamp: 100000 + i * 20,
          x: 2.8 * math.sin(phase),
          y: 0.1,
          z: 0.0,
        ));
      }
      // At t = 13.0s (5.0s after step change = ~2.8 strokes at 34 SPM)
      final spmAfterStep = StrokeRateCalculator.calculateSPM(data);
      expect(spmAfterStep, isNotNull);
      expect(spmAfterStep!, closeTo(34.0, 1.5));
    });

    test('Returns null when data is empty or insufficient', () {
      expect(StrokeRateCalculator.calculateSPM([]), isNull);
      final shortData = List.generate(5, (i) => AccelerometerData(timestamp: i * 10, x: 0, y: 0, z: 9.8));
      expect(StrokeRateCalculator.calculateSPM(shortData), isNull);
    });
  });
}
