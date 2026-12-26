import 'dart:math';
import 'package:bridge_to_bridge_app/utils/stroke_rate_calculator.dart';

class GyroscopeData {
  final int timestamp;
  final double x; // rad/s
  final double y;
  final double z;

  GyroscopeData({
    required this.timestamp,
    required this.x,
    required this.y,
    required this.z,
  });
}

class OrientationData {
  final int timestamp;
  final double pitch; // degrees
  final double roll; // degrees

  OrientationData({
    required this.timestamp,
    required this.pitch,
    required this.roll,
  });
}

class StrokeCycleData {
  final OrientationData pickIn;
  final OrientationData? pickOut;

  StrokeCycleData({required this.pickIn, this.pickOut});
}

class CatchRotationCalculator {
  static const double _alpha = 0.98; // Complementary filter constant
  static const int _maxGyroSyncToleranceMs = 50;

  /// Calculates the rotation (pitch/roll) of the oar at the moment of each stroke catch and finish.
  ///
  /// Uses nearest-timestamp alignment (within [_maxGyroSyncToleranceMs]) so independent hardware
  /// accelerometer and gyroscope streams fuse reliably. Catch peaks are detected on the
  /// gravity-removed linear surge signal (using [linearAccelData] when supplied, or mean-subtracted
  /// 3D acceleration vector magnitude otherwise) with an adaptive threshold so smooth horizontal
  /// boat surges (~2–3.5 m/s²) are always detected without being masked by the 9.81 m/s² gravity vector.
  static List<StrokeCycleData> calculateStrokes(
    List<AccelerometerData> accelData,
    List<GyroscopeData> gyroData,
    double expectedSpm, {
    List<AccelerometerData>? linearAccelData,
  }) {
    if (accelData.isEmpty || gyroData.isEmpty || expectedSpm <= 0) {
      return [];
    }

    // 1. Align gravity-included accelerometer and gyroscope streams using two-pointer matching.
    final orientations = <OrientationData>[];
    double currentPitch = 0.0;
    double currentRoll = 0.0;
    int lastTime = accelData.first.timestamp;
    bool hasInitialized = false;

    final alignedAccel = <AccelerometerData>[];
    final alignedTimes = <int>[];

    int gyroIdx = 0;
    final gyroLen = gyroData.length;

    for (final a in accelData) {
      while (gyroIdx + 1 < gyroLen &&
          (gyroData[gyroIdx + 1].timestamp - a.timestamp).abs() <=
              (gyroData[gyroIdx].timestamp - a.timestamp).abs()) {
        gyroIdx++;
      }

      final g = gyroData[gyroIdx];
      if ((g.timestamp - a.timestamp).abs() > _maxGyroSyncToleranceMs) {
        continue;
      }

      double dt = (a.timestamp - lastTime) / 1000.0;
      if (dt <= 0 || dt > 0.5) dt = 0.01;
      lastTime = a.timestamp;

      // Accel-based gravity tilt angles (in degrees)
      final accelPitch = atan2(a.y, sqrt(a.x * a.x + a.z * a.z)) * 180 / pi;
      final accelRoll = atan2(-a.x, a.z) * 180 / pi;

      if (!hasInitialized) {
        currentPitch = accelPitch;
        currentRoll = accelRoll;
        hasInitialized = true;
      } else {
        final gyroPitchDelta = g.x * (180 / pi) * dt;
        final gyroRollDelta = g.y * (180 / pi) * dt;

        currentPitch = _alpha * (currentPitch + gyroPitchDelta) + (1.0 - _alpha) * accelPitch;
        currentRoll = _alpha * (currentRoll + gyroRollDelta) + (1.0 - _alpha) * accelRoll;
      }

      orientations.add(OrientationData(
        timestamp: a.timestamp,
        pitch: currentPitch,
        roll: currentRoll,
      ));

      alignedAccel.add(a);
      alignedTimes.add(a.timestamp);
    }

    if (alignedAccel.isEmpty) return [];

    // 2. Build gravity-free surge signal aligned with [orientations] for catch peak detection.
    final bool hasLinear = linearAccelData != null && linearAccelData.length >= 10;
    final surgeSignal = _buildSurgeSignal(alignedAccel, linearAccelData);
    final meanSurge = surgeSignal.reduce((a, b) => a + b) / surgeSignal.length;
    final centered = surgeSignal.map((m) => m - meanSurge).toList();
    final variance = centered.fold(0.0, (s, v) => s + v * v) / centered.length;
    final stdDev = sqrt(variance);

    // Adaptive threshold: detects smooth 2.5-3.5 m/s² boat surges on linear accel,
    // while keeping strong peak discrimination on raw gravity-included IMU recordings.
    final threshold = hasLinear ? max(0.65, 0.55 * stdDev) : max(1.8, 0.85 * stdDev);

    // 3. Detect Catch Peaks
    final periodMs = (60.0 / expectedSpm) * 1000.0;
    final minPeakDistanceMs = periodMs * 0.7;

    final catchIndices = <int>[];
    int lastPeakTime = -minPeakDistanceMs.toInt();

    for (int i = 1; i < centered.length - 1; i++) {
      if (centered[i] > threshold &&
          centered[i] > centered[i - 1] &&
          centered[i] > centered[i + 1]) {
        if (alignedTimes[i] - lastPeakTime >= minPeakDistanceMs) {
          bool isMax = true;
          const int window = 10;
          for (int j = max(0, i - window); j < min(centered.length, i + window); j++) {
            if (centered[j] > centered[i]) {
              isMax = false;
              break;
            }
          }

          if (isMax) {
            catchIndices.add(i);
            lastPeakTime = alignedTimes[i];
          }
        }
      }
    }

    // 4. Locate mount-orientation-agnostic Finish (pickOut): largest pitch excursion from catch pitch
    // within the first 70% of the stroke cycle.
    final strokes = <StrokeCycleData>[];
    for (int i = 0; i < catchIndices.length; i++) {
      final catchIdx = catchIndices[i];
      final nextCatchIdx =
          (i < catchIndices.length - 1) ? catchIndices[i + 1] : orientations.length - 1;

      int searchEndIdx = catchIdx + ((nextCatchIdx - catchIdx) * 0.7).toInt();
      if (searchEndIdx >= orientations.length) searchEndIdx = orientations.length - 1;

      int pickOutIdx = catchIdx;
      final catchPitch = orientations[catchIdx].pitch;
      double maxPitchDelta = 0.0;

      for (int j = catchIdx + 1; j <= searchEndIdx; j++) {
        final delta = (orientations[j].pitch - catchPitch).abs();
        if (delta > maxPitchDelta) {
          maxPitchDelta = delta;
          pickOutIdx = j;
        }
      }

      strokes.add(StrokeCycleData(
        pickIn: orientations[catchIdx],
        pickOut: pickOutIdx > catchIdx ? orientations[pickOutIdx] : null,
      ));
    }

    return strokes;
  }

