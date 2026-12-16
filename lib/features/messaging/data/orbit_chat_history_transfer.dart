import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';

import '../../auth/data/orbit_identity_client.dart';
import '../../media/data/orbit_media_recipient_keys.dart';
import 'orbit_messaging_api.dart';
import 'orbit_messaging_local_vault.dart';

/// Separate authenticated transfer encryption; never export private device
/// keys, Olm/Megolm ratchets, outboxes, or media keys.
class OrbitHistoryTransferCrypto {
  static final _random=Random.secure();
  static List<int> _randomBytes(int n)=>List.generate(n,(_)=>_random.nextInt(256));
  static List<int> context(String owner,String source,String target,
      String message,String conversation,String sender)=>utf8.encode(jsonEncode([
    'orbit-device-text-history-v1',owner,source,target,message,conversation,sender
  ]));
  static Future<SecretKey> _key(OrbitMediaTrustedDevice local,List<int> remote,
      List<int> salt,List<int> aad)async{
    if(remote.length!=32||salt.length!=24)throw const FormatException('Invalid history key.');
    final secret=await X25519().sharedSecretKey(
      keyPair:SimpleKeyPairData(local.privateKey,
        publicKey:SimplePublicKey(local.publicKey,type:KeyPairType.x25519),
        type:KeyPairType.x25519),
      remotePublicKey:SimplePublicKey(remote,type:KeyPairType.x25519));
    return Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
      secretKey:secret,nonce:salt,info:aad);
  }
  static Future<Map<String,Object?>> seal(OrbitMediaTrustedDevice source,
      List<int> targetPublic,List<int> aad,String text)async{
    final bytes=utf8.encode(text);
    if(bytes.isEmpty||bytes.length>32768)throw const FormatException('Invalid text size.');
    final salt=_randomBytes(24),nonce=_randomBytes(12);
    final box=await AesGcm.with256bits().encrypt(bytes,
      secretKey:await _key(source,targetPublic,salt,aad),nonce:nonce,aad:aad);
    return {'salt_b64':base64Encode(salt),'nonce_b64':base64Encode(nonce),
      'mac_b64':base64Encode(box.mac.bytes),'ciphertext_b64':base64Encode(box.cipherText)};
  }
  static Future<String> open(OrbitMediaTrustedDevice target,List<int> sourcePublic,
      List<int> aad,Map<String,dynamic> packet)async{
    final salt=base64Decode(packet['salt_b64'] as String);
    final nonce=base64Decode(packet['nonce_b64'] as String);
    final mac=base64Decode(packet['mac_b64'] as String);
    final cipher=base64Decode(packet['ciphertext_b64'] as String);
    if(nonce.length!=12||mac.length!=16||cipher.isEmpty||cipher.length>32768){
      throw const FormatException('Invalid history packet.');
    }
    return utf8.decode(await AesGcm.with256bits().decrypt(
      SecretBox(cipher,nonce:nonce,mac:Mac(mac)),
      secretKey:await _key(target,sourcePublic,salt,aad),aad:aad));
  }
}

class OrbitChatHistoryTransfer {
  OrbitChatHistoryTransfer({OrbitIdentityClient? identity}):
    _identity=identity??OrbitIdentityClient.instance;
  final OrbitIdentityClient _identity;
  late final _api=OrbitMessagingApi(identity:_identity);
  late final _vault=OrbitMessagingLocalVault(identity:_identity);
  late final _keys=OrbitMediaRecipientKeys(identity:_identity);
  static const _path='/me/messaging/history-transfer';

  Future<Map<String,dynamic>> status()=>_api.request('GET','$_path/status');

