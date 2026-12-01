import 'dart:async';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'features/splash/domain/orbit_startup_resolver.dart';
import 'features/auth/data/orbit_identity_client.dart';
import 'features/config/data/orbit_public_config_runtime.dart';
import 'core/navigation/orbit_bottom_add_coordinator.dart';
import 'features/app_update/presentation/orbit_update_runtime.dart';
import 'features/connectivity/presentation/orbit_connectivity_runtime.dart';
import 'features/moments/data/orbit_m7_background_retry.dart';
import 'features/moments/data/orbit_capture_temp_files.dart';
import 'features/create/presentation/screens/orbit_create_sheet.dart';
import 'features/splash/presentation/screens/orbit_splash_gate.dart';
import 'features/messaging/data/orbit_messaging_cipher.dart';
import 'features/messaging/data/orbit_messaging_vodozemac_ffi.dart';
import 'features/messaging/data/orbit_messaging_vodozemac_cipher.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(OrbitM7BackgroundRetry.initialize());

  // No dart-defines or demo cipher fallback. A vetted source-reviewed mobile
  // release must explicitly approve and bundle the Apache vodozemac library
  // before enabling E2EE. No silent switch to the unaudited sealed-box proof.
  if(OrbitMessagingVodozemacCipher.releaseCertified||OrbitMessagingCipherRegistry.pilotBuild){
    final native=OrbitVodozemacNative.tryLoad();
    if(native!=null){
      final provider=OrbitMessagingVodozemacCipher(native:native);
      if(provider.independentlyVerified){
        OrbitMessagingCipherRegistry.instance.installReviewed(provider);
      }else{
        OrbitMessagingCipherRegistry.instance.installPilot(provider);
      }
    }
  }

  // One source of truth for the shared bottom-navigation + button.
  // Wherever the shared bottom bar is visible, + opens the Create sheet.
  OrbitBottomAddCoordinator.configure(OrbitCreateSheet.open);

  // Do not show the Update Available popup automatically at startup.
  // It remains available manually from:
  // Profile -> Settings -> Orbit Menu -> What's New.
  OrbitUpdateNavigatorObserver.autoCheckEnabled = false;

  // Avoid showing connectivity UI over the splash.
  OrbitConnectivityNavigatorObserver.autoMonitorEnabled = false;

  // Resolve session and load available account basics while splash is visible.
  // No Welcome/Get Started route is built before this future completes.
  unawaited(OrbitCaptureTempFiles().sweepInterrupted().catchError((Object _){}));
  final preparedApp = OrbitStartupResolver(
    OrbitIdentityClient.instance,
  ).resolve().then((startup) {
    // Resolve first-run state before reading public configuration; optional
    // presentation hints never delay or alter authenticated route selection.
    OrbitPublicConfigRuntime.instance.start();
    return OrbitApp(initialRoute:startup.route,
      startupAuthenticated:startup.authenticated);
  });

  runApp(
    OrbitSplashGate(
      displayDuration: Duration.zero,
      fadeDuration: Duration.zero,
      onSplashFinished: () {
        OrbitConnectivityNavigatorObserver.startMonitoringAfterStartup();
      },
      preparedChild: preparedApp,
      child: const OrbitApp(),
    ),
  );
}
