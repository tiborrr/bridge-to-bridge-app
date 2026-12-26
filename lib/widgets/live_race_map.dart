import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/trajectory.dart';

/// Interactive live race map rendering the river trajectory, start/finish bridge lines,
/// real-time boat location, orientation heading, traveled breadcrumb trail, and map style switcher.
class LiveRaceMap extends StatefulWidget {
  final Trajectory trajectory;
  final LatLng? boatPosition;
  final double boatHeading;
  final double boatSpeedKmh;
  final List<LatLng> traveledPath;
  final Widget? topOverlay;
  final Widget? bottomOverlay;
  final bool autoFollowBoat;

  const LiveRaceMap({
    super.key,
    required this.trajectory,
    this.boatPosition,
    this.boatHeading = 0.0,
    this.boatSpeedKmh = 0.0,
    this.traveledPath = const [],
    this.topOverlay,
    this.bottomOverlay,
    this.autoFollowBoat = true,
  });

  @override
  State<LiveRaceMap> createState() => _LiveRaceMapState();
}

class _LiveRaceMapState extends State<LiveRaceMap> {
  late final MapController _mapController;
  bool _autoFollow = true;
  bool _satelliteView = false;
  bool _headingUp = false;

  @override
  void initState() {
    super.initState();
    _mapController = MapController();
    _autoFollow = widget.autoFollowBoat;
  }

