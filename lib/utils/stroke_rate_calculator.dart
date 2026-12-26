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
  /// Maximum lookback window used for live responsiveness (~6 s = ~2.5-3.5 strokes at race pace).
  static const int _analysisWindowMs = 6200;

  /// Minimum normalized autocorrelation required to trust periodicity (rejects random wave rocking).
  static const double _minPeriodicityConfidence = 0.40;

  /// Relative threshold for preferring the fundamental (shortest-lag) peak over a 2x harmonic.
  static const double _fundamentalPeakRatio = 0.78;

  /// Calculates the Stroke Rate (SPM - Strokes Per Minute) using normalized local-peak
  /// autocorrelation with fundamental-harmonic disambiguation and periodicity confidence gating.
  ///
  /// - Uses at most the most recent [_analysisWindowMs] (~6.2 s) so pace shifts (e.g. 26->34 SPM)
  ///   register within ~2-3 strokes.
  /// - For gravity-removed linear acceleration (`userAccelerometer`, `meanMag <= 6.5 m/s²`),
  ///   uses the signed dominant acceleration axis so bipolar drive/recovery surges do not
  ///   experience 2x frequency doubling from vector-magnitude rectification.
  /// - For gravity-included raw acceleration (`meanMag > 6.5 m/s²`, e.g. oar-mounted raw IMU),
  ///   uses centered vector magnitude which is invariant to 3D phone rotation.
  /// - Picks the shortest-lag local peak within `[15..52 SPM]` that reaches at least
  ///   [_fundamentalPeakRatio] of the global maximum peak, preventing half-rate locking at
  ///   race pace (28-36+ SPM) where both 1-stroke and 2-stroke lags fit inside the window.
  /// - Rejects stationary / wave-rocking windows via both energy and normalized correlation gates.
  static double? calculateSPM(List<AccelerometerData> data) {
    if (data.isEmpty || data.length < 15) return null;

    // Trim to the recent sliding window for fast step-change responsiveness while keeping
    // enough cycles to resolve slow rates (15-20 SPM).
    final latestTs = data.last.timestamp;
    final cutoffTs = latestTs - _analysisWindowMs;
    var startIdx = 0;
    if (data.first.timestamp < cutoffTs) {
      while (startIdx < data.length - 15 && data[startIdx].timestamp < cutoffTs) {
        startIdx++;
      }
    }
    final window = startIdx == 0 ? data : data.sublist(startIdx);
    final n = window.length;
    if (n < 15) return null;

    // 1. Calculate sample rate (fs) in Hz
    final spanMs = window.last.timestamp - window.first.timestamp;
    if (spanMs < 2000) return null; // Need at least 2 seconds of samples
    final dtMs = spanMs / (n - 1);
    if (dtMs <= 0) return null;
    final fs = 1000.0 / dtMs;

    final mags = window.map((d) => d.magnitude).toList();
    final meanMag = mags.reduce((a, b) => a + b) / n;
    final isGravityIncluded = meanMag > 6.5;

    final List<double> centered;
    if (isGravityIncluded) {
      centered = mags.map((m) => m - meanMag).toList();
      final variance = centered.fold(0.0, (sum, val) => sum + val * val) / n;
      if (variance < 0.45) {
        return null;
      }
    } else {
      // Gravity-removed linear acceleration: use signed dominant axis to prevent 2x doubling.
      double sumX = 0, sumY = 0, sumZ = 0;
      for (final d in window) {
        sumX += d.x;
        sumY += d.y;
        sumZ += d.z;
      }
      final meanX = sumX / n;
      final meanY = sumY / n;
      final meanZ = sumZ / n;

      double varX = 0, varY = 0, varZ = 0;
      for (final d in window) {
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
      // Reject stationary / gentle wave-chop noise before autocorrelation.
      if (totalVar < 0.40 || maxAxisVar < 0.25) {
        return null;
      }

      if (varX >= varY && varX >= varZ) {
        centered = window.map((d) => d.x - meanX).toList();
      } else if (varY >= varZ) {
        centered = window.map((d) => d.y - meanY).toList();
      } else {
        centered = window.map((d) => d.z - meanZ).toList();
      }
    }

    // 2. Low-pass filter (simple moving average, ~0.18s window)
    var smoothWindow = (0.18 * fs).round();
    if (smoothWindow < 1) smoothWindow = 1;

    final smoothed = List<double>.filled(n, 0.0);
    for (int i = 0; i < n; i++) {
      final start = max(0, i - smoothWindow ~/ 2);
      final end = min(n, i + smoothWindow ~/ 2 + 1);
      double sum = 0;
      for (int j = start; j < end; j++) {
        sum += centered[j];
      }
      smoothed[i] = sum / (end - start);
    }

    // Re-center after smoothing so DC drift doesn't inflate correlation.
    final smoothMean = smoothed.reduce((a, b) => a + b) / n;
    for (int i = 0; i < n; i++) {
      smoothed[i] -= smoothMean;
    }

    // 3. Normalized Autocorrelation r[lag] in [-1, 1] over realistic rowing range (15-52 SPM).
    final minLag = (1.15 * fs).round(); // ~52.2 SPM
    var maxLag = (4.0 * fs).round(); // 15.0 SPM
    final maxAllowedLag = min(n - 2, (n * 0.68).floor());
    if (maxLag > maxAllowedLag) {
      maxLag = maxAllowedLag;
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
      double energyA = 0;
      double energyB = 0;
      for (int i = 0; i < overlap; i++) {
        final a = smoothed[i];
        final b = smoothed[i + lag];
        sumProd += a * b;
        energyA += a * a;
        energyB += b * b;
      }
      final denom = sqrt(energyA * energyB);
      autocorr[lag] = denom > 1e-9 ? (sumProd / denom) : 0.0;
    }

    // 4. Collect all local peaks in [minLag..maxLag]
    final peakLags = <int>[];
    double maxPeakVal = -double.infinity;

    for (int lag = minLag; lag <= maxLag; lag++) {
      if (autocorr[lag] > autocorr[lag - 1] && autocorr[lag] >= autocorr[lag + 1]) {
        peakLags.add(lag);
        if (autocorr[lag] > maxPeakVal) {
          maxPeakVal = autocorr[lag];
        }
      }
    }

    // Periodicity confidence gate: rejects random wave rocking & stationary noise.
    if (peakLags.isEmpty || maxPeakVal < _minPeriodicityConfidence) {
      return null;
    }

    // 5. Fundamental-peak disambiguation: choose the SHORTEST lag whose peak reaches
    // at least [_fundamentalPeakRatio] * maxPeakVal, preventing 2x-period half-rate locking
    // at 28-40 SPM where both 1-stroke and 2-stroke lags fit in the window.
    final minAcceptablePeak = max(_minPeriodicityConfidence * 0.9, maxPeakVal * _fundamentalPeakRatio);
    int bestLag = -1;
    for (final lag in peakLags) {
      if (autocorr[lag] >= minAcceptablePeak) {
        bestLag = lag;
        break;
      }
    }
    if (bestLag == -1) return null;

    // Explicit octave/half-rate guard: if a valid local peak exists near bestLag / 2 (±12%)
    // with strong periodicity (>= 0.55 * autocorr[bestLag] and >= _minPeriodicityConfidence),
    // bestLag is the 2-stroke sub-harmonic — promote the true 1-stroke fundamental!
    final expectedHalf = bestLag / 2.0;
    if (expectedHalf >= minLag) {
      final lowHalf = (expectedHalf * 0.88).floor();
      final highHalf = (expectedHalf * 1.12).ceil();
      int bestHalfLag = -1;
      double bestHalfVal = -double.infinity;
      for (final lag in peakLags) {
        if (lag >= lowHalf && lag <= highHalf && autocorr[lag] > bestHalfVal) {
          bestHalfVal = autocorr[lag];
          bestHalfLag = lag;
        }
      }
      if (bestHalfLag != -1 &&
          bestHalfVal >= _minPeriodicityConfidence &&
          bestHalfVal >= autocorr[bestLag] * 0.55) {
        bestLag = bestHalfLag;
      }
    }

    // 6. Parabolic peak refinement for sub-sample precision
    double refinedLag = bestLag.toDouble();
    if (bestLag > startLag && bestLag < maxLag + 1) {
      final yPrev = autocorr[bestLag - 1];
      final yCurr = autocorr[bestLag];
      final yNext = autocorr[bestLag + 1];
      final denom = (yPrev - 2 * yCurr + yNext);
      if (denom.abs() > 1e-9) {
        final shift = (0.5 * (yPrev - yNext) / denom).clamp(-0.5, 0.5);
        refinedLag += shift;
      }
    }

    final periodSeconds = refinedLag / fs;
    if (periodSeconds <= 0) return null;

    final spm = 60.0 / periodSeconds;
    if (spm < 14.0 || spm > 52.0) return null;
    return spm;
  }
}
