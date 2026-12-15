// Standalone developer diagnostic, not a production route.
// Same native application, key and SDK; no Orbit backend or private data.
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(body: SafeArea(child: _MapProbe())),
  ));
}

class _MapProbe extends StatelessWidget {
  const _MapProbe();
  @override
  Widget build(BuildContext context) => GoogleMap(
    initialCameraPosition: const CameraPosition(
      target: LatLng(31.5204, 74.3587), zoom: 12,
    ),
    myLocationEnabled: false,
    myLocationButtonEnabled: false,
    onMapCreated: (_) => debugPrint('Orbit isolated GoogleMap view created'),
  );
}
