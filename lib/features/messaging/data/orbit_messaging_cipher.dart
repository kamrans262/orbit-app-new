import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'orbit_messaging_models.dart';

/// Integrate a vetted, licensed Double Ratchet + group sender-key implementation.
///
/// CRITICAL: Every cipher call must commit ratchet writes durably before its
/// ciphertext is released, serialize per remote device address, and pin
/// remote identity fingerprints. Never reset sessions because decryption fails.
///
/// Do not use the earlier M6 media X25519 key as a messaging identity.
/// The Stage 2 server uses a separate Ed25519-signing public directory.
/// Protocol compatibility and AGPL/GPL obligations need review before launch.
abstract class OrbitMessagingCipher {
  bool get independentlyVerified;
  String get protocol;
  Future<OrbitMessagingPublicKeyBundle> setupDevice();
  Future<void> verifyPeerIdentity(OrbitMessagingKeyDirectory peer);
  Future<OrbitEncryptedSend> encrypt({
    required String conversationId,
    required int groupEpoch,
    required String kind,
    required Uint8List plaintext,
    required Map<String,OrbitMessagingKeyDirectory> recipients,
  });
  Future<Uint8List> decrypt({
    required OrbitMailboxEnvelope envelope,
    required String conversationId,
  });
  /// A reviewed group engine must durably rotate its sender-key chain when
  /// the server's authenticated membership/device epoch changes, and deliver
  /// authenticated distribution keys ONLY to eligible remaining devices.
  /// No default success is permitted: checking an integer epoch is not
  /// cryptographic key rotation. Do not emit ciphertext until this completes.
  Future<void> prepareGroupEpoch({
    required String conversationId,
    required int groupEpoch,
    required Map<String,OrbitMessagingKeyDirectory> recipients,
  }) async {
    throw OrbitMessagingSecurityException(
      'Verified Circle sender-key rotation is not available.',503);
  }
  /// Clear unadvertised public prekeys only after Laravel has confirmed
  /// that they are registered; network retries must not discard fresh keys.
  Future<void> confirmDeviceRegistration() async {}

  /// A verified group engine imports authenticated Olm-wrapped sender keys
  /// before attempting to decrypt any Megolm message in the current epoch.
  Future<void> refreshGroupKeys(String conversationId,int groupEpoch) async {
    throw OrbitMessagingSecurityException(
      'Verified Circle sender-key import is unavailable.',503);
  }

  /// Delete crash-recovery plaintext after the encrypted history transaction
  /// is committed. Retain it on failures so a ratchet cannot lose a message.
  Future<void> confirmStoredDecryption(String envelopeId) async {}

  Future<void> purgeForOwner(String owner);
}

/// A vetted provider may be installed only as part of a reviewed app
/// release. This registry makes logout purge reach the same provider as
/// send/decrypt; never leave private ratchet state behind when switching users.
class OrbitMessagingCipherRegistry {
  OrbitMessagingCipherRegistry._();
  static final instance=OrbitMessagingCipherRegistry._();
  OrbitMessagingCipher _active=const OrbitUnconfiguredMessagingCipher();
  OrbitMessagingCipher get active=>_active;
  bool _onlineCandidate=false;
  bool isOnlineCandidate(OrbitMessagingCipher provider)=>_onlineCandidate && identical(_active,provider) && !provider.independentlyVerified;
  void installOnlineCandidate(OrbitMessagingCipher provider){
    if(provider.independentlyVerified||provider.protocol!='orbit-m13-olm-megolm-v1'){
      throw OrbitMessagingSecurityException('Native online encryption provider required.',403);
    }
    _active=provider;
    _onlineCandidate=true;
  }
  static const pilotBuild=kDebugMode && bool.fromEnvironment('ORBIT_M13_PILOT');
  bool isPilot(OrbitMessagingCipher provider)=>pilotBuild && !_onlineCandidate && identical(_active,provider) && !provider.independentlyVerified && provider.protocol=='orbit-m13-olm-megolm-v1';
  void installPilot(OrbitMessagingCipher provider){
    if(!pilotBuild||provider.independentlyVerified||provider.protocol!='orbit-m13-olm-megolm-v1'){
      throw OrbitMessagingSecurityException('Debug messaging pilot is not available.',403);
    }
    _active=provider;
    _onlineCandidate=false;
  }
  void installReviewed(OrbitMessagingCipher provider){
    if(!provider.independentlyVerified){
      throw OrbitMessagingSecurityException(
        'Unverified messaging protocol cannot be installed.',403);
    }
    _active=provider;
    _onlineCandidate=false;
  }
  Future<void> purge(String owner)=>_active.purgeForOwner(owner);
}

/// No mock AES key-exchange, plaintext upload or false Signal branding.
/// Screens can load authorized conversation metadata while disabled.
class OrbitUnconfiguredMessagingCipher implements OrbitMessagingCipher {
  const OrbitUnconfiguredMessagingCipher();
  static const unavailable='Secure messaging is not yet ready on this device. '
      'Messages cannot be sent or decrypted until E2EE setup is verified.';
  @override
  bool get independentlyVerified=>false;
  @override
  String get protocol=>'unavailable';
  Never _notReady()=>throw OrbitMessagingSecurityException(unavailable,503);
  @override
  Future<OrbitMessagingPublicKeyBundle> setupDevice() async =>_notReady();
  @override
  Future<void> verifyPeerIdentity(OrbitMessagingKeyDirectory peer) async=>_notReady();
  @override
  Future<OrbitEncryptedSend> encrypt({
    required String conversationId,required int groupEpoch,
    required String kind,required Uint8List plaintext,
    required Map<String,OrbitMessagingKeyDirectory> recipients,
  }) async=>_notReady();
  @override
  Future<Uint8List> decrypt({
    required OrbitMailboxEnvelope envelope,required String conversationId,
  }) async=>_notReady();
  @override
  Future<void> prepareGroupEpoch({
    required String conversationId,required int groupEpoch,
    required Map<String,OrbitMessagingKeyDirectory> recipients,
  }) async => _notReady();
  @override
  Future<void> confirmDeviceRegistration() async => _notReady();
  @override
  Future<void> refreshGroupKeys(String conversationId,int groupEpoch) async
    => _notReady();
  @override
  Future<void> confirmStoredDecryption(String envelopeId) async => _notReady();
  @override
  Future<void> purgeForOwner(String owner) async {}
}

/// Envelope bytes must be committed by the ratchet engine first.
/// A stable client_id is persisted and reused for ambiguous HTTP retries.
class OrbitEncryptedSend {
  const OrbitEncryptedSend({required this.protocol,required this.kind,
    required this.groupEpoch,required this.envelopes});
  final String protocol,kind;
  final int groupEpoch;
  final List<OrbitCipherEnvelope> envelopes;
}
