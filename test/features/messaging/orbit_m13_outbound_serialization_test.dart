import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_api.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_cipher.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_coordinator.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_local_vault.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_models.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_stickers.dart';

class _OutboundApi extends OrbitMessagingApi {
  int publishes=0;
  bool canSendMessages=true;
  List<String>? approvedProtocols;
  bool keySignatureAvailable=true;

  @override
  Future<String> get owner async=>'me';

  @override
  Future<OrbitMessagingCapabilities> capabilities() async=>
    OrbitMessagingCapabilities(
      available:true,e2eeClientVerified:true,circleEnabled:true,
      realtimeAvailable:false,pushAvailable:false,
      canSendMessages:canSendMessages,approvedProtocols:approvedProtocols,
      keySignatureAvailable:keySignatureAvailable);

  @override
  Future<OrbitMessagingKeyDirectory> discoverKeys(String user,{
    bool consumeOneTimePrekey=true}) async=>
    OrbitMessagingKeyDirectory(user,[
      OrbitMessagingRemoteDevice(
        id:'device-$user',identity:'identity',signedPrekey:'prekey',
        signature:'signed',signedPrekeyId:1,keyVersion:1,
        fingerprint:'fingerprint',
      ),
    ]);

  @override
  Future<OrbitMessageAccepted> publish(String conversation,{
    required String clientId,required String kind,
    required String protocol,required int groupEpoch,
    required List<OrbitCipherEnvelope> envelopes}) async {
    publishes++;
    return OrbitMessageAccepted('server-$publishes',conversation,true,false);
  }
}

class _TransientApi extends _OutboundApi {
  _TransientApi(this.code);
  final int code;
  int attempts=0;
  bool failOnPublish=true;

  @override
  Future<OrbitMessageAccepted> publish(String conversation,{
    required String clientId,required String kind,
    required String protocol,required int groupEpoch,
    required List<OrbitCipherEnvelope> envelopes}) async {
    attempts++;
    if(failOnPublish){
      throw OrbitIdentityException('Transient messaging transport',code);
    }
    return super.publish(conversation,clientId:clientId,kind:kind,
      protocol:protocol,groupEpoch:groupEpoch,envelopes:envelopes);
  }
}

class _CountingProvider extends OrbitUnconfiguredMessagingCipher {
  _CountingProvider();
  int currentlyEncrypting=0;
  int maxSimultaneous=0;

  @override
  bool get independentlyVerified=>true;

  @override
  String get protocol=>'reviewed.test';

  @override
  Future<void> verifyPeerIdentity(OrbitMessagingKeyDirectory peer) async {}

  @override
  Future<OrbitEncryptedSend> encrypt({
    required String conversationId,required int groupEpoch,
    required String kind,required Uint8List plaintext,
    required Map<String,OrbitMessagingKeyDirectory> recipients,
  }) async {
    currentlyEncrypting++;
    if(currentlyEncrypting>maxSimultaneous){
      maxSimultaneous=currentlyEncrypting;
    }
    try{
      await Future<void>.delayed(const Duration(milliseconds:12));
      return OrbitEncryptedSend(
        protocol:protocol,kind:kind,groupEpoch:groupEpoch,
        envelopes:[
          for(final directory in recipients.values)
            for(final device in directory.devices)
              OrbitCipherEnvelope(
                deviceId:device.id,ciphertextB64:'opaque',
                headerB64:'opaque-header'),
        ],
      );
    }finally{
      currentlyEncrypting--;
    }
  }
}

class _CiphertextVault extends OrbitMessagingLocalVault {
  final queued=<String>[];
  final acknowledged=<String>[];
  final previews=<OrbitLocalDecryptedMessage>[];
  final packets=<OrbitQueuedCiphertext>[];
  final reviewed=<String>{};


  @override
  Future<void> queue(OrbitQueuedCiphertext item,{
      OrbitLocalDecryptedMessage? preview}) async {
    queued.add(item.clientId);
    packets.add(item);
    if(preview!=null)previews.add(preview);
  }

  @override
  Future<bool> containsQueuedClientId(String id) async =>
    packets.any((packet)=>packet.clientId==id &&
      !acknowledged.contains(id));

  @override
  Future<void> markNeedsReview(String clientId) async{
    reviewed.add(clientId);
  }

  @override
  Future<bool> requiresReview(String clientId) async=>
    reviewed.contains(clientId);

  @override
  Future<List<OrbitQueuedCiphertext>> pending({int limit=40}) async=>
    packets.take(limit).toList(growable:false);

  @override
  Future<int> discardReviewRequired(String conversation) async{
    final failed=packets.where((p)=>p.conversationId==conversation &&
      reviewed.contains(p.clientId)).toList(growable:false);
    packets.removeWhere((p)=>failed.contains(p));
    reviewed.removeAll(failed.map((p)=>p.clientId));
    previews.removeWhere((p)=>failed.any(
      (v)=>p.id=='local-${v.clientId}'));
    return failed.length;
  }

  @override
  Future<void> acknowledge(String clientId) async {
    acknowledged.add(clientId);
  }
}

