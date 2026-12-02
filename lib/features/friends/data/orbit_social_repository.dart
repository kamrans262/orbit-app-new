import 'dart:async';
import '../../profile/data/orbit_profile_avatar_service.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../../presence/data/orbit_presence_models.dart';
import '../../welcome/domain/models/nearby_person.dart';

/// M4 typed boundary: person preview never invents location, presence,
/// Circle membership, photos or favorite state which backend does not return.
class OrbitPerson {
  const OrbitPerson({
    required this.id,
    required this.name,
    required this.username,
    this.relationship = 'none',
    this.canPing,
    this.canMessage,
    this.presence,
    this.avatarMediaId,
  });
  final String id;
  final String name;
  final String username;
  final String relationship;
  final bool? canPing;
  final bool? canMessage;
  final OrbitPresenceMember? presence;
  final String? avatarMediaId;

  static OrbitPresenceMember? _parsePresence(Object? raw, String id) {
    if(raw is! Map)return null;
    try {
      final member=OrbitPresenceMember.fromJson(Map<String,dynamic>.from(raw));
      return member.userId==id&&member.validAt(DateTime.now())?member:null;
    }catch(_){return null;}
  }

  factory OrbitPerson.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) throw const FormatException('Invalid person ID');
    final displayName = (json['display_name'] as String?)?.trim() ?? '';
    final username = (json['username'] as String?)?.trim() ?? '';
    return OrbitPerson(
      id: id,
      name: displayName.isNotEmpty ? displayName : (username.isEmpty ? 'Orbit user' : username),
      username: username,
      relationship: json['relationship'] as String? ?? 'none',
      canPing: json['can_ping'] as bool?,
      canMessage: json['can_message'] as bool?,
      presence: _parsePresence(json['presence'],id),
      avatarMediaId: json['avatar_media_id'] is String && (json['avatar_media_id'] as String).length==36
          ?json['avatar_media_id'] as String:null,
    );
  }
}

class OrbitFriendRequest {
  const OrbitFriendRequest({required this.id, required this.person});
  final String id;
  final OrbitPerson person;

  factory OrbitFriendRequest.fromJson(Map<String, dynamic> json) {
    final person = json['person'];
    if (person is! Map) throw const FormatException('Missing request person');
    return OrbitFriendRequest(
      id: json['id'] as String,
      person: OrbitPerson.fromJson(Map<String, dynamic>.from(person)),
    );
  }
}

class OrbitFriendPage<T> {
  const OrbitFriendPage({
    required this.items, required this.page, required this.hasMore,
    this.revision = 0,
  });
  final List<T> items;
  final int page;
  final bool hasMore;
  final int revision;
}

class OrbitNearbyResult {
  const OrbitNearbyResult(this.people,{required this.limited});
  final List<NearbyPerson> people;
  final bool limited;
}

/// Feature-first repository; delegates *all* network/auth errors centrally.
class OrbitSocialRepository {
  OrbitSocialRepository({OrbitIdentityClient? identity})
      : _identity = identity ?? OrbitIdentityClient.instance;
  final OrbitIdentityClient _identity;

  Future<Map<String, dynamic>> _request(String method, String path,
      {Map<String, Object?>? body}) async {
    final json = await _identity.socialRequest(method, path, body: body);
    final payload = json['data'];
    if (payload is! Map) throw const FormatException('Invalid social API response');
    return Map<String, dynamic>.from(payload);
  }

  OrbitFriendPage<T> _page<T>(Map<String, dynamic> json,
      T Function(Map<String, dynamic>) parse) {
    final rows = json['items'];
    if (rows is! List) throw const FormatException('Invalid social page');
    return OrbitFriendPage<T>(
      items: rows.map((row) => parse(Map<String, dynamic>.from(row as Map))).toList(growable: false),
      page: (json['page'] as num?)?.toInt() ?? 1,
      hasMore: json['has_more'] == true,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
    );
  }

  Future<OrbitFriendPage<OrbitPerson>> suggestions() async =>
      _page(await _request('GET', '/people/suggestions'), OrbitPerson.fromJson);

  Future<OrbitFriendPage<OrbitPerson>> friends({int page = 1}) async =>
      _page(await _request('GET', '/friends?page=$page'), OrbitPerson.fromJson);

  Future<OrbitFriendPage<OrbitFriendRequest>> requests(String direction,
      {int page = 1}) async {
    if (direction != 'incoming' && direction != 'outgoing') {
      throw ArgumentError.value(direction, 'direction');
    }
    return _page(await _request('GET', '/friends/requests?direction=$direction&page=$page'),
        OrbitFriendRequest.fromJson);
  }

  Future<OrbitFriendPage<OrbitPerson>> search(String query, {int page = 1}) async {
    final search = query.trim();
    if (search.length < 2) {
      return OrbitFriendPage<OrbitPerson>(items: const [], page: page, hasMore: false);
    }
    return _page(await _request('GET',
        '/people/search?q=${Uri.encodeQueryComponent(search)}&page=$page'),
        OrbitPerson.fromJson);
  }

