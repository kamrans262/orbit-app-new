import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  const owner='test-owner';
  const installation='a184ec0b-5f71-4e75-a142-b04c36c07859';
  const user={'id':owner,'display_name':'Member','username':'member','verified_methods':['google']};
  setUp(()=>FlutterSecureStorage.setMockInitialValues({
    'orbit.identity.user_id.v1':owner,
    'orbit.identity.installation.v1':installation,
  }));
  test('Android server exchange opts in without changing legacy token payload',()async{
    for(final serverExchange in [false,true]){
      final client=OrbitIdentityClient(client:MockClient((request)async{
        expect(request.url.path,'/api/v1/auth/google');
        final body=jsonDecode(request.body) as Map;
        expect(body['id_token'],'test-provider-token');
        expect(body['device_public_id'],installation);
        if(serverExchange){
          expect(body['token_type'],'google');
        }else{
          expect(body.containsKey('token_type'),isFalse);
        }
        return http.Response(jsonEncode({'data':{
          'access_token':'fresh-access','refresh_token':'fresh-refresh','user':{'id':owner}
        }}),200);
      }));
      await client.exchangeGoogleToken('test-provider-token',androidServerExchange:serverExchange);
    }
  });
  for(final entry in <int,OrbitRestoreState>{
    200:OrbitRestoreState.authenticated,403:OrbitRestoreState.deviceRegistration,
    409:OrbitRestoreState.deletionPending,503:OrbitRestoreState.offlineProfile,
  }.entries){
    test('Fresh Google session checks server once and handles status ${entry.key}',()async{
      final paths=<String>[];
      final client=OrbitIdentityClient(client:MockClient((request)async{
        final path=request.url.path;
        paths.add(path);
        if(path.endsWith('/auth/google'))return http.Response(jsonEncode({'data':{
          'access_token':'fresh-access','refresh_token':'fresh-refresh','user':{'id':owner}
        }}),200);
        if(path.endsWith('/me')){
          expect(request.headers['Authorization'],'Bearer fresh-access');
          return http.Response(jsonEncode(entry.key==200?{'data':user}:
            {'message':entry.key==409?'Account pending deletion':'Unavailable'}),entry.key);
        }
        fail('Unexpected request: $path');
      }));
      await client.exchangeGoogleToken('test-provider-token');
      expect(await client.verifyFreshGoogleSession(),entry.value);
      expect(paths,['/api/v1/auth/google','/api/v1/me']);
    });
  }
}