  Future<void> _guard(String owner,bool Function() active)async{
    if(!active()||await _api.owner!=owner||!active()){
      throw StateError('Device transfer stopped or account changed.');
    }
  }
  Future<Map<String,dynamic>> _retry(Future<Map<String,dynamic>> Function() action,
      String owner,bool Function() active)async{
    await _guard(owner,active);
    try{return await action();}
    on OrbitIdentityException catch(e){
      if(e.statusCode!=429)rethrow;
      final delay=e.retryAfter??const Duration(seconds:60);
      if(delay>const Duration(minutes:2))rethrow;
      await Future<void>.delayed(delay+const Duration(seconds:1));
      await _guard(owner,active);
      return action();
    }
  }
  Future<({int accepted,int skipped})> sendTo(String target,
      {required bool Function() active,required void Function(int,int) progress})async{
    final owner=await _api.owner,source=await _identity.trustedMediaDevice();
    await _guard(owner,active);
    if(target==source.id)throw StateError('Choose a different trusted device.');
    final roster=await _keys.discover(audienceKind:'only_me',recipientIds:[owner],purpose:'message');
    final remote=roster.single.devices.singleWhere((d)=>d.id==target);
    var accepted=0,skipped=0,after=0;
    while(true){
      await _guard(owner,active);
      final page=await _vault.transferPage(owner,after:after);
      final packets=<Map<String,Object?>>[];
      for(final message in page.items){
        final aad=OrbitHistoryTransferCrypto.context(owner,source.id,target,
          message.id,message.conversationId,message.senderId);
        packets.add({'message_id':message.id,
          ...await OrbitHistoryTransferCrypto.seal(source,remote.publicKey,aad,message.text)});
      }
      if(packets.isNotEmpty){
        final response=await _retry(()=>_api.request('POST',_path,
          body:{'target_device_id':target,'items':packets}),owner,active);
        final count=response['accepted'];
        if(count is! int||count<0||count>packets.length)throw const FormatException('Invalid transfer receipt.');
        accepted+=count;skipped+=packets.length-count;
        progress(accepted,skipped);
      }
      final next=page.next;
      if(next==null)break;
      after=next;
    }
    return (accepted:accepted,skipped:skipped);
  }

  Future<int> receive({required bool Function() active,
      required void Function(int,int) progress})async{
    final owner=await _api.owner,target=await _identity.trustedMediaDevice();
    var restored=0;
    while(true){
      await _guard(owner,active);
      final page=await _retry(()=>_api.request('GET',_path),owner,active);
      final raw=page['items'];
      if(raw is! List||raw.length>20)throw const FormatException('Invalid transfer inbox.');
      for(final item in raw){
        await _guard(owner,active);
        final row=Map<String,dynamic>.from(item as Map);
        final id=row['message_id'] as String,conversation=row['conversation_id'] as String;
        final sender=row['sender_id'] as String,source=row['source_device_id'] as String;
        if(source==target.id)throw const FormatException('Invalid source device.');
        final aad=OrbitHistoryTransferCrypto.context(owner,source,target.id,id,conversation,sender);
        final text=await OrbitHistoryTransferCrypto.open(target,
          base64Decode(row['source_public_key'] as String),aad,row);
        await _guard(owner,active);
        final inserted=await _vault.saveTransferredText(owner,OrbitLocalDecryptedMessage(
          id:id,conversationId:conversation,senderId:sender,kind:'text',text:text,
          createdAt:DateTime.parse(row['created_at'] as String)));
        try{
          // Acknowledge only after a durable encrypted insert. No native
          // delivered/read receipt is manufactured for a transferred message.
          final ack=await _retry(()=>_api.request('POST',
            '$_path/${Uri.encodeComponent(row['id'] as String)}/ack'),owner,active);
          if(ack['acknowledged']!=true){
            await _vault.discardTransferredText(owner,conversation,id);
            continue;
          }
          if(inserted)restored++;
          progress(restored,0);
        }on OrbitIdentityException catch(e){
          if([403,404,409,410].contains(e.statusCode)&&await _api.owner==owner){
            await _vault.discardTransferredText(owner,conversation,id);
          }
          rethrow;
        }
      }
      if(page['more']!=true)break;
    }
    return restored;
  }
}
