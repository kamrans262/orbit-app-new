import '../../profile/data/orbit_profile_avatar_service.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'orbit_offline_profile_snapshot.dart';
import '../../circles/data/orbit_m5_firebase_change_source.dart';
import '../../realtime/data/orbit_realtime_runtime.dart';
import '../../presence/presentation/orbit_presence_runtime.dart';
import '../../media/data/orbit_media_outbox.dart';
import '../../moments/data/orbit_moment_offline_cache.dart';
import '../../moments/data/orbit_moment_capture_vault.dart';
import '../../moments/data/orbit_moment_intent_vault.dart';
import '../../moments/data/orbit_m7_background_retry.dart';
import '../../moments/data/orbit_moment_audience_memory.dart';
import '../../messaging/data/orbit_messaging_local_vault.dart';
import '../../relay/data/orbit_relay_vault.dart';
import '../../messaging/data/orbit_messaging_media_bridge.dart';
import '../../messaging/data/orbit_messaging_cipher.dart';
import '../../messaging/data/orbit_messaging_vodozemac_store.dart';
import '../../notifications/data/orbit_notification_push_runtime.dart';
import '../../plans/data/orbit_plan_pending_vault.dart';
import '../../plans/data/orbit_plan_offline_cache.dart';
import '../../sos/data/orbit_sos_repository.dart';
import '../../sos/data/orbit_sos_audio.dart';
import '../../moderation/data/orbit_moderation_repository.dart';

enum OrbitRestoreState { signedOut, authenticated, deviceRegistration, deletionPending, offlineProfile }

class OrbitIdentityException implements Exception {
  OrbitIdentityException(this.message, [this.statusCode, this.retryAfter]);
  final Duration? retryAfter;
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}


/// M6 key-material view is allowed only after a fresh trusted-device API read.
/// Never persist the private key in app preferences, logs or an upload request.
class OrbitMediaTrustedDevice {
  const OrbitMediaTrustedDevice({
    required this.id, required this.publicKey, required this.privateKey,
  });
  final String id;
  final List<int> publicKey;
  final List<int> privateKey;
}

/// Only consumer credentials live here; admin authentication is independent.
class OrbitIdentityClient {
  OrbitIdentityClient({http.Client? client, FlutterSecureStorage? storage})
      : _http = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage();

  static final OrbitIdentityClient instance = OrbitIdentityClient();
  static const _origin = 'https://indigo-caribou-178970.hostingersite.com/api/v1';
  static const _refreshKey = 'orbit.identity.refresh.v1';
  static const _idKey = 'orbit.identity.installation.v1';
  static const _publicKey = 'orbit.identity.public_key.v1';
  static const _privateKey = 'orbit.identity.private_key.v1';
  static const _userIdKey = 'orbit.identity.user_id.v1';
  static const _retainedMessagingOwnerKey = 'orbit.messaging.retained_owner.v1';
  static const _profileCacheKey = 'orbit.profile.encrypted_cache.v1';
  static const _friendsCacheKey = 'orbit.social.friends_snapshot.v1';
  static const _launchedKey = 'orbit.app.has_launched.v1';
  static const _circlesCacheKey = 'orbit.circles.read_only_snapshot.v1';
  static const _dashboardSafeKey = 'orbit.dashboard.safe_shell.v1';

  final http.Client _http;
  final FlutterSecureStorage _storage;
  String? _access;
  String? _billingAccessOwner;
  Future<void>? _pendingRefresh;
  Map<String, dynamic>? _startupProfile;
  Map<String, dynamic>? _startupNotifications;
  Map<String, dynamic>? _startupPrivacy;

  /// Preserve first-run state independently of sign-out. Legacy signed-in
  /// installations already have a device installation ID.
  Future<bool> hasLaunchedBefore() async =>
      await _storage.read(key: _launchedKey) == 'true' ||
      await _storage.read(key: _idKey) != null ||
      await _storage.read(key: _userIdKey) != null ||
      await _storage.read(key: _refreshKey) != null;

  Future<void> markLaunched() async =>
      _storage.write(key: _launchedKey, value: 'true');