void main(){
  test('Approved protocol and key signature readiness fail closed',()async{
    final api=_OutboundApi()..approvedProtocols=['different.protocol'];
    final coordinator=OrbitMessagingCoordinator(api:api,cipher:_CountingProvider());
    expect(await coordinator.secureReady(),isFalse);
    expect(coordinator.readinessIssue,contains('not approved'));
    api.approvedProtocols=['reviewed.test'];api.keySignatureAvailable=false;
    expect(await coordinator.secureReady(),isFalse);
    expect(coordinator.readinessIssue,contains('key signatures'));
    api.keySignatureAvailable=true;
    expect(await coordinator.secureReady(),isTrue);
    expect(coordinator.readinessIssue,isNull);
  });
  test('Two simultaneous sends serialize their ratchet encryption state',() async {
    final api=_OutboundApi();
    final crypto=_CountingProvider();
    final vault=_CiphertextVault();
    final coordinator=OrbitMessagingCoordinator(
      api:api,cipher:crypto,vault:vault);
    final thread=OrbitConversation(
      id:'thread',kind:'direct',peerId:'peer',groupEpoch:1,
      createdAt:DateTime.utc(2026));

    final results=await Future.wait([
      coordinator.sendText(thread,'first'),
      coordinator.sendText(thread,'second'),
    ]);
    expect(results.every((r)=>r.accepted && !r.queued),isTrue);
    expect(crypto.maxSimultaneous,1);
    expect(api.publishes,2);
    expect(vault.queued,hasLength(2));
    expect(vault.acknowledged,hasLength(2));
  });
  test('HTTP 429/503 keep ciphertext and stable encrypted previews for retry',() async {
    for(final code in [429,503]){
      final api=_TransientApi(code);
      final vault=_CiphertextVault();
      final coordinator=OrbitMessagingCoordinator(
        api:api,cipher:_CountingProvider(),vault:vault);
      final thread=OrbitConversation(
        id:'thread-$code',kind:'direct',peerId:'peer',groupEpoch:1,
        createdAt:DateTime.utc(2026));
      final result=await coordinator.sendText(thread,'Offline private text');
      expect(result.accepted,isFalse);
      expect(result.queued,isTrue);
      expect(result.clientId,isNotEmpty);
      expect(vault.queued,[result.clientId]);
      expect(vault.acknowledged,isEmpty);
      expect(vault.previews,hasLength(1));
      expect(vault.previews.single.id,'local-'+result.clientId!);
      expect(vault.previews.single.text,'Offline private text');
    }
  });

  test('Permanent epoch rejection is Failed, never silently retried, and '
      'requires explicit discard',() async {
    final api=_TransientApi(409);
    final vault=_CiphertextVault();
    final coordinator=OrbitMessagingCoordinator(
      api:api,cipher:_CountingProvider(),vault:vault);
    final thread=OrbitConversation(
      id:'rejected-conversation',kind:'direct',peerId:'peer',groupEpoch:1,
      createdAt:DateTime.utc(2026));
    late OrbitQueuedMessageException failed;
    try{
      await coordinator.sendText(thread,'Must not be silently resent');
      fail('409 must never appear delivered');
    }on OrbitQueuedMessageException catch(error){
      failed=error;
    }
    expect(failed.needsReview,isTrue);
    expect(vault.reviewed,{failed.clientId});
    expect(vault.acknowledged,isEmpty);
    expect(vault.previews.single.text,'Must not be silently resent');
    expect(api.attempts,1);

    final retry=await coordinator.retryPending();
    expect(retry.sent,0);
    expect(retry.needsReview,1);
    expect(api.attempts,1,
      reason:'Old epoch ciphertext must not be resent');
    expect(await coordinator.discardFailedQueued(thread),1);
    expect(vault.packets,isEmpty);
    expect(vault.reviewed,isEmpty);
    expect(vault.previews,isEmpty);
  });

  test('Temporary messaging restriction pauses queued encrypted sends '
      'without marking them as failed',() async {
    final api=_TransientApi(503);
    final vault=_CiphertextVault();
    final coordinator=OrbitMessagingCoordinator(
      api:api,cipher:_CountingProvider(),vault:vault);
    final thread=OrbitConversation(id:'pending-thread',kind:'direct',
      peerId:'peer',groupEpoch:1,createdAt:DateTime.utc(2026));
    final initial=await coordinator.sendText(thread,'Private queued text');
    expect(initial.queued,isTrue);
    expect(api.attempts,1);
    api.canSendMessages=false;
    final paused=await coordinator.retryPending();
    expect(paused.sent,0);
    expect(paused.needsReview,0);
    expect(api.attempts,1);
    expect(vault.reviewed,isEmpty);
    expect(vault.queued,hasLength(1));
    api.canSendMessages=true;
    api.failOnPublish=false;
    final restored=await coordinator.retryPending();
    expect(restored.sent,1);
    expect(restored.needsReview,0);
    expect(vault.acknowledged,contains(initial.clientId));
  });

  test('Sticker sends and reactions remain encrypted device envelopes',() async {
    final api=_OutboundApi();
    final vault=_CiphertextVault();
    final thread=OrbitConversation(
      id:'sticker-thread',kind:'direct',peerId:'peer',groupEpoch:1,
      createdAt:DateTime.utc(2026));
    final messenger=OrbitMessagingCoordinator(
      api:api,cipher:_CountingProvider(),vault:vault);
    final sent=await messenger.sendSticker(
      thread,const OrbitChatSticker('orbit-heart'));
    expect(sent.accepted,isTrue);
    expect(vault.packets.single.kind,'sticker');
    expect(OrbitChatSticker.tryParse(vault.previews.single.text)?.id,
      'orbit-heart');
    expect(vault.packets.single.envelopes.length,2);
    expect(vault.packets.single.toJson().keys, isNot(contains('id')));
    final reaction=await messenger.sendReaction(
      thread,targetId:'message-id',selected:'❤️');
    expect(reaction.accepted,isTrue);
    expect(vault.packets.last.kind,'reaction');
  });

}
