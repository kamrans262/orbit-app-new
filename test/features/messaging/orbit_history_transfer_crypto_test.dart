import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/features/messaging/data/orbit_chat_history_transfer.dart';

Future<OrbitMediaTrustedDevice> device(String id)async{
  final key=await X25519().newKeyPair();
  return OrbitMediaTrustedDevice(id:id,publicKey:(await key.extractPublicKey()).bytes,
    privateKey:await key.extractPrivateKeyBytes());
}
void main(){
  test('History ciphertext is bound to source, destination and canonical message context',()async{
    final source=await device('old'),target=await device('new'),other=await device('other');
    final aad=OrbitHistoryTransferCrypto.context('owner','old','new','m','thread','sender');
    final packet=Map<String,dynamic>.from(await OrbitHistoryTransferCrypto.seal(source,
      target.publicKey,aad,'private chat text'));
    expect(packet.toString(),isNot(contains('private chat text')));
    expect(await OrbitHistoryTransferCrypto.open(target,source.publicKey,aad,packet),'private chat text');
    await expectLater(OrbitHistoryTransferCrypto.open(other,source.publicKey,aad,packet),throwsA(anything));
    final changed=OrbitHistoryTransferCrypto.context('owner','old','new','different','thread','sender');
    await expectLater(OrbitHistoryTransferCrypto.open(target,source.publicKey,changed,packet),throwsA(anything));
    await expectLater(OrbitHistoryTransferCrypto.open(target,other.publicKey,aad,packet),throwsA(anything));
  });
}
