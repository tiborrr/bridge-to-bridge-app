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

class LockedAxisCalibration {
  final int axis; // 0 = x, 1 = y, 2 = z
  final double polarity; // +1.0 or -1.0

  const LockedAxisCalibration({required this.axis, required this.polarity});
}

class CatchRotationCalculator {
  static const double _alpha = 0.98; // Complementary filter constant
  static const int _maxGyroSyncToleranceMs = 50;

  /// Wraps an angle difference in degrees into `[-180, +180]`.
  static double wrapDegrees(double angle) {
    var wrapped = (angle + 180.0) % 360.0;
    if (wrapped < 0) wrapped += 360.0;
    return wrapped - 180.0;
  }

  /// Determines the dominant linear surge axis and polarity from a sample window so
  /// oar-mounted catch detection can lock axis + sign across consecutive windows without
  /// window-to-window polarity flips.
  static LockedAxisCalibration? detectDominantAxis(List<AccelerometerData> linearAccelData) {
    if (linearAccelData.length < 15) return null;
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
    final mean = axis == 0 ? mx : (axis == 1 ? my : mz);
    double minV = 0.0, maxV = 0.0;
    for (final d in linearAccelData) {
      final v = (axis == 0 ? d.x : (axis == 1 ? d.y : d.z)) - mean;
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    final polarity = minV.abs() > maxV.abs() ? -1.0 : 1.0;
    return LockedAxisCalibration(axis: axis, polarity: polarity);
  }

  /// Calculates the rotation (pitch/roll) of the oar at the moment of each stroke catch and finish.
  ///
  /// Uses nearest-timestamp alignment (within [_maxGyroSyncToleranceMs]) so independent hardware
  /// accelerometer and gyroscope streams fuse reliably. When [lockedAxis] is provided (e.g. locked
  /// after calibration or first strong rowing window), the linear catch detector uses a fixed axis
  /// and sign across consecutive windows so catch timestamps never jitter by half a cycle.
  static List<StrokeCycleData> calculateStrokes(
    List<AccelerometerData> accelData,
    List<GyroscopeData> gyroData,
    double expectedSpm, {
    List<AccelerometerData>? linearAccelData,
    LockedAxisCalibration? lockedAxis,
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

        // Shortest-arc blending for roll so crossings of +/-180 deg never spin wildly.
        final predictedRoll = wrapDegrees(currentRoll + gyroRollDelta);
        final rollError = wrapDegrees(accelRoll - predictedRoll);
        currentPitch = _alpha * (currentPitch + gyroPitchDelta) + (1.0 - _alpha) * accelPitch;
        currentRoll = wrapDegrees(predictedRoll + (1.0 - _alpha) * rollError);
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

    // 2. Build gravity-free surge signal aligned with [orientations] and apply a zero-phase
    // triangular low-pass filter (~0.10s) so wave-chop micro-spikes do not jitter catch times
    // without flattening genuine impulse peaks into plateaus.
    final bool hasLinear = linearAccelData != null && linearAccelData.length >= 10;
    final rawSurge = _buildSurgeSignal(
      alignedAccel,
      linearAccelData,
      lockedAxis: lockedAxis,
    );
    final spanMs = alignedTimes.length > 1 ? (alignedTimes.last - alignedTimes.first) : 0;
    final dtAvgMs = (spanMs > 0 && alignedTimes.length > 1)
        ? spanMs / (alignedTimes.length - 1)
        : 20.0;
    final halfWin = max(1, ((50.0 / max(dtAvgMs, 1.0)).round()).clamp(1, 12));
    final surgeSignal = List<double>.filled(rawSurge.length, 0.0);
    for (int i = 0; i < rawSurge.length; i++) {
      final s = max(0, i - halfWin);
      final e = min(rawSurge.length, i + halfWin + 1);
      double sum = 0.0;
      double weightSum = 0.0;
      for (int j = s; j < e; j++) {
        final w = (halfWin + 1 - (j - i).abs()).toDouble();
        sum += rawSurge[j] * w;
        weightSum += w;
      }
      surgeSignal[i] = sum / weightSum;
    }

    final meanSurge = surgeSignal.reduce((a, b) => a + b) / surgeSignal.length;
    final centered = surgeSignal.map((m) => m - meanSurge).toList();
    final variance = centered.fold(0.0, (s, v) => s + v * v) / centered.length;
    final stdDev = sqrt(variance);

    // Adaptive threshold: detects smooth 2.5-3.5 m/s² surges on linear accel,
    // while keeping strong peak discrimination on raw gravity-included IMU recordings.
    final threshold = hasLinear ? max(0.65, 0.55 * stdDev) : max(1.2, 0.85 * stdDev);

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

      // Parabolic peak timestamp refinement across (i-1, i, i+1) for sub-sample catch stability.
      int refinedCatchTs = orientations[catchIdx].timestamp;
      if (catchIdx > 0 && catchIdx < centered.length - 1) {
        final yPrev = centered[catchIdx - 1];
        final yCurr = centered[catchIdx];
        final yNext = centered[catchIdx + 1];
        final denom = (yPrev - 2 * yCurr + yNext);
        if (denom.abs() > 1e-9) {
          final shift = (0.5 * (yPrev - yNext) / denom).clamp(-0.5, 0.5);
          final stepMs = (alignedTimes[catchIdx + 1] - alignedTimes[catchIdx - 1]) / 2.0;
          refinedCatchTs = (orientations[catchIdx].timestamp + shift * stepMs).round();
        }
      }

      strokes.add(StrokeCycleData(
        pickIn: OrientationData(
          timestamp: refinedCatchTs,
          pitch: orientations[catchIdx].pitch,
          roll: orientations[catchIdx].roll,
        ),
        pickOut: pickOutIdx > catchIdx ? orientations[pickOutIdx] : null,
      ));
    }

    return strokes;
  }

  /// Extracts a gravity-free surge intensity series aligned 1:1 with [alignedAccel].
  static List<double> _buildSurgeSignal(
    List<AccelerometerData> alignedAccel,
    List<AccelerometerData>? linearAccelData, {
    LockedAxisCalibration? lockedAxis,
  }) {
    if (linearAccelData != null && linearAccelData.length >= 10) {
      final n = linearAccelData.length;
      double sx = 0, sy = 0, sz = 0;
      for (final d in linearAccelData) {
        sx += d.x;
        sy += d.y;
        sz += d.z;
      }
      final mx = sx / n, my = sy / n, mz = sz / n;

      int axis;
      double polarity;
      if (lockedAxis != null) {
        axis = lockedAxis.axis;
        polarity = lockedAxis.polarity;
      } else {
        double vx = 0, vy = 0, vz = 0;
        for (final d in linearAccelData) {
          vx += (d.x - mx) * (d.x - mx);
          vy += (d.y - my) * (d.y - my);
          vz += (d.z - mz) * (d.z - mz);
        }
        axis = (vx >= vy && vx >= vz) ? 0 : (vy >= vz ? 1 : 2);
        polarity = 1.0;
      }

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
        out[i] = v * polarity;
        if (v < minCentered) minCentered = v;
        if (v > maxCentered) maxCentered = v;
      }

      // Only auto-invert when no locked polarity is provided.
      if (lockedAxis == null && minCentered.abs() > maxCentered.abs()) {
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
