import '../../auth/data/orbit_identity_client.dart';

/// Owner-private server-confirmed favorites, independent of sharing grants.
class OrbitFavoritesRepository {
  OrbitFavoritesRepository({OrbitIdentityClient? identity})
    :_identity=identity??OrbitIdentityClient.instance;
  final OrbitIdentityClient _identity;
  Future<Set<String>> load() async {
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null)throw StateError('Sign in required.');
    final result=await _identity.socialRequest('GET','/me/favorites');
    if(await _identity.currentLocalSocialOwner()!=owner)throw StateError('Account changed.');
    final raw=result['data'];
    if(raw is! Map||raw['items'] is! List)throw const FormatException('Invalid favorites.');
    return {for(final item in raw['items'] as List)
      if(item is Map && item['kind'] is String && item['target_id'] is String)
        '${item['kind']}:${item['target_id']}'};
  }
  Future<void> save(String kind,String id,bool favorite) async {
    if(!const {'person','circle','group'}.contains(kind))throw ArgumentError.value(kind);
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null)throw StateError('Sign in required.');
    final result=await _identity.socialRequest('PUT','/me/favorites/$kind/${Uri.encodeComponent(id)}',body:{'favorite':favorite});
    if(await _identity.currentLocalSocialOwner()!=owner)throw StateError('Account changed.');
    final data=result['data'];
    if(data is! Map||data['kind']!=kind||data['target_id']!=id||data['favorite']!=favorite)
      throw const FormatException('Favorite not confirmed.');
  }
}
