import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_api.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_cipher.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_coordinator.dart';
import 'package:orbit_ui/features/messaging/data/orbit_messaging_models.dart';

class _ChangingCircle extends OrbitMessagingApi {
  @override
  Future<String> get owner async=>'owner';
  @override
  Future<OrbitMessagingCapabilities> capabilities() async=>
    const OrbitMessagingCapabilities(
      available:true,e2eeClientVerified:true,
      circleEnabled:true,realtimeAvailable:false,pushAvailable:false);
  @override
  Future<OrbitConversation> circle(String id) async=>
    OrbitConversation(id:'chat',circleId:id,kind:'circle',groupEpoch:8,
      createdAt:DateTime.utc(2026),recipientUserIds:['peer']);
  final lookedUp=<String>[];
  @override
  Future<OrbitMessagingKeyDirectory> discoverKeys(String user,{bool consumeOneTimePrekey=true}) async {
    lookedUp.add(user);
    return OrbitMessagingKeyDirectory(user,[OrbitMessagingRemoteDevice(id:'device-$user',identity:'key',signedPrekey:'key',signature:'signature',fingerprint:'fingerprint',signedPrekeyId:1,keyVersion:1)],trustedDeviceCount:1);
  }
}
class _CountingCipher extends OrbitUnconfiguredMessagingCipher {
  _CountingCipher();
  bool encryptInvoked=false;
  int? preparedEpoch;
  @override
  Future<void> verifyPeerIdentity(OrbitMessagingKeyDirectory peer) async {}
  @override
  bool get independentlyVerified=>true;
  @override
  Future<OrbitEncryptedSend> encrypt({
    required String conversationId,required int groupEpoch,
    required String kind,required Uint8List plaintext,
    required Map<String,OrbitMessagingKeyDirectory> recipients}) async {
    encryptInvoked=true;
    throw StateError('Encryption may not run after epoch change.');
  }
}
class _EpochProbe extends _CountingCipher {
  @override
  Future<void> prepareGroupEpoch({required String conversationId,required int groupEpoch,required Map<String,OrbitMessagingKeyDirectory> recipients}) async {
    preparedEpoch=groupEpoch;
    throw OrbitMessagingSecurityException('Stop before encryption for test.',409);
  }
}
void main(){
  test('Circle encryption cannot bypass mandatory sender-key rotation',() async{
    final provider=_CountingCipher();
    await expectLater(provider.prepareGroupEpoch(
      conversationId:'circle-thread',groupEpoch:8,recipients:const {}),
      throwsA(isA<OrbitMessagingSecurityException>()));
    expect(provider.encryptInvoked,isFalse);
  });

  test('New Circle plaintext uses fresh epoch and authorized recipients before encryption',() async{
    final cipher=_EpochProbe();
    final api=_ChangingCircle();
    final coordinator=OrbitMessagingCoordinator(api:api,cipher:cipher);
    final old=OrbitConversation(id:'chat',circleId:'circle',
      kind:'circle',groupEpoch:7,createdAt:DateTime.utc(2026));
    await expectLater(coordinator.sendEncrypted(old,kind:'text',
      data:Uint8List.fromList([65,66,67])),
      throwsA(isA<OrbitMessagingSecurityException>()));
    expect(cipher.encryptInvoked,isFalse);
    expect(cipher.preparedEpoch,8);
    expect(api.lookedUp,['owner','peer']);
  });
}