  /// Warm only currently implemented API resources; Home does not yet have
  /// a live summary endpoint. Optional settings failures must not log out a
  /// freshly verified session or block launch.
  Future<void> preloadStartupData() async {
    Future<Map<String, dynamic>?> optional(
      Future<Map<String, dynamic>> Function() load,
    ) async {
      try {
        return await load();
      } on OrbitIdentityException catch (error) {
        if (error.statusCode == 401 || error.statusCode == 403 ||
            error.statusCode == 409) {
          rethrow;
        }
        return null;
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait<Map<String, dynamic>?>([
      optional(profile),
      optional(notificationPreferences),
      optional(privacyPreferences),
    ]).timeout(const Duration(seconds: 8), onTimeout: () =>
      <Map<String, dynamic>?>[null, null, null]);
    _startupProfile = results[0];
    _startupNotifications = results[1];
    _startupPrivacy = results[2];
  }

  // Ephemeral sign-up draft. Never stored on disk, sent to analytics or logs.
  String? _pendingSignupName;
  String? _pendingSignupPassword;
  String? get pendingSignupName => _pendingSignupName;

  void beginStandardSignup(String name, String password) {
    _pendingSignupName = name.trim();
    _pendingSignupPassword = password;
  }

  void abandonStandardSignup() {
    _pendingSignupName = null;
    _pendingSignupPassword = null;
  }

  void finishStandardSignup() {
    // Called only after password enrollment (when supplied) and profile save.
    abandonStandardSignup();
  }

  Future<void> completePendingPasswordEnrollment() async {
    final value = _pendingSignupPassword;
    if (value == null) return;
    // Only a fresh OTP session on a trusted registered device can enroll it.
    await _send('POST', '/me/password', protected: true,
        body: <String, Object?>{'password': value});
    _pendingSignupPassword = null;
  }

  Future<void> requestPasswordCode(String recipient, String password) async {
    await _send('POST', '/auth/password/otp/request',
        body: <String, Object?>{
          'recipient': recipient.trim(),
          'password': password,
        });
  }

  Future<String> get installationId async {
    final old = await _storage.read(key: _idKey);
    if (old != null && old.isNotEmpty) return old;
    final id = const Uuid().v4();
    await _storage.write(key: _idKey, value: id);
    return id;
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    bool protected = false,
    bool allowRetry = true,
    String? idempotencyKey,
  }) async {
    if (protected && _access == null) await refresh();
    final request = http.Request(method, Uri.parse('$_origin$path'))
      ..headers['Accept'] = 'application/json'
      ..headers['Content-Type'] = 'application/json';
    if (protected && _access != null) {
      request.headers['Authorization'] = 'Bearer $_access';
    }
    if (idempotencyKey != null) request.headers['Idempotency-Key'] = idempotencyKey;
    if (body != null) request.body = jsonEncode(body);
    late final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw OrbitIdentityException('Unable to connect to Orbit. Check your internet connection.');
    }
    if (protected && response.statusCode == 401 && allowRetry) {
      // Do not invalidate a freshly rotated session because of an older response.
      if (_access == null || request.headers['Authorization'] == 'Bearer $_access') {
        _access = null; _billingAccessOwner=null;
        await refresh();
      }
      return _send(method, path, body: body, protected: true, allowRetry: false,
        idempotencyKey: idempotencyKey);
    }
    Map<String, dynamic> json;
    try {
      final parsed = jsonDecode(response.body);
      json = parsed is Map ? Map<String, dynamic>.from(parsed) : <String, dynamic>{};
    } catch (_) {
      json = <String, dynamic>{};
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw OrbitIdentityException(
        json['message'] is String ? json['message'] as String : 'Orbit could not process this request.',
        response.statusCode,
        response.statusCode == 429
          ? Duration(seconds: (int.tryParse(response.headers['retry-after'] ?? '') ?? 60).clamp(1, 3600).toInt())
          : null,
      );
    }
    return json;
  }