  @override
  void didUpdateWidget(covariant LiveRaceMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_autoFollow && widget.boatPosition != null) {
      if (oldWidget.boatPosition == null ||
          oldWidget.boatPosition!.latitude != widget.boatPosition!.latitude ||
          oldWidget.boatPosition!.longitude != widget.boatPosition!.longitude) {
        _mapController.move(widget.boatPosition!, _mapController.camera.zoom);
        if (_headingUp) {
          _mapController.rotate(-widget.boatHeading);
        }
      }
    }
  }

  LatLng get _startCenter => widget.trajectory.startCenter;
  LatLng get _finishCenter => widget.trajectory.finishCenter;

  @override
  Widget build(BuildContext context) {
    final startP1 = LatLng(widget.trajectory.startNorthLat, widget.trajectory.startNorthLng);
    final startP2 = LatLng(widget.trajectory.startSouthLat, widget.trajectory.startSouthLng);

    final finishP1 = LatLng(widget.trajectory.finishNorthLat, widget.trajectory.finishNorthLng);
    final finishP2 = LatLng(widget.trajectory.finishSouthLat, widget.trajectory.finishSouthLng);

    final effectiveBoatPos = widget.boatPosition ?? _startCenter;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: effectiveBoatPos,
            initialZoom: 14.5,
            minZoom: 11.0,
            maxZoom: 18.0,
            onPositionChanged: (camera, hasGesture) {
              if (hasGesture && _autoFollow) {
                setState(() => _autoFollow = false);
              }
            },
          ),
          children: [
            // Map tiles: CartoDB Voyager (high river contrast) or Esri World Imagery (satellite)
            TileLayer(
              urlTemplate: _satelliteView
                  ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                  : 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
              subdomains: _satelliteView ? const [] : const ['a', 'b', 'c', 'd'],
              userAgentPackageName: 'com.bridgetobridge.app',
              tileProvider: NetworkTileProvider(),
            ),

            // Course Line connecting start and finish centers
            PolylineLayer(
              polylines: [
                // Planned ideal route line (high-visibility navy/cyan)
                Polyline(
                  points: [_startCenter, _finishCenter],
                  strokeWidth: 3.5,
                  color: _satelliteView
                      ? Colors.lightBlueAccent.withValues(alpha: 0.8)
                      : const Color(0xFF021C4B).withValues(alpha: 0.45),
                ),
                // Traveled Path (Breadcrumb trail)
                if (widget.traveledPath.length >= 2)
                  Polyline(
                    points: widget.traveledPath,
                    strokeWidth: 5.0,
                    color: const Color(0xFFF2994A),
                  ),
                // Start Bridge Gate
                Polyline(
                  points: [startP1, startP2],
                  strokeWidth: 6.0,
                  color: const Color(0xFF27AE60),
                ),
                // Finish Bridge Gate
                Polyline(
                  points: [finishP1, finishP2],
                  strokeWidth: 6.0,
                  color: const Color(0xFFD0021B),
                ),
              ],
            ),

            // Markers: Start, Finish, and Live Boat
            MarkerLayer(
              markers: [
                // Start Bridge Badge
                Marker(
                  point: _startCenter,
                  width: 120,
                  height: 44,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF27AE60),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [
                          BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2)),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.flag, color: Colors.white, size: 14),
                          SizedBox(width: 4),
                          Text(
                            'START',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Finish Bridge Badge
                Marker(
                  point: _finishCenter,
                  width: 120,
                  height: 44,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD0021B),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [
                          BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2)),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.sports_score, color: Colors.white, size: 14),
                          SizedBox(width: 4),
                          Text(
                            'FINISH',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // High-contrast Directional Boat Marker
                Marker(
                  point: effectiveBoatPos,
                  width: 90,
                  height: 84,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF021C4B),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFF2994A), width: 1.5),
                          ),
                          child: Text(
                            '${widget.boatSpeedKmh.toStringAsFixed(1)} km/u',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF021C4B),
                            border: Border.all(color: const Color(0xFFF2994A), width: 3),
                            boxShadow: const [
                              BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
                            ],
                          ),
                          child: Center(
                            child: Transform.rotate(
                              angle: widget.boatHeading * (3.141592653589793 / 180.0),
                              child: const Icon(
                                Icons.navigation,
                                color: Color(0xFFF2994A),
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),

        // Top Overlay (HUD telemetry)
        if (widget.topOverlay != null)
          Positioned(
            top: 12,
            left: 16,
            right: 16,
            child: widget.topOverlay!,
          ),

        // Right-side Map Controls (Heading-Up / Fit Course / Layer / Recenter / Zoom)
        // Positioned above bottom overlay & left-cleared from finish badge.
        Positioned(
          left: 12,
          bottom: widget.bottomOverlay != null ? 136 : 20,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FloatingActionButton.small(
                heroTag: 'heading_up',
                elevation: 3,
                backgroundColor: _headingUp ? const Color(0xFF047857) : Colors.white,
                foregroundColor: _headingUp ? Colors.white : const Color(0xFF021C4B),
                tooltip: _headingUp ? 'Noord boven' : 'Vaarrichting boven (koers)',
                onPressed: () {
                  setState(() {
                    _headingUp = !_headingUp;
                    _mapController.rotate(_headingUp ? -widget.boatHeading : 0.0);
                  });
                },
                child: Icon(_headingUp ? Icons.navigation : Icons.explore, size: 19),
              ),
              const SizedBox(height: 6),
              FloatingActionButton.small(
                heroTag: 'fit_course',
                elevation: 3,
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF021C4B),
                tooltip: 'Toon hele traject',
                onPressed: () {
                  setState(() => _autoFollow = false);
                  final bounds = LatLngBounds.fromPoints([
                    startP1,
                    startP2,
                    finishP1,
                    finishP2,
                    effectiveBoatPos,
                  ]);
                  _mapController.fitCamera(
                    CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(56)),
                  );
                },
                child: const Icon(Icons.fit_screen, size: 19),
              ),
              const SizedBox(height: 6),
              FloatingActionButton.small(
                heroTag: 'toggle_satellite',
                elevation: 3,
                backgroundColor: _satelliteView ? const Color(0xFF021C4B) : Colors.white,
                foregroundColor: _satelliteView ? Colors.white : const Color(0xFF021C4B),
                tooltip: _satelliteView ? 'Kaartweergave' : 'Satellietweergave',
                onPressed: () => setState(() => _satelliteView = !_satelliteView),
                child: Icon(_satelliteView ? Icons.map : Icons.satellite_alt, size: 19),
              ),
              const SizedBox(height: 6),
              FloatingActionButton.small(
                heroTag: 'recenter_map',
                elevation: 3,
                backgroundColor: _autoFollow ? const Color(0xFF047857) : Colors.white,
                foregroundColor: _autoFollow ? Colors.white : const Color(0xFF021C4B),
                tooltip: _autoFollow ? 'Boot volgen' : 'Centreer op boot',
                onPressed: () {
                  setState(() {
                    _autoFollow = !_autoFollow;
                    if (_autoFollow && widget.boatPosition != null) {
                      _mapController.move(widget.boatPosition!, _mapController.camera.zoom);
                    }
                  });
                },
                child: Icon(_autoFollow ? Icons.gps_fixed : Icons.my_location, size: 19),
              ),
              const SizedBox(height: 6),
              FloatingActionButton.small(
                heroTag: 'zoom_in',
                elevation: 3,
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF021C4B),
                tooltip: 'Inzoomen',
                onPressed: () {
                  _mapController.move(_mapController.camera.center, _mapController.camera.zoom + 1);
                },
                child: const Icon(Icons.add, size: 19),
              ),
              const SizedBox(height: 6),
              FloatingActionButton.small(
                heroTag: 'zoom_out',
                elevation: 3,
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF021C4B),
                tooltip: 'Uitzoomen',
                onPressed: () {
                  _mapController.move(_mapController.camera.center, _mapController.camera.zoom - 1);
                },
                child: const Icon(Icons.remove, size: 19),
              ),
            ],
          ),
        ),

        // Bottom Overlay (Progress / Action bar)
        if (widget.bottomOverlay != null)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: widget.bottomOverlay!,
          ),
      ],
    );
  }
}