  /// Send only a coarse search cell in a POST body, never a precise fix in a URL.
  /// This read does not activate a location share or store another person's position.
  Future<OrbitNearbyResult> nearby({required double latitude,required double longitude}) async {
    if(!latitude.isFinite||!longitude.isFinite||latitude.abs()>90||longitude.abs()>180){
      throw const FormatException('Invalid discovery location.');
    }
    double coarse(double value,double limit)=>
      (((value/0.02).floor()+0.5)*0.02).clamp(-limit,limit).toDouble();
    final payload=await _request('POST','/people/nearby',body:{
      'latitude':coarse(latitude,90),'longitude':coarse(longitude,180),
    });
    final rows=payload['items'];
    if(rows is! List||rows.length>20||payload['radius_km']!=10){
      throw const FormatException('Invalid nearby discovery response.');
    }
    final people=<NearbyPerson>[],seen=<String>{};
    for(final row in rows){
      if(row is! Map)throw const FormatException('Invalid nearby person.');
      final value=Map<String,dynamic>.from(row);
      final p=OrbitPerson.fromJson(value);
      final band=value['distance_band_km'];
      if(p.relationship!='none'||(band!=5&&band!=10)||!seen.add(p.id))continue;
      people.add(NearbyPerson(id:p.id,name:p.name,
        distance:band==5?'Within 5 km':'5–10 km away',imageAsset:''));
    }
    return OrbitNearbyResult(List.unmodifiable(people),limited:payload['limited']==true);
  }

  Future<OrbitPerson> preview(String userId) async =>
      OrbitPerson.fromJson(await _request('GET', '/people/${Uri.encodeComponent(userId)}/preview'));

  Future<void> sendRequest(String id) async {
    await _request('POST', '/friends/requests', body: {'recipient_id': id});
  }

  Future<void> respond(String requestId, String action) async {
    if (!const {'accept','decline','cancel'}.contains(action)) throw ArgumentError.value(action);
    await _request('POST', '/friends/requests/${Uri.encodeComponent(requestId)}/$action');
    if(action=='accept'&&identical(_identity,OrbitIdentityClient.instance))unawaited(OrbitProfileAvatarService.instance.syncOwn(force:true));
  }

  Future<void> removeFriend(String id) async {
    await _request('DELETE', '/friends/${Uri.encodeComponent(id)}');
  }

  Future<OrbitFriendPage<OrbitPerson>> blocks({int page = 1}) async =>
      _page(await _request('GET', '/me/blocks?page=$page'), OrbitPerson.fromJson);

  Future<void> block(String id) async {
    await _request('POST', '/me/blocks', body: {'user_id': id});
  }

  Future<void> unblock(String id) async {
    await _request('DELETE', '/me/blocks/${Uri.encodeComponent(id)}');
  }

  Future<int> currentRevision() async {
    final result = await _request('GET', '/me/social/revision');
    return (result['revision'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, dynamic>> discoverySettings() => _request('GET', '/me/social/discovery');
  Future<Map<String, dynamic>> updateDiscovery(Map<String, Object?> values) =>
      _request('PATCH', '/me/social/discovery', body: values);

  Future<Map<String, dynamic>> createInvite() => _request('POST', '/friends/invites');
  /// Accept a private 43-character invite code or an official Orbit HTTPS
  /// invitation URL; reject third-party lookalike links.
  String invitationCode(String input) {
    final value = input.trim();
    final tokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
    if (tokenPattern.hasMatch(value)) return value;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'indigo-caribou-178970.hostingersite.com' ||
        uri.hasPort && uri.port != 443 ||
        uri.pathSegments.length != 3 ||
        uri.pathSegments[0] != 'invite' ||
        uri.pathSegments[1] != 'friend' ||
        !tokenPattern.hasMatch(uri.pathSegments[2])) {
      throw const FormatException('Invalid Orbit invitation code.');
    }
    return uri.pathSegments[2];
  }

  Future<void> redeemInvite(String input) async {
    await _request('POST', '/friends/invites/redeem',
        body: {'invite_code': invitationCode(input)});
  }

  Future<Map<String, dynamic>> previewInvite(String input) =>
      _request('POST', '/friends/invites/preview',
          body: {'invite_code': invitationCode(input)});

  /// The backend does not read the device's address book. The user must
  /// explicitly select/provide contacts; never upload without consent.
  Future<List<OrbitPerson>> matchContacts(List<Map<String, String>> contacts) async {
    final data = await _request('POST', '/people/contacts/match', body: {
      'consent_confirmed': true,
      'contacts': contacts.map((c) => <String, Object?>{
        'type': c['type'], 'value': c['value'],
      }).toList(),
    });
    final rows = data['items'] as List<dynamic>? ?? [];
    return rows.map((r) => OrbitPerson.fromJson(
      Map<String, dynamic>.from((r as Map)['person'] as Map))).toList(growable: false);
  }
}
