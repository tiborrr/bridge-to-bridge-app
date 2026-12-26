import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:fixnum/fixnum.dart';
import '../proto/telemetry.pb.dart';

class RecordedSessionInfo {
  final String sessionId;
  final DateTime recordedAt;
  final int chunkCount;
  final int totalBytes;

  const RecordedSessionInfo({
    required this.sessionId,
    required this.recordedAt,
    required this.chunkCount,
    required this.totalBytes,
  });

  String get formattedSize {
    if (totalBytes >= 1024 * 1024) {
      return '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(totalBytes / 1024).toStringAsFixed(0)} KB';
  }
}

class DataRecordingService {
  final Future<Directory> Function()? _directoryProvider;

  DataRecordingService({Future<Directory> Function()? directoryProvider})
      : _directoryProvider = directoryProvider;

  String? _currentSessionId;
  int _chunkIndex = 0;
  final List<SensorData> _buffer = [];
  Timer? _flushTimer;

  bool get isRecording => _currentSessionId != null;
  String? get currentSessionId => _currentSessionId;

  void startRecording(String sessionId) {
    if (isRecording) {
      stopRecording();
    }
    _currentSessionId = sessionId;
    _chunkIndex = 0;
    _buffer.clear();

    // Flush to disk every 30 seconds
    _flushTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _flushBuffer();
    });

    debugPrint('DataRecordingService: Started recording session $sessionId');
  }

  Future<void> stopRecording() async {
    if (!isRecording) return;

    _flushTimer?.cancel();
    _flushTimer = null;
    await _flushBuffer(); // Final flush

    debugPrint('DataRecordingService: Stopped recording session $_currentSessionId');
    _currentSessionId = null;
  }

  void addDataPoint({
    required int timestamp,
    required double accelX,
    required double accelY,
    required double accelZ,
    required double gyroX,
    required double gyroY,
    required double gyroZ,
    required double latitude,
    required double longitude,
  }) {
    if (!isRecording) return;

    final point = SensorData(
      timestamp: Int64(timestamp),
      accelX: accelX,
      accelY: accelY,
      accelZ: accelZ,
      gyroX: gyroX,
      gyroY: gyroY,
      gyroZ: gyroZ,
      latitude: latitude,
      longitude: longitude,
    );

    _buffer.add(point);

    // Safety fallback: if buffer gets too large between timer ticks
    if (_buffer.length > 5000) {
      _flushBuffer();
    }
  }

  Future<void> _flushBuffer() async {
    if (_buffer.isEmpty || _currentSessionId == null) return;

    final dataToWrite = List<SensorData>.from(_buffer);
    _buffer.clear();
    final currentIndex = _chunkIndex;
    _chunkIndex++;

    final chunk = RaceRecordingChunk(
      sessionId: _currentSessionId!,
      chunkIndex: currentIndex,
      dataPoints: dataToWrite,
    );

    try {
      final directory = _directoryProvider != null
          ? await _directoryProvider()
          : await getApplicationDocumentsDirectory();
      final fileName = 'race_${_currentSessionId}_chunk_$currentIndex.pb';
      final file = File('${directory.path}/$fileName');

      final bytes = chunk.writeToBuffer();
      await file.writeAsBytes(bytes);

      debugPrint(
          'DataRecordingService: Flushed chunk $currentIndex to disk (${dataToWrite.length} points)');
    } catch (e) {
      debugPrint('DataRecordingService: Error flushing chunk to disk: $e');
    }
  }

  /// Lists all recorded session IDs sorted newest-first.
  Future<List<String>> listRecordedSessions() async {
    final infos = await listRecordedSessionInfos();
    return infos.map((i) => i.sessionId).toList();
  }

  /// Lists recorded sessions with metadata (timestamp, chunk count, file size), sorted newest-first.
  Future<List<RecordedSessionInfo>> listRecordedSessionInfos() async {
    try {
      final directory = _directoryProvider != null
          ? await _directoryProvider()
          : await getApplicationDocumentsDirectory();
      final files = directory.listSync().whereType<File>();
      final grouped = <String, List<File>>{};

      for (final file in files) {
        final name = file.uri.pathSegments.last;
        if (name.startsWith('race_') && name.endsWith('.pb')) {
          final parts = name.split('_chunk_');
          if (parts.isNotEmpty) {
            final sessionId = parts[0].substring(5);
            grouped.putIfAbsent(sessionId, () => []).add(file);
          }
        }
      }

      final infos = <RecordedSessionInfo>[];
      for (final entry in grouped.entries) {
        final tsStr = entry.key.replaceFirst('session_', '');
        final tsMs = int.tryParse(tsStr);
        final recordedAt = tsMs != null
            ? DateTime.fromMillisecondsSinceEpoch(tsMs)
            : entry.value.first.lastModifiedSync();
        final totalBytes = entry.value.fold<int>(0, (sum, f) => sum + f.lengthSync());
        infos.add(RecordedSessionInfo(
          sessionId: entry.key,
          recordedAt: recordedAt,
          chunkCount: entry.value.length,
          totalBytes: totalBytes,
        ));
      }

      infos.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
      return infos;
    } catch (e) {
      debugPrint('Error listing sessions: $e');
      return [];
    }
  }

  /// Deletes all chunk files for a recorded local session.
  Future<bool> deleteSession(String sessionId) async {
    try {
      final directory = _directoryProvider != null
          ? await _directoryProvider()
          : await getApplicationDocumentsDirectory();
      final files = directory.listSync().whereType<File>();
      int deleted = 0;
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        if (name.startsWith('race_${sessionId}_chunk_') && name.endsWith('.pb')) {
          await file.delete();
          deleted++;
        }
      }
      return deleted > 0;
    } catch (e) {
      debugPrint('Error deleting recorded session $sessionId: $e');
      return false;
    }
  }
}
