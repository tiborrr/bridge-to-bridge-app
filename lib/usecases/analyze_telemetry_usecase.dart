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
  /// Roll differences are wrapped into `[-180, +180]` degrees.
  TelemetryAnalysisResult execute({
    required List<AccelerometerData> accelBuffer,
    required List<GyroscopeData> gyroBuffer,
    required double pitchOffset,
    required double rollOffset,
    List<AccelerometerData>? gravityAccelBuffer,
    LockedAxisCalibration? lockedAxis,
    bool detectCatchRotation = true,
  }) {
    if (accelBuffer.length < 50) {
      return const TelemetryAnalysisResult();
    }

    final accelData = List<AccelerometerData>.from(accelBuffer);
    final spm = StrokeRateCalculator.calculateSPM(accelData);

    if (spm == null || spm <= 0) {
      return const TelemetryAnalysisResult();
    }

    if (!detectCatchRotation) {
      return TelemetryAnalysisResult(spm: spm);
    }

    final gyroData = List<GyroscopeData>.from(gyroBuffer);
    final hasSeparateGravity = gravityAccelBuffer != null && gravityAccelBuffer.length >= 50;
    final orientationAccelData =
        hasSeparateGravity ? List<AccelerometerData>.from(gravityAccelBuffer) : accelData;

    final strokes = CatchRotationCalculator.calculateStrokes(
      orientationAccelData,
      gyroData,
      spm,
      linearAccelData: hasSeparateGravity ? accelData : null,
      lockedAxis: lockedAxis,
    );

    if (strokes.isNotEmpty) {
      final lastStroke = strokes.last;
      return TelemetryAnalysisResult(
        spm: spm,
        pitch: CatchRotationCalculator.wrapDegrees(lastStroke.pickIn.pitch - pitchOffset),
        roll: CatchRotationCalculator.wrapDegrees(lastStroke.pickIn.roll - rollOffset),
        pickInTimeMs: lastStroke.pickIn.timestamp,
        pickOutPitch: lastStroke.pickOut != null
            ? CatchRotationCalculator.wrapDegrees(lastStroke.pickOut!.pitch - pitchOffset)
            : null,
        pickOutRoll: lastStroke.pickOut != null
            ? CatchRotationCalculator.wrapDegrees(lastStroke.pickOut!.roll - rollOffset)
            : null,
        pickOutTimeMs: lastStroke.pickOut?.timestamp,
      );
    }
    return TelemetryAnalysisResult(spm: spm);
  }
}
