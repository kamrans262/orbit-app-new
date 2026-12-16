import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart' as hashes;

import 'package:uuid/uuid.dart';

import '../../auth/data/orbit_identity_client.dart';
import '../../circles/data/orbit_circle_repository.dart';
import 'orbit_messaging_api.dart';
import 'orbit_messaging_cipher.dart';
import 'orbit_messaging_local_vault.dart';
import 'orbit_messaging_models.dart';
import 'orbit_messaging_media_bridge.dart';
import 'orbit_messaging_reactions.dart';
import 'orbit_messaging_stickers.dart';
import 'orbit_messaging_replies.dart';
import 'orbit_messaging_vodozemac_cipher.dart';
import '../../relay/data/orbit_relay_session.dart';
import '../../relay/data/orbit_relay_protocol.dart';

/// Authenticated account-bound messaging orchestration.
/// No E2EE fallback, no optimistic "sent", no plaintext HTTPS requests.
class OrbitMessagingCoordinator {
  OrbitMessagingCoordinator({OrbitMessagingApi? api,
    OrbitMessagingCipher? cipher,OrbitMessagingLocalVault? vault,
    OrbitCircleRepository? circles})
    : api=api??OrbitMessagingApi(),
      cipher=cipher??OrbitMessagingCipherRegistry.instance.active,
      vault=vault??OrbitMessagingLocalVault(),
      circles=circles??OrbitCircleRepository();

  final OrbitMessagingApi api;
  final OrbitMessagingCipher cipher;
  final OrbitMessagingLocalVault vault;
  final OrbitCircleRepository circles;
  OrbitRelaySession? _relay;
  int _relayGeneration=0;
  bool get relayActive=>_relay?.active==true;
  Future<void> startRelay(OrbitConversation thread) async {
    if(!cipher.independentlyVerified)throw OrbitMessagingSecurityException('Offline Relay requires a certified release.',503);
    final generation=++_relayGeneration;
    await requireSecure(forSend:true);
    final provider=cipher;
    if(provider is! OrbitMessagingVodozemacCipher)throw OrbitMessagingSecurityException('Relay encryption unavailable.',503);
    final owner=await api.owner;
    await _serialMailbox(owner,'__crypto__',() async{
      if(generation!=_relayGeneration)throw OrbitMessagingSecurityException('Relay activation cancelled.',409);
      await _relay?.stop();
      final directories=await _recipients(thread);
      if(generation!=_relayGeneration||await api.owner!=owner||generation!=_relayGeneration){
        throw OrbitMessagingSecurityException('Relay activation cancelled.',409);
      }
      final relay=OrbitRelaySession(messaging:api,cipher:provider);
      _relay=relay;
      try{
        await relay.start(thread,directories);
        if(generation!=_relayGeneration||!identical(_relay,relay)){
          throw OrbitMessagingSecurityException('Relay activation cancelled.',409);
        }
      }catch(_){await relay.stop();if(identical(_relay,relay))_relay=null;rethrow;}
    });
  }
  Future<void> stopRelay({bool revoke=false}) async {
    _relayGeneration++;
    final relay=_relay;_relay=null;
    await relay?.stop(revoke:revoke);
  }
  Future<void> revalidateRelay(OrbitConversation thread) async {
    final relay=_relay;
    if(relay==null)return;
    final owner=await api.owner;
    await _serialMailbox(owner,'__crypto__',() async {
      if(!identical(_relay,relay))return;
      try{
        if(!relay.canUse(thread.id,owner)||
          !await relay.revalidate(thread,await _recipients(thread))){
          await stopRelay();
        }
      }on OrbitIdentityException catch(error){
        if(error.statusCode==null)rethrow;
        await stopRelay();
      }catch(_){await stopRelay();}
    });
  }
  Future<bool> canRelay(OrbitConversation thread) async{
    final relay=_relay;
    if(relay==null)return false;
    try{return relay.canUse(thread.id,await api.owner);}catch(_){return false;}
  }
  Future<void> retryRelayOffline(OrbitConversation thread) async {
    final owner=await api.owner;
    await _serialMailbox(owner,'__crypto__',() async {
      final relay=_relay;
      if(relay==null||!relay.canUse(thread.id,owner))return;
      for(final queued in await vault.pending(limit:8)){
        if(!relay.canUse(thread.id,owner)||await api.owner!=owner)break;
        if(await vault.requiresReview(queued.clientId))break;
        // Do not skip older same-conversation ratchet messages.
        if(queued.conversationId!=thread.id)continue;
        if(!orbitRelayKinds.contains(queued.kind))continue;
        try{if(!await relay.transfer(queued))break;}catch(_){break;}
      }
    });
  }
  Future<List<OrbitLocalDecryptedMessage>> relayHistory(OrbitConversation thread) async {
    final owner=await api.owner;
    return _serialMailbox(owner,'__crypto__',() async{
      final relay=_relay;
      if(relay==null||!relay.canUse(thread.id,owner))return <OrbitLocalDecryptedMessage>[];
      final local=await vault.history(thread.id,limit:100);
      final received=await relay.incoming();
      return [...local,...received]..sort((a,b)=>a.createdAt.compareTo(b.createdAt));
    });
  }
  bool _transient(OrbitIdentityException error)=>error.statusCode==null||
    const [408,429,502,503,504].contains(error.statusCode);


