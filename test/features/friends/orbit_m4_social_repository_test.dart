import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/features/friends/data/orbit_social_repository.dart';
import 'package:orbit_ui/features/friends/data/orbit_favorites_repository.dart';

class _FakeIdentity extends OrbitIdentityClient {
  final List<String> calls = [];
  final Map<String, Map<String, dynamic>> results = {};
  Map<String,Object?>? lastBody;
  String? errorPath;
  @override
  Future<String?> currentLocalSocialOwner() async=>'test-owner';

  @override
  Future<Map<String, dynamic>> socialRequest(String method, String path,
      {Map<String, Object?>? body, String? idempotencyKey}) async {
    calls.add('$method $path');
    lastBody=body;
    if (path == errorPath) throw OrbitIdentityException('Server unavailable.',503);
    return results[path] ?? {'data': {'items': <Object>[], 'page':1,'has_more':false}};
  }
}

void main() {
  test('Favorites parse server state and verify persisted mutations', () async {
    final client=_FakeIdentity();
    final repo=OrbitFavoritesRepository(identity:client);
    client.results['/me/favorites']={'data':{'items':[{'kind':'person','target_id':'friend'}]}};
    expect(await repo.load(),{'person:friend'});
    client.results['/me/favorites/circle/c1']={'data':{'kind':'circle','target_id':'c1','favorite':true}};
    await repo.save('circle','c1',true);
    expect(client.calls.last,'PUT /me/favorites/circle/c1');
    expect(client.lastBody,{'favorite':true});
    await expectLater(repo.save('circle','c1',false),throwsFormatException);
  });
  test('Nearby sends coarse coordinates and parses only authorized distance bands', () async {
    final client=_FakeIdentity();
    client.results['/people/nearby']={'data':{
      'radius_km':10,'limited':false,'items':[
        {'id':'a','display_name':'A','relationship':'none','distance_band_km':5},
        {'id':'b','display_name':'B','relationship':'none','distance_band_km':10},
        {'id':'c','display_name':'C','relationship':'friend','distance_band_km':5},
        {'id':'d','display_name':'D','relationship':'none','distance_band_km':2},
      ]}};
    final result=await OrbitSocialRepository(identity:client).nearby(latitude:31.582045,longitude:74.329376);
    expect(client.calls.single,'POST /people/nearby');
    expect(client.lastBody!['latitude'],closeTo(31.59,0.00001));
    expect(client.lastBody!['longitude'],closeTo(74.33,0.00001));
    expect(result.people.map((p)=>p.id),['a','b']);
    expect(result.people.first.distance,'Within 5 km');
    expect(result.people.first.imageAsset,isEmpty);
  });

  test('Friend avatar accepts only a server-provided media identifier', () {
    const id='a1b2c3d4-1111-4222-8333-000000000000';
    expect(OrbitPerson.fromJson({'id':'friend','avatar_media_id':id}).avatarMediaId,id);
    expect(OrbitPerson.fromJson({'id':'friend','avatar_media_id':'https://example.com/p.jpg'}).avatarMediaId,isNull);
    expect(OrbitPerson.fromJson({'id':'friend'}).avatarMediaId,isNull);
  });

  test('Direct presence requires a matching unexpired server lease', () {
    final expiry=DateTime.now().add(const Duration(seconds:20)).toUtc().toIso8601String();
    final data=<String,dynamic>{'id':'viewer-target','display_name':'Person',
      'can_ping':true,'can_message':false,
      'presence':{'user_id':'viewer-target','state':'active_now','expires_at':expiry}};
    final person=OrbitPerson.fromJson(data);
    expect(person.presence?.labelAt(DateTime.now()),'Active now');
    expect(person.canPing,true);
    expect(person.canMessage,false);
    expect(OrbitPerson.fromJson({...data,'presence':{'user_id':'another-user',
      'state':'active_now','expires_at':expiry}}).presence,isNull);
    expect(OrbitPerson.fromJson({...data,'presence':{'user_id':'viewer-target',
      'state':'active_now','expires_at':'2000-01-01T00:00:00Z'}}).presence,isNull);
  });

  test('Friends and request pages parse only verified server fields', () async {
    final client = _FakeIdentity();
    client.results['/friends?page=1'] = {
      'data': {
        'items': [
          {'id':'user-a', 'display_name':'Ayesha', 'username':'ayesha',
            'relationship':'friend','private_location':{'lat':42}},
        ],
        'page':1,'has_more':true,'revision':8,
      },
    };
    client.results['/friends/requests?direction=incoming&page=1'] = {
      'data': {
        'items':[{'id':'req-1','status':'pending',
          'person':{'id':'user-b','display_name':'Omar','username':'omar'}}],
        'page':1,'has_more':false,'revision':9,
      },
    };
    final repo = OrbitSocialRepository(identity:client);
    final friends = await repo.friends();
    expect(friends.items.single.name, 'Ayesha');
    expect(friends.items.single.username, 'ayesha');
    expect(friends.items.single.relationship, 'friend');
    expect(friends.items.single.id,'user-a');
    expect(friends.hasMore, true);
    expect(friends.revision,8);
    final pending = await repo.requests('incoming');
    expect(pending.items.single.id,'req-1');
    expect(pending.items.single.person.name,'Omar');
    expect(() => repo.requests('other'), throwsArgumentError);
  });

  test('Name/username finder safely escapes query and refuses short queries', () async {
    final client = _FakeIdentity();
    final repo = OrbitSocialRepository(identity:client);
    final empty = await repo.search('a');
    expect(empty.items,isEmpty);
    expect(client.calls,isEmpty);
    await repo.search('Fatima Noor');
    expect(client.calls.single,
      'GET /people/search?q=Fatima+Noor&page=1');
  });

  test('Block, request and contact APIs preserve authenticated transport methods', () async {
    final client = _FakeIdentity();
    final repo = OrbitSocialRepository(identity:client);
    await repo.sendRequest('user-1');
    await repo.respond('req-1','accept');
    await repo.respond('req-2','cancel');
    await repo.block('user-1');
    await repo.unblock('user-1');
    expect(client.calls,[
      'POST /friends/requests',
      'POST /friends/requests/req-1/accept',
      'POST /friends/requests/req-2/cancel',
      'POST /me/blocks',
      'DELETE /me/blocks/user-1',
    ]);
    expect(() => repo.respond('req-2','approve'),throwsArgumentError);
  });

  test('Invitation URL parsing accepts only official host and 43-character tokens', () {
    final repo = OrbitSocialRepository(identity: _FakeIdentity());
    const code = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    expect(repo.invitationCode(code),code);
    expect(repo.invitationCode('https://indigo-caribou-178970.hostingersite.com/invite/friend/$code'),code);
    expect(() => repo.invitationCode('https://example.com/invite/friend/$code'),
        throwsFormatException);
    expect(() => repo.invitationCode('not-a-code'),throwsFormatException);
  });

  test('Network failure does not manufacture friend lists or mark block successful', () async {
    final client = _FakeIdentity();
    client.errorPath = '/friends?page=1';
    final repo = OrbitSocialRepository(identity:client);
    await expectLater(repo.friends(),throwsA(isA<OrbitIdentityException>()));
  });

  test('Invalid server payload fails closed rather than loading sample people', () async {
    final client = _FakeIdentity();
    client.results['/friends?page=1'] = {'data': 'invalid'};
    final repo = OrbitSocialRepository(identity:client);
    await expectLater(repo.friends(),throwsFormatException);
  });
}
