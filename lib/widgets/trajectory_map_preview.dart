import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/trajectory.dart';

class TrajectoryMapPreview extends StatelessWidget {
  final Trajectory trajectory;
  final double height;

  const TrajectoryMapPreview({super.key, required this.trajectory, this.height = 128});

  @override
  Widget build(BuildContext context) {
    final startP1 = LatLng(trajectory.startNorthLat, trajectory.startNorthLng);
    final startP2 = LatLng(trajectory.startSouthLat, trajectory.startSouthLng);
    final finishP1 = LatLng(trajectory.finishNorthLat, trajectory.finishNorthLng);
    final finishP2 = LatLng(trajectory.finishSouthLat, trajectory.finishSouthLng);

    final bounds = LatLngBounds.fromPoints([startP1, startP2, finishP1, finishP2]);

    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FlutterMap(
          options: MapOptions(
            initialCameraFit: CameraFit.bounds(
              bounds: bounds,
              padding: const EdgeInsets.all(20.0),
            ),
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
              subdomains: const ['a', 'b', 'c', 'd'],
              userAgentPackageName: 'com.bridgetobridge.app',
            ),
            PolylineLayer(
              polylines: [
                // Connecting river course line
                Polyline(
                  points: [trajectory.startCenter, trajectory.finishCenter],
                  color: const Color(0xFF021C4B).withValues(alpha: 0.45),
                  strokeWidth: 3.0,
                ),
                // Start line
                Polyline(
                  points: [startP1, startP2],
                  color: const Color(0xFF27AE60),
                  strokeWidth: 5.0,
                ),
                // Finish line
                Polyline(
                  points: [finishP1, finishP2],
                  color: const Color(0xFFD0021B),
                  strokeWidth: 5.0,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