  // Account-scoped server cursors. Repeated foreground refreshes must not
  // reset the older-message paging position to the newest messages.
  final Map<String,String?> _olderCursors=<String,String?>{};
  final Map<String,Set<String>> _redactedByConversation={};
  // Locally retained encrypted history can outlive the server's 30-day
  // ciphertext mailbox. Anchors use decrypted timestamps only in RAM.
  final Map<String,OrbitLocalDecryptedMessage> _localOldest={};
  final Map<String,bool> _hasLocalOlder={};

  Set<String> redactedMessageIds(String owner,String conversation)=>
    Set<String>.unmodifiable(
      _redactedByConversation[_pageKey(owner,conversation)]??<String>{});


  // Serialize all cryptographic work per owner across ALL active chat
  // coordinators in one process. Polling, session setup, send, and backfill
  // must not concurrently mutate the same device ratchet or sender-key state.
  static final Map<String,Future<void>> _mailboxLocks={};
  // For reviewed native builds, public identity registration is performed
  // once per account/device/key fingerprint. No demo or unreviewed provider
  // may generate or advertise keys as a side effect of opening Messages.
  static final Set<String> _registeredNativeIdentities=<String>{};
  Future<T> _serialMailbox<T>(String owner,String conversation,
      Future<T> Function() operation) async {
    final key=_pageKey(owner,conversation);
    final previous=_mailboxLocks[key];
    final completer=Completer<void>();
    _mailboxLocks[key]=completer.future;
    try {
      if(previous!=null)await previous;
      return await operation();
    }finally {
      completer.complete();
      if(identical(_mailboxLocks[key],completer.future)){
        _mailboxLocks.remove(key);
      }
    }
  }
  String _pageKey(String owner,String conversation)=>'$owner|$conversation';

  bool hasOlderMessages(String owner,String conversation){
    final key=_pageKey(owner,conversation);
    return (_olderCursors.containsKey(key) && _olderCursors[key]!=null) ||
      _hasLocalOlder[key]==true;
  }

  String? _readinessIssue;
  String? get readinessIssue=>_readinessIssue;
  bool get pilotActive=>OrbitMessagingCipherRegistry.instance.isPilot(cipher);
  bool get onlineCandidateActive=>OrbitMessagingCipherRegistry.instance.isOnlineCandidate(cipher) && cipher is OrbitMessagingVodozemacCipher;
  bool get _usableProvider=>cipher.independentlyVerified||pilotActive||onlineCandidateActive;
  Future<bool> secureReady({bool forSend=false}) async {
    _readinessIssue=null;
    if(!_usableProvider){
      _readinessIssue='The native encryption library is not installed or approved for this app. Install the complete Orbit build.';
      return false;
    }
    final capability=await api.capabilities();
    if(!capability.available){
      _readinessIssue='The messaging service is not provisioned on the server.';return false;
    }
    final allowed=pilotActive?capability.pilotEnabled:onlineCandidateActive?capability.onlineEncryptionEnabled:capability.e2eeClientVerified;
    if(!allowed){
      _readinessIssue=pilotActive?'This account is not enabled for the messaging test pilot.':'Secure messaging is not enabled on the server.';return false;
    }
    if(!capability.keySignatureAvailable){
      _readinessIssue='The server cannot verify messaging key signatures.';return false;
    }
    if(((pilotActive||onlineCandidateActive)&&capability.approvedProtocols==null)||
        (capability.approvedProtocols!=null&&!capability.approvedProtocols!.contains(cipher.protocol))){
      _readinessIssue='This app encryption protocol is not approved on the server.';return false;
    }
    if(forSend && !capability.canSendMessages){
      throw OrbitMessagingSecurityException(
        'Messaging is currently restricted for this account.',403);
    }
    if(cipher is OrbitMessagingVodozemacCipher) {
      try{await _ensureReviewedDeviceKeys();}
      catch(error){
        debugPrint('Orbit messaging device setup: ${error.runtimeType} HTTP ${error is OrbitIdentityException?error.statusCode:'n/a'}');
        _readinessIssue=orbitMessagingOpenError(error,phase:'encryption',fallback:'Device encryption could not be initialized. Try again.');
        return false;
      }
    }
    return true;
  }

