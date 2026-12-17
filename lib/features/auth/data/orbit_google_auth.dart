import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'orbit_identity_client.dart';

/// Interactive identity proof only; Laravel remains the session authority.
/// Isolate Google auth from FCM and M5/M25 custom-token sessions.
abstract final class OrbitGoogleAuth {
  static Future<void>? _initialization;
  static bool _busy=false;
  static const projectId='orbit-app-4cb36';
  static const _webClientId='808882727956-0f60e1448i9ahsevgjj13covl6skmaqg.apps.googleusercontent.com';
  static const _iosClientId='808882727956-h26cjoef4gqf5il5r42pqqkacpd6n9d6.apps.googleusercontent.com';

  // Build-time rollback: --dart-define=ORBIT_GOOGLE_ANDROID_SERVER_EXCHANGE=false.
  // Only the login screen opts in; account linking and iOS retain their SDK flow.
  static bool get useAndroidServerExchange => Platform.isAndroid &&
      const bool.fromEnvironment('ORBIT_GOOGLE_ANDROID_SERVER_EXCHANGE',defaultValue:true);

  static Future<bool> authorize(Future<void> Function(String token) exchange,
      {bool androidServerExchange=false}) async {
    if(_busy)return false;
    if(!Platform.isAndroid&&!Platform.isIOS){
      throw OrbitIdentityException('Google sign-in is available on Android and iOS.');
    }
    _busy=true;
    final serverExchange=Platform.isAndroid&&androidServerExchange;
    FirebaseAuth? auth;
    final timer=Stopwatch()..start();
    void mark(String stage){
      debugPrint('[OrbitGoogleTiming] $stage: ${timer.elapsedMilliseconds} ms');
      timer.reset();
    }
    try{
      final app=Firebase.apps.where((a)=>a.name=='[DEFAULT]').firstOrNull
        ??await Firebase.initializeApp();
      if(app.options.projectId!=projectId){
        throw OrbitIdentityException('Orbit Firebase configuration does not match.');
      }
      if(!serverExchange){
        final isolated=Firebase.apps.where((a)=>a.name=='orbit-google-auth').firstOrNull
          ??await Firebase.initializeApp(name:'orbit-google-auth',options:app.options);
        auth=FirebaseAuth.instanceFor(app:isolated);
      }
      final google=GoogleSignIn.instance;
      await (_initialization??=google.initialize(
        clientId:Platform.isIOS?_iosClientId:null,serverClientId:_webClientId));
      mark('initialize');
      if(auth!=null)await auth.signOut();
      await google.signOut();
      mark('pre_sign_out');
      final account=await google.authenticate();
      mark('account_picker_including_user_selection');
      final googleToken=account.authentication.idToken;
      if(googleToken==null||googleToken.isEmpty){
        throw OrbitIdentityException('Google did not return an identity proof.');
      }
      if(serverExchange){
        mark('android_server_exchange_start');
        await exchange(googleToken);
        mark('orbit_exchange_and_secure_storage');
        return true;
      }
      final result=await auth!.signInWithCredential(GoogleAuthProvider.credential(idToken:googleToken));
      mark('firebase_credential');
      // This is a newly authenticated, isolated Firebase session. Its ID token
      // is already fresh; the backend still verifies auth_time and replay.
      final token=await result.user?.getIdToken();
      mark('firebase_id_token');
      if(token==null||token.isEmpty){
        throw OrbitIdentityException('Firebase could not verify your Google account.');
      }
      await exchange(token);
      mark('orbit_exchange_and_secure_storage');
      return true;
    } on GoogleSignInException catch(e){
      if(e.code==GoogleSignInExceptionCode.canceled)return false;
      throw OrbitIdentityException('Google sign-in could not be completed. Check your app configuration and try again.');
    } on FirebaseAuthException{
      throw OrbitIdentityException('Firebase could not verify Google sign-in. Please try again.');
    } on FirebaseException{
      throw OrbitIdentityException('Firebase is not configured for this app build.');
    } finally{
      mark('before_provider_cleanup');
      if(auth!=null){try{await auth.signOut();}catch(_){}}
      if(_initialization!=null){try{await GoogleSignIn.instance.signOut();}catch(_){}}
      mark('provider_cleanup');
      _busy=false;
    }
  }
}
