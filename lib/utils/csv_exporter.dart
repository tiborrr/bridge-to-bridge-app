import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/rowing_models.dart';
import '../proto/telemetry.pb.dart';
import 'result.dart';

class CsvExporter {
  static Future<Result<String, Exception>> exportSessionToCsv(String sessionId) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final files = directory.listSync().whereType<File>().toList();

      final chunkFiles = files.where((f) {
        final name = f.uri.pathSegments.last;
        return name.startsWith('race_${sessionId}_chunk_') && name.endsWith('.pb');
      }).toList();

      if (chunkFiles.isEmpty) {
        return Failure(Exception('Geen sensordata gevonden voor deze sessie.'));
      }

      chunkFiles.sort((a, b) {
        final aIndex =
            int.tryParse(a.uri.pathSegments.last.split('_chunk_')[1].split('.pb')[0]) ?? 0;
        final bIndex =
            int.tryParse(b.uri.pathSegments.last.split('_chunk_')[1].split('.pb')[0]) ?? 0;
        return aIndex.compareTo(bIndex);
      });

      final sb = StringBuffer();
      sb.writeln('timestamp,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z,latitude,longitude');

      int pointCount = 0;
      for (final file in chunkFiles) {
        final bytes = await file.readAsBytes();
        final chunk = RaceRecordingChunk.fromBuffer(bytes);

        for (final point in chunk.dataPoints) {
          sb.writeln(
              '${point.timestamp.toInt()},${point.accelX},${point.accelY},${point.accelZ},${point.gyroX},${point.gyroY},${point.gyroZ},${point.latitude},${point.longitude}');
          pointCount++;
        }
      }

      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/race_data_$sessionId.csv');
      await tempFile.writeAsString(sb.toString());

      // ignore: deprecated_member_use
      await Share.shareXFiles(
        [XFile(tempFile.path)],
        text: 'Sensordata voor race sessie $sessionId ($pointCount metingen)',
      );

      return Success('CSV geëxporteerd ($pointCount metingen)');
    } catch (e) {
      debugPrint('Failed to export CSV: $e');
      return Failure(Exception('Exporteren mislukt: $e'));
    }
  }

  /// Exports a list of race history summaries to a clean CSV file for coaching analysis.
  static Future<Result<String, Exception>> exportHistorySummaryToCsv(
    List<HistorySession> sessions,
  ) async {
    if (sessions.isEmpty) {
      return Failure(Exception('Geen runs om te exporteren.'));
    }
    try {
      final sb = StringBuffer();
      sb.writeln(
          'datum,traject,team,boottype,tijd,totaal_sec,gem_snelheid_kmu,tempo_500m,gem_spm,sync_score,wind,weer,notities');

      String esc(String? val) {
        final s = (val ?? '').replaceAll('"', '""');
        return '"$s"';
      }

      for (final s in sessions) {
        sb.writeln([
          esc(s.date.toIso8601String()),
          esc(s.segmentName),
          esc(s.teamName ?? ''),
          esc(s.boatType ?? ''),
          esc(s.timeStr),
          s.totalTimeSeconds?.toStringAsFixed(1) ?? '',
          s.averageSpeedKmh.toStringAsFixed(2),
          esc(s.pacePer500m),
          s.averageStrokeRate.toString(),
          s.syncScore?.toString() ?? '',
          esc(s.windConditions),
          esc(s.weatherConditions),
          esc(s.notes),
        ].join(','));
      }

      final tempDir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final tempFile = File('${tempDir.path}/brug_tot_brug_historie_$ts.csv');
      await tempFile.writeAsString(sb.toString());

      // ignore: deprecated_member_use
      await Share.shareXFiles(
        [XFile(tempFile.path)],
        text: 'Brug tot Brug historie (${sessions.length} runs)',
      );

      return Success('Historie CSV geëxporteerd (${sessions.length} runs)');
    } catch (e) {
      debugPrint('Failed to export history CSV: $e');
      return Failure(Exception('Exporteren historie mislukt: $e'));
    }
  }

  /// Exports a recorded GPS breadcrumb path to GPX XML.
  static Future<Result<String, Exception>> exportTrackToGpx({
    required List<LatLng> path,
    required String trackName,
  }) async {
    if (path.isEmpty) {
      return Failure(Exception('Geen GPS-track beschikbaar om te exporteren.'));
    }
    try {
      final sb = StringBuffer();
      sb.writeln('<?xml version="1.0" encoding="UTF-8"?>');
      sb.writeln('<gpx version="1.1" creator="BridgeToBridgeApp">');
      sb.writeln('  <trk>');
      sb.writeln('    <name>${trackName.replaceAll('&', '&amp;').replaceAll('<', '&lt;')}</name>');
      sb.writeln('    <trkseg>');
      for (final p in path) {
        sb.writeln('      <trkpt lat="${p.latitude}" lon="${p.longitude}"></trkpt>');
      }
      sb.writeln('    </trkseg>');
      sb.writeln('  </trk>');
      sb.writeln('</gpx>');

      final tempDir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final tempFile = File('${tempDir.path}/brug_tot_brug_track_$ts.gpx');
      await tempFile.writeAsString(sb.toString());

      // ignore: deprecated_member_use
      await Share.shareXFiles(
        [XFile(tempFile.path)],
        text: 'GPX Track: $trackName (${path.length} punten)',
      );

      return Success('GPX track geëxporteerd (${path.length} punten)');
    } catch (e) {
      debugPrint('Failed to export GPX: $e');
      return Failure(Exception('GPX exporteren mislukt: $e'));
    }
  }
}
