import 'package:flutter/material.dart';

import '../../../app/routing/app_routes.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../../circles/presentation/widgets/orbit_circle_confirmation.dart';

/// Reuse Orbit's approved confirmation popup and existing trusted-device
/// enrollment. Never replace a peer's pinned identity or approve a new device
/// automatically. All destructive actions require explicit confirmation.
Future<void> showOrbitMessagingDeviceRecovery(BuildContext context,
    {required String expectedOwner}) async {
  final identity=OrbitIdentityClient.instance;
  try {
    if(await identity.currentLocalSocialOwner()!=expectedOwner) {
      throw OrbitIdentityException('Messaging account changed.',401);
    }
    final current=await identity.trustedMediaDevice();
    if(!context.mounted)return;
    final confirmed=await showOrbitCircleConfirmation(
      context:context,
      title:'Recover secure messaging?',
      description:'This will sign you out, retire only this device registration and clear its local encrypted chat data. Messages and other private content encrypted to the old device keys may not be recoverable. Restore the previous keys instead if you have them. Sign in again to register this device. If you have another trusted device on this account, approve the new registration from that device. Other devices will not be signed out.',
      confirmLabel:'Re-register this device',
      destructive:true,
    );
    if(!confirmed||!context.mounted)return;
    await identity.reEnrollMessagingDevice(
      expectedOwner:expectedOwner,expectedDevice:current.id);
    if(context.mounted){
      Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.login,(_)=>false);
    }
  } catch (_) {
    if(context.mounted){
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content:Text('Device recovery could not be completed. Check your connection and sign-in status.')));
    }
  }
}