  /// Public, presentation-only M1 hints. No bearer token, private user ID,
  /// country or cohort is invented. Existing installation UUID may be used
  /// for deterministic rollout; missing subject leaves partial rollout off.
  Future<Map<String,dynamic>> publicConfigBootstrap({
    required String platform,required String appVersion,
  }) async {
    final subject=await _storage.read(key:_idKey);
    final query=Uri(queryParameters:{
      'platform':platform,'app_version':appVersion,
      if(subject!=null && RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
      ).hasMatch(subject))'subject':subject,
    }).query;
    return _send('GET','/config/bootstrap?'+query);
  }

  Future<void> requestCode(String channel, String recipient,
      {String purpose = 'signup'}) async {
    await _send('POST', '/auth/otp/request', body: <String, Object?>{
      'channel': channel, 'recipient': recipient.trim(), 'purpose': purpose,
    });
  }

  Future<void> requestPasswordResetCode(String recipient) async {
    await _send('POST', '/auth/password/reset/request',
        body: <String, Object?>{'recipient': recipient.trim()});
  }

  Future<void> confirmPasswordReset(String recipient, String code, String password) async {
    await _send('POST', '/auth/password/reset/confirm',
        body: <String, Object?>{
          'recipient': recipient.trim(), 'code': code.trim(), 'password': password,
        });
  }

  Future<void> verifyCode(String channel, String recipient, String code,
      {String purpose = 'signup'}) async {
    final result = await _send('POST', '/auth/otp/verify', body: <String, Object?>{
      'channel': channel, 'recipient': recipient.trim(), 'code': code.trim(),
      'purpose': purpose,
      'device_public_id': await installationId,
      'platform': Platform.isIOS ? 'ios' : 'android',
      'device_name': Platform.isIOS ? 'My iPhone' : 'My Android',
    });
    await _storeTokens(Map<String, dynamic>.from(result['data'] as Map));
  }

  Future<void> exchangeGoogleToken(String token, {bool androidServerExchange = false}) async {
    final timer=Stopwatch()..start();
    final result=await _send('POST','/auth/google',body:<String,Object?>{
      'id_token':token,
      if(androidServerExchange) 'token_type':'google',
      'device_public_id':await installationId,
      'platform':Platform.isIOS?'ios':'android',
      'device_name':Platform.isIOS?'My iPhone':'My Android',
    });
    debugPrint('[OrbitGoogleTiming] laravel_google_exchange: ${timer.elapsedMilliseconds} ms');
    timer.reset();
    final data=Map<String,dynamic>.from(result['data'] as Map);
    abandonStandardSignup();
    await _storeTokens(data);
    debugPrint('[OrbitGoogleTiming] secure_session_storage: ${timer.elapsedMilliseconds} ms');
    if(data['profile_required']==true){
      _pendingSignupName=data['profile_name'] is String?data['profile_name'] as String:'';
    }
  }

  Future<void> linkGoogleToken(String token,String expectedUserId) async {
    await _send('POST','/me/identities/google',protected:true,
      body:<String,Object?>{'id_token':token,'expected_user_id':expectedUserId});
  }

  void _restoreGoogleProfile(Map<String,dynamic> response){
    final user=response['data'];
    if(user is Map&&user['verified_methods'] is List&&
       (user['verified_methods'] as List).contains('google')&&
       (user['username']==null||user['display_name']==null)){
      _pendingSignupName??=user['display_name'] is String?user['display_name'] as String:'';
    }
  }

  Future<void> _storeTokens(Map<String, dynamic> tokens) async {
    final access = tokens['access_token'];
    final refreshToken = tokens['refresh_token'];
    if (access is! String || refreshToken is! String) {
      throw OrbitIdentityException('Invalid session response.');
    }
    final user = tokens['user'];
    if (user is Map && user['id'] is String) {
      final nextUser = user['id'] as String;
      final lastUser = await _storage.read(key: _userIdKey);
      // A voluntary logout may retain only the same owner's encrypted chat
      // vault and ratchets. Purge before another account gets a session.
      final retainedOwner = await _storage.read(key: _retainedMessagingOwnerKey);
      if (retainedOwner != null && retainedOwner != nextUser) {
        await _purgeMessagingState(retainedOwner);
        await _storage.delete(key: _retainedMessagingOwnerKey);
      }
      if (lastUser != nextUser) {
        // M16: never carry a previous account's encrypted uncertain SOS
        // request/coordinates into another identity session.
        try { await OrbitSosPendingVault().clear(); } catch (_) {}
        try { await OrbitSosAudioVault.clear(); } catch (_) {}
        try { await OrbitModerationPendingVault().clearAll(); } catch (_) {}
        if(lastUser != null && lastUser.isNotEmpty) {
          try { await OrbitMediaOutbox().purge(lastUser); }
          catch (_) { /* Block cross-account access even if disk cleanup fails. */ }
          try { await OrbitMomentOfflineCache().purge(lastUser); }
          catch (_) { /* Never transfer stale offline previews to another user. */ }
          try { await OrbitMomentCaptureVault().purge(lastUser); }catch(_){}
          try { await OrbitMomentIntentVault().purge(lastUser); }catch(_){}
          try { await OrbitMomentAudienceMemory().purge(lastUser); }catch(_){}
          // A new account must never inherit the prior user's local chat keys.
          try { await OrbitRelayVault().purge(lastUser); }catch(_){}
          try { await OrbitMessagingLocalVault().purge(lastUser); }catch(_){}
          try { await OrbitMessagingCipherRegistry.instance.purge(lastUser); }catch(_){}
          // Independently wipe the OS-protected native ratchet snapshot even
          // when an app update has the E2EE release gate disabled and the
          // active cipher registry is therefore unconfigured.
          try { await OrbitVodozemacStateStore().purgeOwner(lastUser); }catch(_){}
        }
        OrbitProfileAvatarService.instance.clear();
        await OrbitRealtimeRuntime.instance.stop();
        await OrbitPresenceRuntime.instance.stop();
        await OrbitM5FirebaseChangeSource.instance.stop();
        _startupProfile = null;
        _startupNotifications = null;
        _startupPrivacy = null;
        await _storage.delete(key: _profileCacheKey);
        await _storage.delete(key: _friendsCacheKey);
        if(lastUser != null && lastUser.isNotEmpty) {
          await _storage.delete(key: 'orbit.ping.pending.v1.$lastUser');
          await _storage.delete(key: 'orbit.ping.replykeys.v1.$lastUser');
          await _storage.delete(key: 'orbit.checkin.pending.v1.$lastUser');
          await _storage.delete(key: 'orbit.checkin.audience.v1.$lastUser');
        }
    await _storage.delete(key: _circlesCacheKey);
    await _storage.delete(key: _dashboardSafeKey);
      }
      await _storage.write(key: _userIdKey, value: nextUser);
      await _storage.delete(key: _retainedMessagingOwnerKey);
    }
    await _storage.write(key: _refreshKey, value: refreshToken);
    _billingAccessOwner=user is Map&&user['id'] is String?user['id'] as String:null;
    _access = access;
  }

  Future<void> refresh() async {
    if (_pendingRefresh != null) return _pendingRefresh;
    final current = _refreshCore();
    _pendingRefresh = current;
    try {
      await current;
    } finally {
      _pendingRefresh = null;
    }
  }

  Future<void> _refreshCore() async {
    final token = await _storage.read(key: _refreshKey);
    if (token == null) throw OrbitIdentityException('Please sign in.', 401);
    try {
      final response = await _send('POST', '/auth/refresh',
          body: <String, Object?>{'refresh_token': token});
      await _storeTokens(Map<String, dynamic>.from(response['data'] as Map));
    } on OrbitIdentityException catch (error) {
      if (error.statusCode == 401) await clearSession();
      rethrow;
    }
  }

  /// Validate the server session, including trust and registration state, at boot.
  /// An expired or revoked token cannot take the user to the authenticated home.
  Future<OrbitRestoreState> restoreSession() => _verifySession(rotate:true);

  /// Call only after a successful Google exchange. /me still authenticates
  /// the new access token and enforces registration, approval and deletion.
  /// Normal startup and reconnect continue to rotate the refresh token.
  Future<OrbitRestoreState> verifyFreshGoogleSession() => _verifySession(rotate:false);

  Future<OrbitRestoreState> _verifySession({required bool rotate}) async {
    try {
      final token = await _storage.read(key: _refreshKey);
      if (token == null || token.isEmpty) return OrbitRestoreState.signedOut;
      if(rotate || _access==null)await refresh();
      final timer=Stopwatch()..start();
      _restoreGoogleProfile(await currentUser());
      if(!rotate)debugPrint('[OrbitGoogleTiming] verified_profile: ${timer.elapsedMilliseconds} ms');
      return OrbitRestoreState.authenticated;
    } on OrbitIdentityException catch (error) {
      if (error.statusCode == 403) {
        return OrbitRestoreState.deviceRegistration;
      }
      if (error.statusCode == 409 && error.message.contains('pending deletion')) {
        return OrbitRestoreState.deletionPending;
      }
      if (error.statusCode == 401) {
        await clearSession();
        return OrbitRestoreState.signedOut;
      }
      // Server denial (403/409/422) must never grant any offline access.
      // Only network failures or temporary 5xx may show the one-hour,
      // read-only cached profile; never unlock the authenticated Home.
      if (error.statusCode == null || error.statusCode! >= 500) {
        // Keep the refresh token. The offline screen offers retry even when
        // there is no eligible encrypted profile snapshot to show.
        return OrbitRestoreState.offlineProfile;
      }
      return OrbitRestoreState.signedOut;
    } catch (_) {
      // Storage failures or malformed cache never unlock Home.
      return OrbitRestoreState.signedOut;
    }
  }

  Future<List<Map<String, dynamic>>> sessions() async {
    final response = await _send('GET', '/me/sessions', protected: true);
    return (response['data'] as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }

  Future<void> revokeSession(String id) async {
    await _send('DELETE', '/me/sessions/$id', protected: true);
  }

  Future<void> signOutAll() async {
    await OrbitRealtimeRuntime.instance.stop(disconnect:true);
    try {
      await _send('POST', '/auth/logout-all', body: <String, Object?>{},
          protected: true);
    } finally {
      await clearSession();
    }
  }

  /// Submit a server-side privacy erasure request. The backend acknowledges a
  /// request, not final deletion, so the user-facing copy must reflect that.
  Future<void> requestDeletion() async {
    await _send('POST', '/me/deletion-request',
        body: <String, Object?>{'confirm': true}, protected: true);
    await clearSession();
  }

  Future<Map<String, dynamic>> deletionStatus() async {
    final result = await _send('GET', '/me/deletion-status', protected: true);
    return Map<String, dynamic>.from(result['data'] as Map);
  }

  Future<void> cancelDeletion() async {
    await _send('POST', '/me/deletion-cancel', protected: true,
        body: <String, Object?>{'confirm': true});
  }

  Future<void> _purgeMessagingState(String owner) async {
    await OrbitMessagingLocalVault().purge(owner);
    await OrbitMessagingCipherRegistry.instance.purge(owner);
    await OrbitVodozemacStateStore().purgeOwner(owner);
  }

  Future<void> clearSession({bool preserveMessagingIdentity = false}) async {
    OrbitProfileAvatarService.instance.clear();
    await OrbitRealtimeRuntime.instance.stop();
    // Stop notification listeners before deleting this account's credentials.
    // No recursive HTTP unregister during a 401/session teardown.
    await OrbitNotificationPushRuntime.instance.stop(unregister:false);
    // Erase encrypted pending Plan intents at every logout, revocation or
    // identity switch. This must not rely on a Plans screen being mounted.
    try { await OrbitPlanPendingVault().clear(); } catch (_) {}
    try { await OrbitPlanOfflineCache().clear(); } catch (_) {}
    try { await OrbitSosPendingVault().clear(); } catch (_) {}
    try { await OrbitSosAudioVault.clear(); } catch (_) {}
    try { await OrbitModerationPendingVault().clearAll(); } catch (_) {}
    final oldMediaOwner=await _storage.read(key:_userIdKey);
    final retainedOwner=await _storage.read(key:_retainedMessagingOwnerKey);
    final keepMessaging=preserveMessagingIdentity && oldMediaOwner!=null && oldMediaOwner.isNotEmpty;
    if (retainedOwner!=null && (!keepMessaging || retainedOwner!=oldMediaOwner)) {
      await _purgeMessagingState(retainedOwner);
      await _storage.delete(key:_retainedMessagingOwnerKey);
    }
    if (keepMessaging) {
      await _storage.write(key:_retainedMessagingOwnerKey,value:oldMediaOwner);
    }
    await OrbitM5FirebaseChangeSource.instance.stop();
    if(oldMediaOwner != null && oldMediaOwner.isNotEmpty) {
      try { await OrbitMediaOutbox().purge(oldMediaOwner); }
      catch (_) { /* Session revocation proceeds even if storage is unavailable. */ }
      try { await OrbitMomentOfflineCache().purge(oldMediaOwner); }
      catch (_) { /* Local secure read keys are best-effort purged on logout. */ }
      try { await OrbitMomentCaptureVault().purge(oldMediaOwner); }catch(_){}
      try { await OrbitMomentIntentVault().purge(oldMediaOwner); }catch(_){}
      await OrbitM7BackgroundRetry.cancel();
      try { await OrbitMomentAudienceMemory().purge(oldMediaOwner); }catch(_){}
      // Account-bound media keys, encrypted resumable uploads and temporary
      // clear playback previews must never survive a logout.
      try { await OrbitMessagingMediaBridge.purgePendingForOwner(oldMediaOwner); }
      catch (_) { /* Best effort private artifact cleanup. */ }
      try { await OrbitRelayVault().purge(oldMediaOwner); }catch(_){}
      // Ordinary confirmed sign-out preserves the encrypted device-bound
      // chat vault and ratchet together; other security teardown paths wipe
      // them. The owner marker prevents retention across account switches.
      if (!keepMessaging) {
        try { await OrbitMessagingLocalVault().purge(oldMediaOwner); }catch(_){}
        try { await OrbitMessagingCipherRegistry.instance.purge(oldMediaOwner); }catch(_){}
        try { await OrbitVodozemacStateStore().purgeOwner(oldMediaOwner); }catch(_){}
      }
    }
    abandonStandardSignup();
    _access = null; _billingAccessOwner=null;
    _startupProfile = null;
    _startupNotifications = null;
    _startupPrivacy = null;
    await _storage.delete(key: _refreshKey);
    await _storage.delete(key: _userIdKey);
    await _storage.delete(key: _profileCacheKey);
    await _storage.delete(key: _friendsCacheKey);
    if(oldMediaOwner != null && oldMediaOwner.isNotEmpty) {
      await _storage.delete(key: 'orbit.ping.pending.v1.$oldMediaOwner');
      await _storage.delete(key: 'orbit.ping.replykeys.v1.$oldMediaOwner');
      await _storage.delete(key: 'orbit.checkin.pending.v1.$oldMediaOwner');
      await _storage.delete(key: 'orbit.checkin.audience.v1.$oldMediaOwner');
    }
    await _storage.delete(key: _circlesCacheKey);
    await _storage.delete(key: _dashboardSafeKey);
  }

  Future<void> signOut() async {
    await OrbitRealtimeRuntime.instance.stop(disconnect:true);
    var confirmed=false;
    try {
      await _send('POST', '/auth/logout', body: <String, Object?>{}, protected: true);
      confirmed=true;
    } finally {
      await clearSession(preserveMessagingIdentity:confirmed);
    }
  }

  /// Explicit recovery only: retire the affected trusted device, then use
  /// normal login and fresh registration. Never rotate another device's keys
  /// or approve the new installation without the existing server trust flow.
  Future<void> reEnrollMessagingDevice({required String expectedOwner,
      required String expectedDevice}) async {
    if (await currentLocalSocialOwner()!=expectedOwner) {
      throw OrbitIdentityException('Messaging account changed.',401);
    }
    final current=await trustedMediaDevice();
    if (current.id!=expectedDevice || await currentLocalSocialOwner()!=expectedOwner) {
      throw OrbitIdentityException('Trusted device changed. Review recovery again.',409);
    }
    await _send('DELETE','/me/devices/${Uri.encodeComponent(current.id)}',
      protected:true,allowRetry:false);
    // Retire only this installation. Other trusted devices and their
    // encryption keys are untouched. A new login must establish trust again.
    await _storage.delete(key:_publicKey);
    await _storage.delete(key:_privateKey);
    await _storage.write(key:_idKey,value:const Uuid().v4());
    await clearSession();
  }


  Future<OrbitMediaTrustedDevice> trustedMediaDevice() async {
    final owner=await currentLocalSocialOwner();
    if(owner==null)throw OrbitIdentityException('Sign in before accessing encrypted media.',401);
    // Always validate the live server trust state. An offline profile or stale
    // cached device record can never authorize an encrypted media action.
    final live=await devices();
    Map<String,dynamic>? active;
    for(final d in live){
      if(d['is_current']==true && d['trust_state']=='trusted' &&
         d['revoked_at']==null && d['key_registered']==true){
        active=d; break;
      }
    }
    if(active==null)throw OrbitIdentityException('Trusted device required.',403);
    final public=await _storage.read(key:_publicKey);
    final private=await _storage.read(key:_privateKey);
    if(public==null || private==null){
      throw OrbitIdentityException('Device encryption key is unavailable.',403);
    }
    late final List<int> pubBytes;
    late final List<int> privateBytes;
    try {
      pubBytes=base64Decode(public);
      privateBytes=base64Decode(private);
    } catch (_) {
      throw OrbitIdentityException('Device encryption key is invalid.',403);
    }
    if(pubBytes.length!=32 || privateBytes.length!=32){
      throw OrbitIdentityException('Device encryption key is invalid.',403);
    }
    return OrbitMediaTrustedDevice(id:active['id'] as String,
      publicKey:pubBytes,privateKey:privateBytes);
  }

  Future<bool> registerDevice() async {
    var publicKey = await _storage.read(key: _publicKey);
    if (publicKey == null) {
      final keys = await X25519().newKeyPair();
      final public = await keys.extractPublicKey();
      final private = await keys.extractPrivateKeyBytes();
      // Stored in OS-backed secure storage; non-exportable hardware keys are a later
      // security gate for launch E2EE, not claimed by this integration.
      await _storage.write(key: _privateKey, value: base64Encode(private));
      publicKey = base64Encode(public.bytes);
      await _storage.write(key: _publicKey, value: publicKey);
    }
    final response = await _send('POST', '/devices/register', protected: true,
        body: <String, Object?>{'public_key': publicKey});
    final record = Map<String, dynamic>.from(response['data'] as Map);
    if (record['trust_state'] == 'pending') {
      throw OrbitIdentityException(
        'Device registered. Waiting for approval from another trusted device.', 403);
    }
    return record['trust_state'] == 'trusted';
  }

  /// Two separate factors on a fresh pending-device session: account password
  /// and a new OTP bound to purpose device_recovery.
  Future<void> requestDeviceRecoveryCode(String recipient, String password) async {
    await _send('POST', '/devices/recovery/request', protected: true,
      body: <String, Object?>{
        'recipient': recipient.trim(),
        'password': password,
      });
  }

  Future<void> completeDeviceRecovery(
    String recipient, String password, String code,
  ) async {
    await _send('POST', '/devices/recovery/complete', protected: true,
      body: <String, Object?>{
        'recipient': recipient.trim(),
        'password': password,
        'code': code.trim(),
        'confirm_revoke_others': true,
      });
    // Never declare Home trusted until server reflects the state change.
    if (!await checkDeviceApproval()) {
      throw OrbitIdentityException('Device recovery could not be verified.');
    }
  }

  /// Pending devices may check their own status without access to account data.
  Future<bool> checkDeviceApproval() async {
    final response = await _send('GET', '/devices/registration-status',
        protected: true);
    final data = Map<String, dynamic>.from(response['data'] as Map);
    return data['key_registered'] == true && data['trust_state'] == 'trusted';
  }

  /// Explicit, read-only offline preview. Requires an existing local session,
  /// matching user identity and a fresh OS-secure-storage snapshot.
  /// This does NOT verify current server-side trust or revocation.
  Future<Map<String, dynamic>?> cachedProfileForOffline() async {
    final refreshToken = await _storage.read(key: _refreshKey);
    final owner = await _storage.read(key: _userIdKey);
    final encryptedJson = await _storage.read(key: _profileCacheKey);
    return OrbitOfflineProfileSnapshot.read(
      encryptedJson,
      owner: owner,
      sessionPresent: refreshToken != null && refreshToken.isNotEmpty,
      now: DateTime.now(),
    );
  }

  /// Profile-only encrypted cache, owned by the most recently verified user.
  /// Offline reads are clearly flagged; privacy and consent are never cached as
  /// authorization, and all writes must still reach the server.
  Future<Map<String, dynamic>> profile() async {
    final prefetched = _startupProfile;
    if (prefetched != null) {
      _startupProfile = null;
      return prefetched;
    }
    try {
      final result = await _send('GET', '/me/profile', protected: true);
      final data = Map<String, dynamic>.from(result['data'] as Map);
      final owner = await _storage.read(key: _userIdKey);
      if (owner != null && owner == data['id']) {
        // OS-backed secure storage, no credentials or sensitive preferences.
        await _storage.write(
          key: _profileCacheKey,
          value: OrbitOfflineProfileSnapshot.encode(data, DateTime.now()),
        );
      }
      return data;
    } on OrbitIdentityException catch (error) {
      // Device approval, deletion, suspension, logout or server rejection
      // cannot fall back to an offline "authorized" session.
      if (error.statusCode != null && error.statusCode! < 500) rethrow;
      final cached = await cachedProfileForOffline();
      if (cached == null) rethrow;
      return cached;
    }
  }

  Future<Map<String, dynamic>> saveProfile(
    String name,
    String username, {
    String? bio,
    String? avatarMediaId,
    String? profilePhotoBase64,
  }) async {
    final result = await _send('PATCH', '/me/profile', protected: true,
        body: <String, Object?>{
          'display_name': name.trim(),
          'username': username.trim(),
          if (bio != null) 'bio': bio.trim(),
          if (avatarMediaId != null) 'avatar_media_id': avatarMediaId,
          if (profilePhotoBase64 != null) 'profile_photo_base64': profilePhotoBase64,
        });
    _startupProfile = null;
    await _storage.delete(key: _profileCacheKey);
    return Map<String, dynamic>.from(result['data'] as Map);
  }

  Future<Map<String, dynamic>> notificationPreferences() async {
    final prefetched = _startupNotifications;
    if (prefetched != null) {
      _startupNotifications = null;
      return prefetched;
    }
    final result = await _send('GET', '/me/preferences/notifications', protected: true);
    return Map<String, dynamic>.from(result['data'] as Map);
  }

  Future<Map<String, dynamic>> saveNotificationPreferences(
      Map<String, Object?> values) async {
    _startupNotifications = null;
    final result = await _send('PATCH', '/me/preferences/notifications',
        protected: true, body: values);
    return Map<String, dynamic>.from(result['data'] as Map);
  }

  Future<Map<String, dynamic>> privacyPreferences() async {
    final prefetched = _startupPrivacy;
    if (prefetched != null) {
      _startupPrivacy = null;
      return prefetched;
    }
    final result = await _send('GET', '/me/preferences/privacy', protected: true);
    return Map<String, dynamic>.from(result['data'] as Map);
  }

  Future<Map<String, dynamic>> savePrivacyPreferences(
      Map<String, Object?> values) async {
    _startupPrivacy = null;
    final result = await _send('PATCH', '/me/preferences/privacy',
        protected: true, body: values);
    return Map<String, dynamic>.from(result['data'] as Map);
  }

  /// All M4 social requests share the verified Orbit bearer token, refresh,
  /// trust/deletion denial and 20-second timeout; no second HTTP stack.
  /// Owner-bound OS-secure-storage access. Only call after a verified,
  /// trusted, server-authorized Friends read. It cannot unlock offline Home.
  Future<String?> currentLocalSocialOwner() async {
    final token = await _storage.read(key: _refreshKey);
    if (token == null || token.isEmpty) return null;
    return _storage.read(key: _userIdKey);
  }

  Future<void> storeFriendsSnapshot(String owner, String payload) async {
    if (await currentLocalSocialOwner() != owner) return;
    await _storage.write(key: _friendsCacheKey, value: payload);
  }

  Future<String?> readFriendsSnapshot() async {
    if (await currentLocalSocialOwner() == null) return null;
    return _storage.read(key: _friendsCacheKey);
  }

  Future<void> clearFriendsSnapshot() => _storage.delete(key: _friendsCacheKey);

  /// OS-protected, account-bound SAFE SHELL; never a resource authorization.
  /// Only store the signed-in viewer's own name, never others or ciphertext.
  Future<void> storeDashboardSafeShell(String owner, String name) async {
    if (await currentLocalSocialOwner() != owner) return;
    await _storage.write(key: _dashboardSafeKey, value: jsonEncode({
      'owner':owner,'name':name,
      'saved_at':DateTime.now().toUtc().toIso8601String(),
    }));
  }

  Future<String?> readDashboardSafeName() async {
    final owner=await currentLocalSocialOwner();
    if (owner==null) return null;
    final raw=await _storage.read(key:_dashboardSafeKey);
    if(raw==null) return null;
    try {
      final v=jsonDecode(raw);
      if(v is! Map || v['owner']!=owner || v['name'] is! String) return null;
      final saved=DateTime.tryParse(v['saved_at'] as String? ?? '');
      if(saved==null || saved.isAfter(DateTime.now()) ||
          DateTime.now().difference(saved)>const Duration(hours:24)) return null;
      return v['name'] as String;
    } catch (_) { return null; }
  }

  Future<void> clearDashboardSafeShell() =>
      _storage.delete(key:_dashboardSafeKey);

  /// M5 cached only sanitized Circle names and IDs, never membership lists,
  /// privacy grants, access tokens, location or invitation credentials.
  Future<void> storeCirclesSnapshot(String owner, String payload) async {
    if (await currentLocalSocialOwner() != owner) return;
    await _storage.write(key: _circlesCacheKey, value: payload);
  }

  Future<String?> readCirclesSnapshot() async {
    if (await currentLocalSocialOwner() == null) return null;
    return _storage.read(key: _circlesCacheKey);
  }

  Future<void> clearCirclesSnapshot() =>
      _storage.delete(key: _circlesCacheKey);


  /// M20 private static ad creative: signed URL *and* trusted-device bearer.
  /// Uses only the current Orbit API origin; redirects are prohibited.
  Future<Uint8List> advertisingAsset(String signedUrl,{
    int maxBytes=4*1024*1024,bool retry=true,
  }) async {
    final uri=Uri.tryParse(signedUrl),base=Uri.parse(_origin);
    final valid=uri!=null&&uri.scheme=='https'&&uri.origin==base.origin
        &&uri.userInfo.isEmpty&&!uri.hasFragment
        &&RegExp(r'^/api/v1/ads/creatives/[0-9a-fA-F-]{36}/asset$')
          .hasMatch(uri.path)
        &&uri.queryParameters['decision']!=null
        &&uri.queryParameters['expires']!=null
        &&uri.queryParameters['signature']!=null;
    if(!valid||maxBytes<1||maxBytes>4*1024*1024){
      throw ArgumentError.value(signedUrl,'signedUrl','Unsafe ad asset URL');
    }
    if(_access==null)await refresh();
    final request=http.Request('GET',uri)
      ..followRedirects=false
      ..headers['Accept']='image/png,image/jpeg,image/webp';
    if(_access!=null)request.headers['Authorization']='Bearer $_access';
    late final http.StreamedResponse response;
    try{
      response=await _http.send(request).timeout(const Duration(seconds:20));
    }catch(_){
      throw OrbitIdentityException('Sponsored image unavailable.');
    }
    if(response.statusCode==401&&retry){
      await response.stream.drain<void>();
      _access=null;
      await refresh();
      return advertisingAsset(signedUrl,maxBytes:maxBytes,retry:false);
    }
    final mime=(response.headers['content-type']??'')
      .split(';').first.trim().toLowerCase();
    if(response.statusCode!=200||
       !const <String>['image/jpeg','image/png','image/webp'].contains(mime)||
       (response.contentLength??0)>maxBytes){
      await response.stream.drain<void>();
      throw OrbitIdentityException('Sponsored image access denied.',response.statusCode);
    }
    final buffer=BytesBuilder(copy:false);
    var count=0;
    try{
      await for(final part in response.stream.timeout(const Duration(seconds:20))){
        count+=part.length;
        if(count>maxBytes){
          throw OrbitIdentityException('Sponsored image exceeds safe limits.',413);
        }
        buffer.add(part);
      }
    }on OrbitIdentityException{
      rethrow;
    }catch(_){
      throw OrbitIdentityException('Sponsored image transfer interrupted.');
    }
    if(count==0)throw const FormatException('Empty sponsored image.');
    return buffer.toBytes();
  }

  /// Fetch/submit *only* binary ciphertext through the authenticated Orbit
  /// API. No refresh token, access token or media key is sent to an external
  /// storage URL. Bound to a maximum response to avoid device memory attacks.
  Future<Uint8List> mediaBinaryRequest(String method,String path,{
    Uint8List? body, Map<String,String> headers=const {},
    int maxResponseBytes=27*1024*1024, bool retry=true,
  }) async {
    if(!path.startsWith('/media/') || path.startsWith('//') ||
       path.contains('..') || path.contains('://') ||
       !['GET','PUT'].contains(method)) {
      throw ArgumentError.value(path,'path','Unsafe private-media API route');
    }
    if(_access==null)await refresh();
    final request=http.Request(method,Uri.parse('$_origin$path'));
    request.headers['Accept']='application/octet-stream';
    if(_access!=null)request.headers['Authorization']='Bearer $_access';
    request.headers.addAll(headers);
    if(body!=null) {
      if(body.length>1024*1024)throw ArgumentError('Private media chunk too large.');
      request.headers['Content-Type']='application/octet-stream';
      request.bodyBytes=body;
    }
    late final http.StreamedResponse response;
    try {
      response=await _http.send(request).timeout(const Duration(seconds:90));
    } catch (_) {
      throw OrbitIdentityException('Unable to transfer encrypted media.');
    }
    if(response.statusCode==401 && retry) {
      await response.stream.drain<void>();
      _access=null;
      await refresh();
      return mediaBinaryRequest(method,path,body:body,headers:headers,
          maxResponseBytes:maxResponseBytes,retry:false);
    }
    final buffered=BytesBuilder(copy:false);
    var total=0;
    try {
      await for(final chunk in response.stream.timeout(
          const Duration(seconds:90))) {
        total+=chunk.length;
        if(total>maxResponseBytes)throw OrbitIdentityException(
            'Encrypted media response exceeded safe limits.',413);
        buffered.add(chunk);
      }
    } catch (_) {
      throw OrbitIdentityException('Encrypted media transfer was interrupted.');
    }
    if(response.statusCode<200 || response.statusCode>=300) {
      throw OrbitIdentityException('Encrypted media transfer was denied.',
          response.statusCode);
    }
    return buffered.toBytes();
  }

  /// Stream authenticated PRIVATE ciphertext to an app-owned temporary
  /// file. Unlike mediaBinaryRequest, memory use is bounded by one network
  /// chunk; no bearer token is ever sent to a signed storage URL.
  /// A partial file is deleted on an interruption or response-size failure.
  Future<int> mediaBinaryDownloadToFile(String path,{
    required File destination,int maxResponseBytes=251*1024*1024,
    bool retry=true,
  }) async {
    if(!path.startsWith('/media/') ||path.startsWith('//') ||
       path.contains('..') ||path.contains('://') ||
       maxResponseBytes<=0 ||maxResponseBytes>251*1024*1024){
      throw ArgumentError.value(path,'path','Unsafe private ciphertext download');
    }
    if(_access==null)await refresh();
    final request=http.Request('GET',Uri.parse('$_origin$path'));
    request.followRedirects=false;
    request.headers['Accept']='application/octet-stream';
    if(_access!=null)request.headers['Authorization']='Bearer $_access';
    late final http.StreamedResponse response;
    try{
      response=await _http.send(request).timeout(const Duration(seconds:90));
    }catch(_){
      throw OrbitIdentityException('Private encrypted download unavailable.');
    }
    if(response.statusCode==401 && retry){
      await response.stream.drain<void>();
      _access=null;
      await refresh();
      return mediaBinaryDownloadToFile(path,destination:destination,
        maxResponseBytes:maxResponseBytes,retry:false);
    }
    if(response.statusCode!=200 ||
       (response.contentLength??0)>maxResponseBytes){
      await response.stream.drain<void>();
      throw OrbitIdentityException('Private ciphertext download denied.',
        response.statusCode);
    }
    if(await destination.exists()){
      await response.stream.drain<void>();
      throw StateError('Private ciphertext destination already exists.');
    }
    final output=await destination.open(mode:FileMode.write);
    var total=0;
    var completed=false;
    try{
      await for(final chunk in response.stream.timeout(
          const Duration(seconds:90))){
        total+=chunk.length;
        if(total>maxResponseBytes){
          throw OrbitIdentityException('Private ciphertext download too large.',413);
        }
        await output.writeFrom(chunk);
      }
      if(total==0)throw const FormatException('Empty ciphertext download.');
      await output.flush();
      completed=true;
      return total;
    }finally{
      await output.close();
      if(!completed && await destination.exists())await destination.delete();
    }
  }

  Future<Map<String,dynamic>> billingRequest(String owner,String method,String path,{Map<String,Object?>? body})async{
    const reads={'/billing/catalog?provider=apple','/billing/catalog?provider=google','/billing/entitlement'};
    const writes={'/billing/purchase-context','/billing/verify'};
    if(!((method=='GET'&&reads.contains(path))||(method=='POST'&&writes.contains(path))))throw ArgumentError('Invalid billing route.');
    if(await currentLocalSocialOwner()!=owner)throw OrbitIdentityException('Billing account changed.',403);
    if(_access==null)await refresh();
    final token=_access;
    if(token==null||await currentLocalSocialOwner()!=owner||_access!=token||_billingAccessOwner!=owner)throw OrbitIdentityException('Billing account changed.',403);
    final request=http.Request(method,Uri.parse(_origin+path))..followRedirects=false
      ..headers['Accept']='application/json'..headers['Content-Type']='application/json'
      ..headers['Authorization']='Bearer '+token;
    if(body!=null)request.body=jsonEncode(body);
    final response=await http.Response.fromStream(await _http.send(request).timeout(const Duration(seconds:20))).timeout(const Duration(seconds:20));
    if(await currentLocalSocialOwner()!=owner)throw OrbitIdentityException('Billing account changed.',403);
    if(response.statusCode==401&&_access==token&&_billingAccessOwner==owner){
      // Let the next explicit request refresh the same session; never replay a
      // purchase or proof automatically with a possibly changed identity.
      _access=null;_billingAccessOwner=null;
    }
    if(response.statusCode<200||response.statusCode>=300)throw OrbitIdentityException('Billing verification unavailable.',response.statusCode);
    if(response.bodyBytes.length>1048576)throw const FormatException('Billing response too large.');
    return Map<String,dynamic>.from(jsonDecode(response.body) as Map);
  }

  /// Session-bound transport bootstrap/disconnect. No recursive retry under
  /// another account and no Firebase credential accepted as API authorization.
  Future<Map<String,dynamic>> realtimeRequest(String path,String owner) async{
    if(path!='/realtime/bootstrap'&&path!='/realtime/disconnect')throw ArgumentError('Invalid realtime route.');
    if(await currentLocalSocialOwner()!=owner)throw OrbitIdentityException('Realtime account changed.',403);
    if(_access==null)await refresh();
    final token=_access;
    if(token==null||_billingAccessOwner!=owner||await currentLocalSocialOwner()!=owner||_access!=token)
      throw OrbitIdentityException('Realtime account changed.',403);
    final request=http.Request('POST',Uri.parse(_origin+path))..followRedirects=false
      ..headers['Accept']='application/json'..headers['Content-Type']='application/json'
      ..headers['Authorization']='Bearer $token';
    final response=await http.Response.fromStream(await _http.send(request).timeout(const Duration(seconds:6)))
      .timeout(const Duration(seconds:6));
    if(await currentLocalSocialOwner()!=owner||_access!=token)throw OrbitIdentityException('Realtime account changed.',403);
    if(response.statusCode==401&&_access==token){
      _access=null;_billingAccessOwner=null; // next foreground retry refreshes Laravel, not Firebase.
    }
    if(response.statusCode<200||response.statusCode>=300||response.bodyBytes.length>32768)
      throw OrbitIdentityException('Realtime verification unavailable.',response.statusCode);
    final raw=jsonDecode(response.body);
    if(raw is! Map)throw const FormatException('Invalid realtime response.');
    return Map<String,dynamic>.from(raw);
  }

  Future<Map<String, dynamic>> socialRequest(String method, String path,
      {Map<String, Object?>? body, String? idempotencyKey}) {
    if (!path.startsWith('/') || path.startsWith('//') ||
        path.contains('..') || path.contains('://')) {
      throw ArgumentError.value(path, 'path', 'Unsafe API path');
    }
    return _send(method, path, body: body, protected: true,
      idempotencyKey:idempotencyKey);
  }

  Future<Map<String, dynamic>> currentUser() =>
      _send('GET', '/me', protected: true);

  Future<void> linkIdentity(String channel, String recipient, String code) async {
    await _send('POST', '/me/identities/link', protected: true,
      body: <String, Object?>{
        'channel': channel,
        'recipient': recipient.trim(),
        'code': code.trim(),
      });
  }

  Future<void> updateProfileBasics(String displayName, String username, {String? bio}) async {
    await _send('PATCH', '/me/profile-basics', protected: true,
        body: <String, Object?>{
          'display_name': displayName.trim(),
          'username': username.trim(),
          if (bio != null) 'bio': bio.trim(),
        });
  }

  Future<List<Map<String, dynamic>>> devices() async {
    final response = await _send('GET', '/me/devices', protected: true);
    return (response['data'] as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }

  Future<void> renameDevice(String id, String name) async {
    await _send('PATCH', '/me/devices/$id',
        protected: true, body: <String, Object?>{'name': name});
  }

  Future<void> revokeDevice(String id) async =>
      _send('DELETE', '/me/devices/$id', protected: true);

  Future<void> approveDevice(String id) async =>
      _send('POST', '/me/devices/$id/approve',
          protected: true, body: <String, Object?>{});
}
