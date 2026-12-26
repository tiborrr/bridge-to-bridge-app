import 'dart:math';

class AccelerometerData {
  final int timestamp; // Unix timestamp in milliseconds
  final double x;
  final double y;
  final double z;

  AccelerometerData({
    required this.timestamp,
    required this.x,
    required this.y,
    required this.z,
  });

  double get magnitude => sqrt(x * x + y * y + z * z);
}

class StrokeRateCalculator {
  /// Calculates the Stroke Rate (SPM - Strokes Per Minute) using normalized local-peak
  /// autocorrelation.
  ///
  /// - For gravity-removed linear acceleration (`userAccelerometer`, `meanMag <= 6.5 m/s²`),
  ///   uses the signed dominant acceleration axis so bipolar drive/recovery surges do not
  ///   experience 2× frequency doubling from vector-magnitude rectification.
  /// - For gravity-included raw acceleration (`meanMag > 6.5 m/s²`, e.g. oar-mounted raw IMU),
  ///   uses centered vector magnitude which is invariant to 3D phone rotation.
  /// - Selects the strongest local peak within `[14..52 SPM]` so descending `lag = 0` lobes
  ///   never lock onto the `minLag` boundary.
  static double? calculateSPM(List<AccelerometerData> data) {
    if (data.isEmpty || data.length < 10) return null;

    // 1. Calculate sample rate (fs) in Hz
    final dtMs = (data.last.timestamp - data.first.timestamp) / (data.length - 1);
    if (dtMs <= 0) return null;
    final fs = 1000.0 / dtMs;

    final n = data.length;
    final mags = data.map((d) => d.magnitude).toList();
    final meanMag = mags.reduce((a, b) => a + b) / n;
    final isGravityIncluded = meanMag > 6.5;

    final List<double> centered;
    if (isGravityIncluded) {
      centered = mags.map((m) => m - meanMag).toList();
      final variance = centered.fold(0.0, (sum, val) => sum + val * val) / n;
      if (variance < 0.35) {
        return null;
      }
    } else {
      // Gravity-removed linear acceleration: use signed dominant axis to prevent 2× doubling.
      double sumX = 0, sumY = 0, sumZ = 0;
      for (final d in data) {
        sumX += d.x;
        sumY += d.y;
        sumZ += d.z;
      }
      final meanX = sumX / n;
      final meanY = sumY / n;
      final meanZ = sumZ / n;

      double varX = 0, varY = 0, varZ = 0;
      for (final d in data) {
        final dx = d.x - meanX;
        final dy = d.y - meanY;
        final dz = d.z - meanZ;
        varX += dx * dx;
        varY += dy * dy;
        varZ += dz * dz;
      }
      varX /= n;
      varY /= n;
      varZ /= n;

      final maxAxisVar = max(varX, max(varY, varZ));
      final totalVar = varX + varY + varZ;
      if (totalVar < 0.30 || maxAxisVar < 0.18) {
        return null;
      }

      if (varX >= varY && varX >= varZ) {
        centered = data.map((d) => d.x - meanX).toList();
      } else if (varY >= varZ) {
        centered = data.map((d) => d.y - meanY).toList();
      } else {
        centered = data.map((d) => d.z - meanZ).toList();
      }
    }

    // 3. Low-pass filter (simple moving average, ~0.2s window)
    var windowSize = (0.2 * fs).round();
    if (windowSize < 1) windowSize = 1;

    final smoothed = List<double>.filled(n, 0.0);
    for (int i = 0; i < n; i++) {
      final start = max(0, i - windowSize ~/ 2);
      final end = min(n, i + windowSize ~/ 2 + 1);
      double sum = 0;
      for (int j = start; j < end; j++) {
        sum += centered[j];
      }
      smoothed[i] = sum / (end - start);
    }

    // 4. Normalized Local-Peak Autocorrelation over realistic rowing range (14–52 SPM)
    var maxLag = (4.3 * fs).round();
    final minLag = (1.15 * fs).round();

    if (maxLag >= n - 1) {
      maxLag = n - 2;
    }
    if (minLag >= maxLag) {
      return null;
    }

    final autocorr = List<double>.filled(maxLag + 2, 0.0);
    final startLag = max(1, minLag - 1);
    for (int lag = startLag; lag <= maxLag + 1; lag++) {
      final overlap = n - lag;
      if (overlap <= 0) continue;
      double sumProd = 0;
      for (int i = 0; i < overlap; i++) {
        sumProd += smoothed[i] * smoothed[i + lag];
      }
      autocorr[lag] = sumProd / overlap;
    }

    double maxPeakVal = -double.infinity;
    int bestLag = -1;

    for (int lag = minLag; lag <= maxLag; lag++) {
      if (autocorr[lag] > autocorr[lag - 1] &&
          autocorr[lag] >= autocorr[lag + 1] &&
          autocorr[lag] > maxPeakVal) {
        maxPeakVal = autocorr[lag];
        bestLag = lag;
      }
    }

    if (bestLag == -1 || maxPeakVal <= 0) return null;

    // 5. Convert lag to SPM
    final periodSeconds = bestLag / fs;
    if (periodSeconds <= 0) return null;

    return 60.0 / periodSeconds;
  }
}