  /// Atomically register the audited native provider on the first successful
  /// chat access. This cannot silently recreate keys after a rejected
  /// identity rotation; Laravel 409 is surfaced for explicit user review.
  Future<void> _ensureReviewedDeviceKeys({bool force=false}) async {
    final owner=await api.owner;
    await _serialMailbox(owner,'__crypto__',() async {
      if(await api.owner!=owner)throw OrbitMessagingSecurityException('Messaging account changed.',401);
      final bundle=await cipher.setupDevice();
      if(await api.owner!=owner)throw OrbitMessagingSecurityException('Messaging account changed.',401);
      final identityKey='$owner|${bundle.identityEd25519}';
      // A previously registered identity may have a newly prepared
      // replenishment batch. Do not skip uploading those new public keys.
      if(!force && _registeredNativeIdentities.contains(identityKey) &&
          bundle.oneTimePrekeys.isEmpty)return;
      final Map<String,dynamic> receipt;
      try{receipt=await api.registerKeys(bundle);}
      catch(error){
        debugPrint('Orbit messaging register keys: ${error.runtimeType} HTTP ${error is OrbitIdentityException?error.statusCode:'n/a'}');
        rethrow;
      }
      final fingerprint=hashes.sha256.convert(utf8.encode(bundle.identityEd25519)).toString();
      if(receipt['registered']!=true||receipt['fingerprint']!=fingerprint||receipt['key_version'] is! int||
          (receipt['key_version'] as int)<1){
        throw OrbitMessagingSecurityException('Public messaging key registration was not verified.',409);
      }
      if(await api.owner!=owner)throw OrbitMessagingSecurityException('Messaging account changed.',401);
      await cipher.confirmDeviceRegistration();
      _registeredNativeIdentities.add(identityKey);
    });
  }

  Future<void> requireSecure({bool forSend=false}) async {
    if(!await secureReady(forSend:forSend))throw OrbitMessagingSecurityException(
      _readinessIssue??OrbitUnconfiguredMessagingCipher.unavailable,503);
  }

  /// Explicit request re-registers native identity after the trusted device
  /// reports an eligible account/key rotation. Do NOT automatically approve
  /// changes in a safety-number mismatch.
  Future<void> setupDevice() async {
    await requireSecure();
    if(cipher is OrbitMessagingVodozemacCipher){
      await _ensureReviewedDeviceKeys(force:true);
    }else{
      final owner=await api.owner;
      await _serialMailbox(owner,'__crypto__',() async {
        await api.registerKeys(await cipher.setupDevice());
        await cipher.confirmDeviceRegistration();
      });
    }
  }

  /// Identity replacements are never accepted automatically. The user
  /// must compare the full safety fingerprint using an independent channel.
  Future<void> acceptVerifiedPeerIdentity({
    required String peerId,required String deviceId,
    required String verifiedFingerprint,
  }) async {
    await requireSecure();
    if(cipher is! OrbitMessagingVodozemacCipher){
      throw OrbitMessagingSecurityException(
        'Reviewed device identity recovery is not installed.',503);
    }
    final owner=await api.owner;
    await _serialMailbox(owner,'__crypto__',() async{
      await (cipher as OrbitMessagingVodozemacCipher)
          .acceptVerifiedPeerIdentity(
        peerId:peerId,deviceId:deviceId,
        verifiedFingerprint:verifiedFingerprint);
    });
  }

  Future<Map<String,OrbitMessagingKeyDirectory>> _recipients(
      OrbitConversation thread) async {
    final owner=await api.owner;
    final users=<String>{owner};
    if(thread.kind=='direct'){
      final peer=thread.peerId;
      if(peer==null)throw OrbitMessagingSecurityException(
        'Conversation does not have an authorized recipient.',409);
      users.add(peer);
    }else if(thread.kind=='circle'){
      final id=thread.circleId;
      if(id==null)throw OrbitMessagingSecurityException(
        'Circle conversation is unavailable.',404);
      if(thread.recipientUserIds!=null){
        users.addAll(thread.recipientUserIds!);
      }else{
      for(var page=1;page<=10;page++){
        final roster=await circles.members(id,page:page);
        for(final person in roster.items){
          if(person.role!='restricted')users.add(person.id);
        }
        if(!roster.hasMore)break;
      }
      }
    }else{
      throw OrbitMessagingSecurityException('Unsupported conversation type.',422);
    }
    final resolved=<String,OrbitMessagingKeyDirectory>{};
    // Both direct device-directory reads are independent and read-only.
    // Keep cryptographic verification sequential and preserve all roster
    // completeness checks and the server publication authorization.
    final directDirectories=thread.kind=='direct'
      ?Map<String,OrbitMessagingKeyDirectory>.fromIterables(users,
        await Future.wait(users.map((id)=>api.discoverKeys(id,consumeOneTimePrekey:false))))
      :null;
    for(final id in users){
      try {
        // Enumerating the recipient device roster is read-only. A reviewed
        // ratchet provider must claim a one-time prekey only when establishing
        // an actual new authenticated session; ordinary sends cannot burn it.
        final result=directDirectories?[id]??await api.discoverKeys(
          id,consumeOneTimePrekey:false);
        if(result.devices.isEmpty || (result.trustedDeviceCount!=null && result.trustedDeviceCount!=result.devices.length))throw OrbitMessagingSecurityException(
            id==owner?'Open Orbit on your other trusted device, or remove it in Settings.':'Ask the recipient to open Orbit on their trusted devices, or remove unused devices in Settings.',409);
        await cipher.verifyPeerIdentity(result);
        resolved[id]=result;
      }on OrbitIdentityException catch(error){
        if(thread.kind=='circle' && thread.recipientUserIds==null && id!=owner && error.statusCode==404){
          // Nonconsenting Circle members are never independently decrypted
          // or sent a key. Server rechecks the exact device roster on POST.
          continue;
        }
        rethrow;
      }
    }
    if(resolved.length<2)throw OrbitMessagingSecurityException(
      'Ask Circle members to enable messaging.',409);
    return resolved;
  }

