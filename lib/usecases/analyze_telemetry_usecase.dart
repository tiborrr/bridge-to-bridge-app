import '../utils/stroke_rate_calculator.dart';
import '../utils/catch_rotation_calculator.dart';

class TelemetryAnalysisResult {
  final double? spm;
  final double? pitch;
  final double? roll;
  final int? pickInTimeMs;
  final double? pickOutPitch;
  final double? pickOutRoll;
  final int? pickOutTimeMs;

  const TelemetryAnalysisResult({
    this.spm,
    this.pitch,
    this.roll,
    this.pickInTimeMs,
    this.pickOutPitch,
    this.pickOutRoll,
    this.pickOutTimeMs,
  });
}

class AnalyzeTelemetryUseCase {
  /// Executes stroke rate and oar catch/finish rotation analysis.
  ///
  /// When [gravityAccelBuffer] is provided (raw accelerometer including gravity),
  /// it drives complementary-filter pitch/roll estimation while [accelBuffer]
  /// (linear/user acceleration) drives both SPM and gravity-free catch peak detection.
  TelemetryAnalysisResult execute({
    required List<AccelerometerData> accelBuffer,
    required List<GyroscopeData> gyroBuffer,
    required double pitchOffset,
    required double rollOffset,
    List<AccelerometerData>? gravityAccelBuffer,
  }) {
    if (accelBuffer.length < 50) {
      return const TelemetryAnalysisResult();
    }

    final accelData = List<AccelerometerData>.from(accelBuffer);
    final gyroData = List<GyroscopeData>.from(gyroBuffer);
    final hasSeparateGravity = gravityAccelBuffer != null && gravityAccelBuffer.length >= 50;
    final orientationAccelData =
        hasSeparateGravity ? List<AccelerometerData>.from(gravityAccelBuffer) : accelData;

    final spm = StrokeRateCalculator.calculateSPM(accelData);

    if (spm != null && spm > 0) {
      final strokes = CatchRotationCalculator.calculateStrokes(
        orientationAccelData,
        gyroData,
        spm,
        linearAccelData: hasSeparateGravity ? accelData : null,
      );

      if (strokes.isNotEmpty) {
        final lastStroke = strokes.last;
        return TelemetryAnalysisResult(
          spm: spm,
          pitch: lastStroke.pickIn.pitch - pitchOffset,
          roll: lastStroke.pickIn.roll - rollOffset,
          pickInTimeMs: lastStroke.pickIn.timestamp,
          pickOutPitch: lastStroke.pickOut != null ? lastStroke.pickOut!.pitch - pitchOffset : null,
          pickOutRoll: lastStroke.pickOut != null ? lastStroke.pickOut!.roll - rollOffset : null,
          pickOutTimeMs: lastStroke.pickOut?.timestamp,
        );
      }
      return TelemetryAnalysisResult(spm: spm);
    }

    return const TelemetryAnalysisResult();
  }
}