  /// Extracts a gravity-free surge intensity series aligned 1:1 with [alignedAccel].
  static List<double> _buildSurgeSignal(
    List<AccelerometerData> alignedAccel,
    List<AccelerometerData>? linearAccelData,
  ) {
    if (linearAccelData != null && linearAccelData.length >= 10) {
      // Pick dominant signed linear axis to avoid 2x peaks from rectified drive/recovery surges.
      final n = linearAccelData.length;
      double sx = 0, sy = 0, sz = 0;
      for (final d in linearAccelData) {
        sx += d.x;
        sy += d.y;
        sz += d.z;
      }
      final mx = sx / n, my = sy / n, mz = sz / n;
      double vx = 0, vy = 0, vz = 0;
      for (final d in linearAccelData) {
        vx += (d.x - mx) * (d.x - mx);
        vy += (d.y - my) * (d.y - my);
        vz += (d.z - mz) * (d.z - mz);
      }
      final int axis = (vx >= vy && vx >= vz) ? 0 : (vy >= vz ? 1 : 2);

      // Two-pointer nearest-neighbor lookup into linear (gravity-removed) acceleration stream
      final out = List<double>.filled(alignedAccel.length, 0.0);
      int linIdx = 0;
      final linLen = linearAccelData.length;
      final mean = axis == 0 ? mx : (axis == 1 ? my : mz);
      double minCentered = 0.0;
      double maxCentered = 0.0;
      for (int i = 0; i < alignedAccel.length; i++) {
        final t = alignedAccel[i].timestamp;
        while (linIdx + 1 < linLen &&
            (linearAccelData[linIdx + 1].timestamp - t).abs() <=
                (linearAccelData[linIdx].timestamp - t).abs()) {
          linIdx++;
        }
        final sample = linearAccelData[linIdx];
        final v = (axis == 0 ? sample.x : (axis == 1 ? sample.y : sample.z)) - mean;
        out[i] = v;
        if (v < minCentered) minCentered = v;
        if (v > maxCentered) maxCentered = v;
      }
      // Make catch polarity invariant to 180-degree horizontal phone mounts:
      // if sharper drive surge points negative, invert so catch peaks are positive.
      if (minCentered.abs() > maxCentered.abs()) {
        for (int i = 0; i < out.length; i++) {
          out[i] = -out[i];
        }
      }
      return out;
    }

    // Fallback (e.g. raw CSV): use raw vector magnitude (rotation-invariant on oar-mounted IMU).
    return alignedAccel.map((a) => a.magnitude).toList();
  }
}