  Future<OrbitMessagingSendResult> sendText(
      OrbitConversation thread,String message) async {
    final content=message.trim();
    if(content.isEmpty)throw ArgumentError('Enter a message.');
    if(content.runes.length>4096)throw ArgumentError('Message is too long.');
    return sendEncrypted(thread,kind:'text',data:Uint8List.fromList(
      utf8.encode(content)));
  }

  /// One location share action uses the same UUID for the visible pending
  /// card, encrypted outbox and server idempotency key.
  Future<OrbitMessagingSendResult> sendLocationShare(OrbitConversation thread,
      {required String clientId,required String expectedOwner,String? snapshotId}) =>
    sendEncrypted(thread,kind:'text',data:Uint8List.fromList(
      utf8.encode(snapshotId==null?'orbit:location-share:v1':'orbit:location-share:v2:'+snapshotId)),stableClientId:clientId,
      expectedOwner:expectedOwner);

  /// The media access reference and a unique attachment key stay inside
  /// the authenticated E2EE body, never in server-visible metadata.
  /// A stable opaque client ID prevents duplicate publication if the process
  /// dies after Laravel accepts a message but before local cleanup.
  Future<OrbitMessagingSendResult> sendMedia(
      OrbitConversation thread,OrbitEncryptedChatMedia media) =>
    sendEncrypted(thread,kind:media.kind,
      data:Uint8List.fromList(utf8.encode(media.encode())),
      stableClientId:media.contentKey?.transfer);

  Future<OrbitMessagingSendResult> sendAlbum(OrbitConversation thread,
      String albumId,List<OrbitEncryptedChatMedia> photos) async {
    final album=OrbitEncryptedChatAlbum(photos,albumId:albumId);
    final owner=await api.owner;
    if(photos.any((p)=>p.contentKey?.owner!=owner))throw OrbitMessagingSecurityException('Album owner changed.',401);
    return sendEncrypted(thread,kind:'image',
      data:Uint8List.fromList(utf8.encode(album.encode())),stableClientId:albumId,
      checkPublished:true,expectedOwner:owner);
  }

  Future<bool> albumAlreadyQueuedOrPublished(OrbitConversation thread,String albumId) async{
    await requireSecure();
    if(await vault.containsQueuedClientId(albumId))return true;
    return api.wasPublished(thread.id,albumId);
  }

  /// Idempotent media recovery: first honor a previously persisted
  /// ciphertext outbox item, then check only this trusted sender device's
  /// own server-side publication receipt. Fail closed on unavailable HTTP.
  Future<bool> mediaAlreadyQueuedOrPublished(
      OrbitConversation thread,OrbitEncryptedChatMedia media) async {
    final transfer=media.contentKey?.transfer;
    if(transfer==null)return false;
    await requireSecure();
    if(await vault.containsQueuedClientId(transfer))return true;
    return api.wasPublished(thread.id,transfer);
  }

  /// Sticker ID is encrypted by the active reviewed ratchet provider before
  /// a device-scoped envelope is sent. There is no plaintext fallback.
  Future<OrbitMessagingSendResult> sendSticker(
      OrbitConversation thread,OrbitChatSticker sticker) =>
    sendEncrypted(thread,kind:'sticker',data:sticker.encodeBytes());

  Future<OrbitMessagingSendResult> sendReaction(
      OrbitConversation thread,{required String targetId,
      required String? selected}) async {
    if(targetId.isEmpty)throw const FormatException('Target message required.');
    return sendEncrypted(thread,kind:'reaction',
      data:OrbitEncryptedReaction(targetId:targetId,selected:selected).encode());
  }

  Future<OrbitMessagingSendResult> sendReply(
      OrbitConversation thread,{required String targetId,
      required String text}) async {
    return sendEncrypted(thread,kind:'reply',
      data:OrbitEncryptedReply(targetId:targetId,text:text).encode());
  }

