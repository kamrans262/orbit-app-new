import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orbit_ui/features/media/data/orbit_media_crypto.dart';
import 'package:orbit_ui/features/media/data/orbit_media_repository.dart';

class _AccessRepository extends OrbitMediaRepository {
  _AccessRepository(http.Client client,this.hash):super(client:client);
  final String hash;
  bool denied=false;
  int checks=0;
  @override
  Future<Map<String,dynamic>> control(String method,String path,{
    Map<String,Object?>? body,String? idempotencyKey,
  }) async {
    checks++;
    expect(method,'POST');
    expect(path.endsWith('/access'),isTrue);
    expect(body?['device_id'],'test-device');
    if(denied)throw StateError('Access revoked');
    return {'sha256_ciphertext':hash,'ciphertext_url':'https://private.example.invalid/media'};
  }
}

void main(){
  test('Cached chat media still requires fresh authorization and clears on lifecycle change',() async{
    final dir=await Directory.systemTemp.createTemp('orbit_chat_cache_test_');
    try{
      final plain=Uint8List.fromList([1,2,3,4,5]);
      final sealed=await OrbitMediaCrypto().sealBytes(plain,
        destination:File('${dir.path}/sealed.cipher'),
        ownerId:'test-account',transferId:'123e4567-e89b-12d3-a456-426614174000',
        purpose:'message');
      final cipher=await sealed.file.readAsBytes();
      var downloads=0;
      final client=MockClient((request)async{
        downloads++;
        return http.Response.bytes(cipher,200);
      });
      try{
        final repo=_AccessRepository(client,sealed.sha256);
        Future<Uint8List> load()=>repo.downloadMessageMedia('media-test',
          deviceId:'test-device',contentKey:sealed.key,noncePrefix:sealed.noncePrefix,
          ownerId:sealed.ownerId,transferId:sealed.transferId,purpose:'message',
          variant:'original',expectedPlainBytes:plain.length,maxPlainBytes:1024);
        expect(await load(),plain);
        expect(await load(),plain);
        expect(repo.checks,2);
        expect(downloads,1);
        repo.denied=true;
        await expectLater(load(),throwsStateError);
        expect(downloads,1);
        repo.denied=false;
        repo.clearChatPlaybackCache();
        expect(await load(),plain);
        expect(downloads,2);
      }finally{client.close();}
    }finally{await dir.delete(recursive:true);}
  });
}