  Future<OrbitMessagingSendResult> sendEncrypted(
      OrbitConversation thread,{required String kind,
      required Uint8List data,String? stableClientId,bool checkPublished=false,String? expectedOwner}) async {
    if(!const ['text','emoji','sticker','image','voice','video','reaction','reply']
        .contains(kind)||data.isEmpty||data.length>22000){
      throw OrbitMessagingSecurityException('Unsupported encrypted payload.',422);
    }
    if(stableClientId!=null){
      final valid=stableClientId.length==36 && RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-'
        r'[0-9a-f]{4}-[0-9a-f]{12}').hasMatch(stableClientId);
      if(!valid){
        throw const FormatException('Invalid stable media send identifier.');
      }
    }
    if(!_usableProvider){await requireSecure(forSend:true);}
    final account=await api.owner;
    if(expectedOwner!=null&&account!=expectedOwner)throw OrbitMessagingSecurityException('Account changed.',401);
    var offline=false;
    try{await requireSecure(forSend:true);}
    on OrbitIdentityException catch(error){
      if(error is OrbitMessagingSecurityException||error.statusCode!=null||!orbitRelayKinds.contains(kind)||!await canRelay(thread))rethrow;
      offline=true;
    }
    // Encrypt serially for the owner; ratchet state must be committed
    // before any authenticated ciphertext is added to the local outbox.
    return _serialMailbox(account,'__crypto__',
      ()=>_sendEncryptedLocked(thread,kind,data,account,
        stableClientId:stableClientId,relayOffline:offline,checkPublished:checkPublished));
  }

  Future<OrbitMessagingSendResult> _sendEncryptedLocked(
      OrbitConversation thread,String kind,Uint8List data,
      String account,{String? stableClientId,bool relayOffline=false,bool checkPublished=false}) async {
    if(await api.owner!=account)throw OrbitMessagingSecurityException('Account changed.',401);
    // A second foreground/composer/background invocation must never
    // advance the ratchet or republish a different payload under the same
    // media transfer ID while the first ciphertext is already queued.
    if(stableClientId!=null &&
       await vault.containsQueuedClientId(stableClientId)){
      return OrbitMessagingSendResult(accepted:false,queued:true,
        clientId:stableClientId);
    }
    if(checkPublished&&stableClientId!=null){
      if(relayOffline)throw OrbitMessagingSecurityException('Reconnect to verify this photo album.',503);
      if(await api.wasPublished(thread.id,stableClientId))return const OrbitMessagingSendResult(accepted:true,queued:false);
    }
    // Server epoch changes on Circle membership/consent/approved-device
    // changes. Requery before every group send; an old epoch is never reused.
    if(thread.kind=='circle'){
      if(thread.circleId==null)throw OrbitMessagingSecurityException(
        'Circle is unavailable.',409);
      final current=await api.circle(thread.circleId!);
      if(current.id!=thread.id){
        throw OrbitMessagingSecurityException('Circle conversation changed. Reopen Chat.',409);
      }
      // This is NEW plaintext, not a queued ciphertext retry. Use the
      // current epoch before encrypting; never reuse an older sender key.
      thread=current;
    }
    final relay=_relay;
    if(relayOffline&&(relay==null||!relay.canUse(thread.id,account)))throw OrbitMessagingSecurityException('Relay authorization expired.',403);
    final devices=relayOffline?relay!.recipients:await _recipients(thread);
    if(thread.kind=='circle'){
      // A server epoch is an access-control fence, not an encryption key.
      // Require the vetted provider to rotate and distribute actual group
      // sender keys before this message can be encrypted.
      await cipher.prepareGroupEpoch(
        conversationId:thread.id,
        groupEpoch:thread.groupEpoch,
        recipients:devices,
      );
    }
    final encrypted=relayOffline
      ?await (cipher as OrbitMessagingVodozemacCipher).encryptRelayDirect(owner:account,device:relay!.device,
        conversationId:thread.id,groupEpoch:thread.groupEpoch,kind:kind,plaintext:data,recipients:devices)
      :await cipher.encrypt(conversationId:thread.id,groupEpoch:thread.groupEpoch,
        kind:kind,plaintext:data,recipients:devices);
    if(!_usableProvider || encrypted.protocol!=cipher.protocol ||
       encrypted.envelopes.isEmpty ||
       encrypted.groupEpoch!=thread.groupEpoch){
      throw OrbitMessagingSecurityException(
        'Encrypted delivery validation failed; nothing was shared.',403);
    }
    if(await api.owner!=account)throw OrbitMessagingSecurityException(
      'Account changed. Message was not sent.',401);
    final outgoing=OrbitQueuedCiphertext(
      clientId:stableClientId??const Uuid().v4(),conversationId:thread.id,
      kind:encrypted.kind,protocol:encrypted.protocol,
      groupEpoch:encrypted.groupEpoch,envelopes:encrypted.envelopes,
    );
    // The ratchet provider MUST have committed before encrypt returned.
    // Outbox stores only already-encrypted envelopes, never plaintext.
    // Only app-private encrypted SQLite may keep a pending preview. This
    // preserves the owner's message through a network timeout or app restart
    // without uploading plaintext or falsely showing a delivered receipt.
    final preview=kind=='reaction'?null:OrbitLocalDecryptedMessage(
      id:'local-${outgoing.clientId}',conversationId:thread.id,
      senderId:account,kind:kind,text:utf8.decode(data),
      createdAt:DateTime.now().toUtc());
    await vault.queue(outgoing,preview:preview);
    if(relay?.canUse(thread.id,account)==true){relay?.allowFresh(outgoing);}
    if(relayOffline){
      try{await relay?.transfer(outgoing);}catch(_){/* Existing encrypted queue remains authoritative. */}
      return OrbitMessagingSendResult(accepted:false,queued:true,clientId:outgoing.clientId);
    }
    try{
      final accepted=await api.publish(thread.id,
        clientId:outgoing.clientId,kind:outgoing.kind,
        protocol:outgoing.protocol,groupEpoch:outgoing.groupEpoch,
        envelopes:outgoing.envelopes);
      if(!accepted.accepted)throw OrbitMessagingSecurityException(
          'Encrypted message not acknowledged.',503);
      await vault.acknowledge(outgoing.clientId);
      return OrbitMessagingSendResult(accepted:true,queued:false,messageId:accepted.id);
    }on OrbitIdentityException catch(error){
      if(error.statusCode==null || error.statusCode==408 ||
          error.statusCode==429 || error.statusCode==502 ||
          error.statusCode==503 || error.statusCode==504){
        if(error.statusCode==null&&relay?.canUse(thread.id,account)==true){try{await relay?.transfer(outgoing);}catch(_){}}
        return OrbitMessagingSendResult(
          accepted:false,queued:true,clientId:outgoing.clientId);
      }
      // Never auto-rekey or retry a permanently revoked recipient/epoch.
      // The persisted flag ensures "Failed" survives app restarts and
      // prevents an obsolete ciphertext from leaving after another poll.
      await vault.markNeedsReview(outgoing.clientId);
      throw OrbitQueuedMessageException(outgoing.clientId,
        needsReview:true,failureReason:orbitMessagingSendError(error));
    }
  }

  /// Foreground HTTPS retry of already-encrypted envelopes only.
  /// Policy/epoch mismatches remain pending and are never silently dropped.
  Future<OrbitMessagingRetryResult> retryPending() async {
    // Suspension only pauses outgoing work. Never mark already-encrypted
    // queued messages as permanently failed because an account's temporary
    // send restriction returned 403. Incoming history stays available.
    await requireSecure();
    final owner=await api.owner;
    if(!(await api.capabilities()).canSendMessages){
      return const OrbitMessagingRetryResult(sent:0,needsReview:0);
    }
    return _serialMailbox(owner,'__crypto__',() async {
      var sent=0;
      var needsReview=0;
    for(final pending in await vault.pending()){
      if(await api.owner!=owner)break;
      // A moderator may restrict sending after the queue check but before
      // the next HTTP retry; leave ciphertext intact and pause immediately.
      if(!(await api.capabilities()).canSendMessages)break;
      if(await vault.requiresReview(pending.clientId)){
        needsReview++;
        // Preserve send order and require explicit owner review.
        break;
      }
      try {
        // Try the durable Relay receipt checkpoint first; ordinary M13
        // HTTPS is the fallback using the very same ciphertext/client ID.
        if(cipher is OrbitMessagingVodozemacCipher&&orbitRelayKinds.contains(pending.kind)){
          final reconcile=OrbitRelayReconcile(messaging:api);
          final device=await OrbitIdentityClient.instance.trustedMediaDevice();
          final checkpoint=await reconcile.checkpoint(owner,device.id,pending.clientId);
          if(checkpoint!=null){
            final peer=checkpoint['peer_user'];
            OrbitConversation? thread;
            if(peer is String&&relayUuid(peer)){
              thread=await api.direct(peer);
            }else{
              // Upgrade recovery for checkpoints from Stage 3 Part 1.
              for(var p=1;p<=100;p++){
                final page=await api.conversations(page:p);
                for(final candidate in page.items){
                  if(candidate.id==pending.conversationId&&candidate.kind=='direct'){thread=candidate;break;}
                }
                if(thread!=null||!page.hasMore)break;
              }
            }
            if(thread==null||thread.id!=pending.conversationId||thread.kind!='direct'||
                thread.groupEpoch!=pending.groupEpoch)throw OrbitMessagingSecurityException('Relay conversation needs review.',409);
            final roster=OrbitRelaySession.rosterHash(await _recipients(thread));
            String? source;
            try{source=await reconcile.publish(pending,owner,device.id,currentRoster:roster);}
            on OrbitIdentityException catch(error){if(!_transient(error))rethrow;}
            if(source!=null){
              await vault.acknowledge(pending.clientId);
              try{await reconcile.clear(owner,device.id,pending.clientId);}catch(_){}
              sent++;continue;
            }
          }
        }
        final result=await api.publish(pending.conversationId,
          clientId:pending.clientId,kind:pending.kind,
          protocol:pending.protocol,groupEpoch:pending.groupEpoch,
          envelopes:pending.envelopes);
        if(result.accepted){
          await vault.acknowledge(pending.clientId);
          if(cipher is OrbitMessagingVodozemacCipher){
            try{final device=await OrbitIdentityClient.instance.trustedMediaDevice();
              await OrbitRelayReconcile(messaging:api).clear(owner,device.id,pending.clientId);}catch(_){}
          }
          sent++;
        }else{
          // Unacknowledged ciphertext remains in the encrypted outbox.
          // Do not send newer ratchet messages ahead of an older packet.
          break;
        }
      }on OrbitIdentityException catch(error){
        // The server may have applied a new moderator decision since the
        // last capability read. Recheck before classifying an HTTP 403 as a
        // revoked key or Circle membership change.
        if(error.statusCode==403 &&
           !(await api.capabilities()).canSendMessages)break;
        if(error.statusCode==null || error.statusCode==408 ||
            error.statusCode==429 || error.statusCode==502 ||
            error.statusCode==503 || error.statusCode==504)break;
        await vault.markNeedsReview(pending.clientId);
        needsReview++;
        // Preserve send order when the oldest ciphertext needs re-approval;
        // do not deliver later messages ahead of a revoked-key envelope.
        break;
      }on FormatException{
        await vault.markNeedsReview(pending.clientId);needsReview++;break;
      }
    }
      return OrbitMessagingRetryResult(sent:sent,needsReview:needsReview);
    });
  }

  /// User-confirmed discard only. Never auto-re-encrypt or re-send a
  /// permanently rejected ciphertext after recipient/key/epoch changes.
  Future<int> discardFailedQueued(OrbitConversation thread) async{
    await requireSecure();
    final owner=await api.owner;
    return _serialMailbox(owner,'__crypto__',() async{
      return vault.discardReviewRequired(thread.id);
    });
  }

  /// Foreground sync of the newest server envelopes. Keep the original
  /// backfill cursor across periodic refreshes instead of returning to page 1.
  Future<List<OrbitLocalDecryptedMessage>> refresh(
      OrbitConversation thread,{int limit=200}) async {
    await requireSecure();
    final owner=await api.owner;
    return _serialMailbox(owner,'__crypto__',() async {
      if(thread.kind=='circle'){
        await cipher.refreshGroupKeys(thread.id,thread.groupEpoch);
      }
      final page=await api.sync(thread.id,limit:limit.clamp(1,200));
      _olderCursors.putIfAbsent(
        _pageKey(owner,thread.id),()=>page.nextCursor);
      await _commitPage(thread,owner,page);
      final displayLimit=limit.clamp(1,200);
      final available=await vault.history(thread.id,limit:displayLimit+1);
      final key=_pageKey(owner,thread.id);
      final visible=available.length>displayLimit
        ?available.sublist(available.length-displayLimit):available;
      final previous=_localOldest[key];
      if(visible.isNotEmpty){
        final oldest=visible.first;
        if(previous==null||
           oldest.createdAt.isBefore(previous.createdAt)||
           (oldest.createdAt==previous.createdAt &&
            oldest.id.compareTo(previous.id)<0)){
          _localOldest[key]=oldest;
        }
      }
      if(previous==null) {
        _hasLocalOlder[key]=available.length>displayLimit;
      }else{
        // Do not repeatedly offer already-exhausted local pages after
        // the next 25-second HTTPS refresh.
        final anchor=_localOldest[key];
        _hasLocalOlder[key]=anchor!=null &&
          (await vault.historyBefore(thread.id,before:anchor.createdAt,
            beforeId:anchor.id,limit:1)).isNotEmpty;
      }
      return visible;
    });
  }

  /// Decrypt at most one older page through the same verified ratchet provider,
  /// using the server's opaque cursor and current authorization checks.
  /// Returns ONLY messages newly stored during this request. Existing chat
  /// widgets prepend them without changing the approved Orbit UI.
  Future<List<OrbitLocalDecryptedMessage>> loadOlder(
      OrbitConversation thread,{int limit=50}) async {
    await requireSecure();
    final owner=await api.owner;
    final key=_pageKey(owner,thread.id);
    if(!_olderCursors.containsKey(key)) {
      // Initialize a cursor without pretending older messages are absent.
      await refresh(thread);
    }
    return _serialMailbox(owner,'__crypto__',() async {
      final count=limit.clamp(1,50);
      final oldest=_localOldest[key];
      if(_hasLocalOlder[key]==true && oldest!=null){
        final locally=await vault.historyBefore(thread.id,
          before:oldest.createdAt,beforeId:oldest.id,limit:count+1);
        _hasLocalOlder[key]=locally.length>count;
        if(locally.isNotEmpty){
          final page=locally.length>count
            ?locally.sublist(locally.length-count):locally;
          _localOldest[key]=page.first;
          return page;
        }
      }
      final cursor=_olderCursors[key];
      if(cursor==null)return const <OrbitLocalDecryptedMessage>[];
      if(thread.kind=='circle'){
        await cipher.refreshGroupKeys(thread.id,thread.groupEpoch);
      }
      final page=await api.envelopes(
        thread.id,cursor:cursor,limit:count);
      final items=await _commitPage(thread,owner,page);
      if(await api.owner!=owner){
        throw OrbitMessagingSecurityException(
          'Account changed while retrieving older messages.',401);
      }
      _olderCursors[key]=page.nextCursor;
      if(items.isNotEmpty){
        items.sort((a,b){
          final date=a.createdAt.compareTo(b.createdAt);
          return date!=0?date:a.id.compareTo(b.id);
        });
        final previous=_localOldest[key];
        if(previous==null||
           items.first.createdAt.isBefore(previous.createdAt)){
          _localOldest[key]=items.first;
        }
      }
      return items;
    });
  }

  Future<List<OrbitLocalDecryptedMessage>> _commitPage(
      OrbitConversation thread,String owner,OrbitEnvelopePage page) async {
    // Delete only messages this authenticated device actually received,
    // as proved by the server's device-scoped deletion receipts. Delete the
    // local cached copy before repainting or acknowledging newer envelopes.
    if(page.redactedMessageIds.isNotEmpty){
      final key=_pageKey(owner,thread.id);
      _redactedByConversation.putIfAbsent(key,()=><String>{})
          .addAll(page.redactedMessageIds);
      for(final id in page.redactedMessageIds.toSet()){
        if(await api.owner!=owner)throw OrbitMessagingSecurityException(
          'Account changed before message redaction sync.',401);
        await vault.deleteMessage(thread.id,id);
      }
    }
    final saved=<OrbitLocalDecryptedMessage>[];
    for(final encrypted in page.items.reversed){
      if(await api.owner!=owner)throw OrbitMessagingSecurityException(
        'Account changed while decrypting.',401);
      // A late/replayed envelope must not resurrect a message already
      // removed by an authenticated device-specific deletion receipt.
      if(_redactedByConversation[_pageKey(owner,thread.id)]
          ?.contains(encrypted.messageId)==true)continue;
      if(await vault.hasMessage(thread.id,encrypted.messageId)){
        // A process/network failure after an encrypted local-vault commit
        // must not permanently lose the delivery acknowledgement. This
        // endpoint is idempotent and remains scoped to the recipient device.
        await cipher.confirmStoredDecryption(encrypted.id);
        if(encrypted.senderId!=owner && encrypted.deliveredAt==null){
          await api.delivered(thread.id,encrypted.id);
        }
        continue;
      }
      try{
        final decrypted=await cipher.decrypt(
          envelope:encrypted,conversationId:thread.id);
        final text=utf8.decode(decrypted);
        final message=OrbitLocalDecryptedMessage(
          id:encrypted.messageId,conversationId:thread.id,
          senderId:encrypted.senderId,kind:encrypted.kind,
          text:text,createdAt:encrypted.createdAt,
          envelopeId:encrypted.id);
        // Keep verified plaintext in the encrypted local vault before
        // acknowledging receipt. Neither HTTP polling nor pagination may
        // advance the ratchet a second time for the same committed message.
        await vault.saveDecrypted(message);
        await cipher.confirmStoredDecryption(encrypted.id);
        saved.add(message);
        if(encrypted.senderId!=owner && encrypted.deliveredAt==null){
          await api.delivered(thread.id,encrypted.id);
        }
      }catch(error){
        if(error is OrbitMessagingSecurityException ||
            error is FormatException) {
          throw OrbitMessagingSecurityException(
            'An encrypted message could not be authenticated. '
            'It remains pending and was not acknowledged.',409);
        }
        rethrow;
      }
    }
    return saved;
  }

  Future<void> redactOwn(OrbitConversation thread,String messageId) async {
    await requireSecure();
    if(messageId.startsWith('local-')){
      throw OrbitMessagingSecurityException(
        'Message has not been acknowledged by the server.',409);
    }
    await api.redact(thread.id,messageId);
    await vault.deleteMessage(thread.id,messageId);
  }

  Future<void> viewed(OrbitConversation thread,String envelopeId,
      Duration visible) async {
    await requireSecure();
    if(visible.inMilliseconds<600)return;
    await api.read(thread.id,envelopeId,visible);
  }

  Future<void> purge(String owner) async {
    if(owner.isEmpty)return;
    await _serialMailbox(owner,'__crypto__',() async {
      await cipher.purgeForOwner(owner);
      await vault.purge(owner);
      _olderCursors.removeWhere((key,_)=>key.startsWith('$owner|'));
      _localOldest.removeWhere((key,_)=>key.startsWith('$owner|'));
      _hasLocalOlder.removeWhere((key,_)=>key.startsWith('$owner|'));
      await OrbitMessagingMediaBridge.purgePendingForOwner(owner);
      _redactedByConversation.removeWhere((key,_)=>key.startsWith('$owner|'));
      _registeredNativeIdentities.removeWhere((key)=>key.startsWith('$owner|'));
    });
  }
}
class OrbitMessagingSendResult {
  const OrbitMessagingSendResult({
    required this.accepted,required this.queued,this.clientId,this.messageId,
  });
  final bool accepted,queued;
  final String? messageId;
  // Stable queue ID so a waiting bubble can be reconciled after restart.
  final String? clientId;
}
class OrbitMessagingRetryResult {
  const OrbitMessagingRetryResult({required this.sent,required this.needsReview});
  final int sent,needsReview;
}
