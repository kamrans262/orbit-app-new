/// M10 private models. Never save coordinates or grants to disk.
abstract final class OrbitChatLocationReference {
  static const legacy='orbit:location-share:v1';
  static const prefix='orbit:location-share:v2:';
  static final _id=RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}
class OrbitLocationPrivacy {
  static const everyoneAudienceId='00000000-0000-4000-8000-000000000000';
  const OrbitLocationPrivacy({required this.ghost,required this.sharing,required this.activity,required this.visibility});
  final bool ghost,sharing;
  final String activity,visibility;
  bool get canShare=>!ghost&&sharing&&const ['Active','While moving'].contains(activity)&&
      const ['Everyone','My Circle','Friends','Selected People'].contains(visibility);
  bool allowsAudience(String type)=>canShare && (type=='everyone'
      ? visibility=='Everyone' : type=='circle'
      ? const ['My Circle','Everyone'].contains(visibility)
      : type=='person' && const ['Friends','Selected People','Everyone'].contains(visibility));
  factory OrbitLocationPrivacy.fromJson(Map<String,dynamic> j)=>OrbitLocationPrivacy(
    ghost:j['ghost']!=false,sharing:j['sharing']==true,
    activity:j['activity'] is String?j['activity'] as String:'Off',
    visibility:j['visibility'] is String?j['visibility'] as String:'Nobody');
}
class OrbitLocationCapabilities {
  const OrbitLocationCapabilities({required this.global,required this.latestTtl,required this.untilLeaving,required this.realtimeAvailable});
  final OrbitLocationPrivacy global;
  final int latestTtl;
  final bool untilLeaving,realtimeAvailable;
  factory OrbitLocationCapabilities.fromJson(Map<String,dynamic> j) {
    final g=j['global'];
    if(g is! Map)throw const FormatException('Invalid location privacy.');
    return OrbitLocationCapabilities(global:OrbitLocationPrivacy.fromJson(Map<String,dynamic>.from(g)),
      latestTtl:(j['latest_ttl_seconds'] as num?)?.toInt()??120,
      untilLeaving:j['until_leaving_available']==true,realtimeAvailable:j['realtime_available']==true);
  }
}
class OrbitLocationShare {
  const OrbitLocationShare({required this.id,required this.audienceType,required this.audienceId,required this.precision,required this.duration,required this.status,this.expiresAt,this.exitRadius});
  final String id,audienceType,audienceId,precision,duration,status;
  final DateTime? expiresAt;
  final int? exitRadius;
  bool get active=>status=='active'&&(expiresAt==null||expiresAt!.isAfter(DateTime.now().toUtc()));
  factory OrbitLocationShare.fromJson(Map<String,dynamic> j) {
    if(j['id'] is! String||j['audience_id'] is! String)throw const FormatException('Invalid grant.');
    final rawExpiry=j['expires_at'];
    // Legacy Laravel SQL timestamps are UTC, never the phone's local time.
    final expiry=rawExpiry is String?DateTime.tryParse(
      RegExp(r'^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d+)?$').hasMatch(rawExpiry)
        ?rawExpiry.replaceFirst(' ','T')+'Z':rawExpiry)?.toUtc():null;
    if(rawExpiry!=null&&expiry==null)throw const FormatException('Invalid location expiry.');
    return OrbitLocationShare(id:j['id'] as String,audienceType:j['audience_type'] as String,
      audienceId:j['audience_id'] as String,precision:j['precision'] as String,
      duration:j['duration'] as String,status:j['status'] as String,
      expiresAt:expiry,
      exitRadius:(j['exit_radius_m'] as num?)?.toInt());
  }
}
class OrbitLocationMarker {
  const OrbitLocationMarker({
    required this.userId, required this.latitude, required this.longitude,
    required this.precision, required this.observedAt,
    required this.ageSeconds, required this.state,
    this.displayName, this.avatarMediaId,
  });
  final String userId, precision, state;
  final String? displayName, avatarMediaId;
  final double latitude, longitude;
  final DateTime observedAt;
  final int ageSeconds;
  String get freshness => (state=='paused'?'Paused · ':'Updated ')+
      ageSeconds.toString()+'s ago';

  factory OrbitLocationMarker.fromJson(Map<String,dynamic> j) {
    final id=j['user_id'],lat=j['latitude'],lng=j['longitude'];
    final age=j['age_seconds'];
    final observed=DateTime.tryParse(j['observed_at'] as String? ?? '');
    if(id is! String||id.isEmpty||lat is! num||lng is! num||
       !lat.toDouble().isFinite||!lng.toDouble().isFinite||
       lat < -90||lat > 90||lng < -180||lng > 180||
       age is! num||age<0||observed==null||
       !['precise','approximate'].contains(j['precision'])||
       !['updated','paused','snapshot'].contains(j['state'])) {
      throw const FormatException('Invalid private marker.');
    }
    final display=j['display_name'];
    final avatar=j['avatar_media_id'];
    return OrbitLocationMarker(
      userId:id,latitude:lat.toDouble(),longitude:lng.toDouble(),
      precision:j['precision'] as String,observedAt:observed.toUtc(),
      ageSeconds:age.toInt(),state:j['state'] as String,
      displayName:display is String && display.trim().isNotEmpty
          ?display.trim():null,
      avatarMediaId:avatar is String && avatar.length==36
          ?avatar:null,
    );
  }
}
class OrbitLocationMapSnapshot {
  const OrbitLocationMapSnapshot({required this.markers,
    required this.serverTime,required this.realtimeAvailable});
  final List<OrbitLocationMarker> markers;
  final DateTime serverTime;
  final bool realtimeAvailable;
  /// Use only this viewer's authorized snapshot and its remaining freshness.
  OrbitLocationMarker? focusMarker(String userId,Duration elapsed){
    if(elapsed.isNegative||elapsed>=const Duration(seconds:120))return null;
    for(final marker in markers){
      if(marker.userId==userId&&marker.ageSeconds+elapsed.inSeconds<120)return marker;
    }
    return null;
  }
  factory OrbitLocationMapSnapshot.fromJson(Map<String,dynamic> j) {
    final list=j['markers'];
    final time=DateTime.tryParse(j['server_time'] as String? ?? '');
    if(list is! List||time==null||j['live_claimed']==true) {
      throw const FormatException('Untrusted map.');
    }
    final markers=<OrbitLocationMarker>[],seen=<String>{};
    for(final raw in list) {
      if(raw is! Map)throw const FormatException('Invalid marker list.');
      final m=OrbitLocationMarker.fromJson(Map<String,dynamic>.from(raw));
      if(m.state=='snapshot'||m.ageSeconds>120||!seen.add(m.userId))continue;
      markers.add(m);
    }
    return OrbitLocationMapSnapshot(markers:List.unmodifiable(markers),
      serverTime:time.toUtc(),realtimeAvailable:j['realtime_available']==true);
  }
}

/// Ephemeral chat-only projection. Never persist to the message vault.
class OrbitChatLocationPreview {
  const OrbitChatLocationPreview(this.marker,this.validUntil);
  final OrbitLocationMarker marker;
  final DateTime validUntil;
  static OrbitChatLocationPreview? parse(Map<String,dynamic> json,String senderId,{bool snapshotOnly=false}){
    final ttl=json['preview_ttl_seconds'];
    // Older API responses have no scoped TTL: fail closed rather than use
    // a general map's potentially precise or differently scoped marker.
    if(ttl is! int||ttl<1||ttl>20)return null;
    if(snapshotOnly){
      final rows=json['markers'];
      if(rows is! List||rows.length!=1||json['live_claimed']!=false)return null;
      final marker=OrbitLocationMarker.fromJson(Map<String,dynamic>.from(rows.single as Map));
      if(marker.userId!=senderId||marker.precision!='approximate'||marker.state!='snapshot'||marker.ageSeconds>3690)return null;
      return OrbitChatLocationPreview(marker,DateTime.now().add(Duration(seconds:ttl)));
    }
    final snapshot=OrbitLocationMapSnapshot.fromJson(json);
    if(snapshot.markers.length!=1)return null;
    final marker=snapshot.markers.single;
    if(marker.userId!=senderId||marker.precision!='approximate'||marker.state=='snapshot'||marker.ageSeconds>=120)return null;
    return OrbitChatLocationPreview(marker,DateTime.now().add(Duration(seconds:ttl)));
  }
}
);
  static String? snapshotId(String? text){
    if(text==null||!text.startsWith(prefix))return null;
    final id=text.substring(prefix.length);
    return _id.hasMatch(id)?id:null;
  }
  static bool isLocation(String? text)=>text==legacy||snapshotId(text)!=null;
  static String encode(String id){
    if(!_id.hasMatch(id))throw const FormatException('Invalid chat share ID.');
    return prefix+id;
  }
}
class OrbitLocationPrivacy {
  static const everyoneAudienceId='00000000-0000-4000-8000-000000000000';
  const OrbitLocationPrivacy({required this.ghost,required this.sharing,required this.activity,required this.visibility});
  final bool ghost,sharing;
  final String activity,visibility;
  bool get canShare=>!ghost&&sharing&&const ['Active','While moving'].contains(activity)&&
      const ['Everyone','My Circle','Friends','Selected People'].contains(visibility);
  bool allowsAudience(String type)=>canShare && (type=='everyone'
      ? visibility=='Everyone' : type=='circle'
      ? const ['My Circle','Everyone'].contains(visibility)
      : type=='person' && const ['Friends','Selected People','Everyone'].contains(visibility));
  factory OrbitLocationPrivacy.fromJson(Map<String,dynamic> j)=>OrbitLocationPrivacy(
    ghost:j['ghost']!=false,sharing:j['sharing']==true,
    activity:j['activity'] is String?j['activity'] as String:'Off',
    visibility:j['visibility'] is String?j['visibility'] as String:'Nobody');
}
class OrbitLocationCapabilities {
  const OrbitLocationCapabilities({required this.global,required this.latestTtl,required this.untilLeaving,required this.realtimeAvailable});
  final OrbitLocationPrivacy global;
  final int latestTtl;
  final bool untilLeaving,realtimeAvailable;
  factory OrbitLocationCapabilities.fromJson(Map<String,dynamic> j) {
    final g=j['global'];
    if(g is! Map)throw const FormatException('Invalid location privacy.');
    return OrbitLocationCapabilities(global:OrbitLocationPrivacy.fromJson(Map<String,dynamic>.from(g)),
      latestTtl:(j['latest_ttl_seconds'] as num?)?.toInt()??120,
      untilLeaving:j['until_leaving_available']==true,realtimeAvailable:j['realtime_available']==true);
  }
}
class OrbitLocationShare {
  const OrbitLocationShare({required this.id,required this.audienceType,required this.audienceId,required this.precision,required this.duration,required this.status,this.expiresAt,this.exitRadius});
  final String id,audienceType,audienceId,precision,duration,status;
  final DateTime? expiresAt;
  final int? exitRadius;
  bool get active=>status=='active'&&(expiresAt==null||expiresAt!.isAfter(DateTime.now().toUtc()));
  factory OrbitLocationShare.fromJson(Map<String,dynamic> j) {
    if(j['id'] is! String||j['audience_id'] is! String)throw const FormatException('Invalid grant.');
    final rawExpiry=j['expires_at'];
    // Legacy Laravel SQL timestamps are UTC, never the phone's local time.
    final expiry=rawExpiry is String?DateTime.tryParse(
      RegExp(r'^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d+)?$').hasMatch(rawExpiry)
        ?rawExpiry.replaceFirst(' ','T')+'Z':rawExpiry)?.toUtc():null;
    if(rawExpiry!=null&&expiry==null)throw const FormatException('Invalid location expiry.');
    return OrbitLocationShare(id:j['id'] as String,audienceType:j['audience_type'] as String,
      audienceId:j['audience_id'] as String,precision:j['precision'] as String,
      duration:j['duration'] as String,status:j['status'] as String,
      expiresAt:expiry,
      exitRadius:(j['exit_radius_m'] as num?)?.toInt());
  }
}
class OrbitLocationMarker {
  const OrbitLocationMarker({
    required this.userId, required this.latitude, required this.longitude,
    required this.precision, required this.observedAt,
    required this.ageSeconds, required this.state,
    this.displayName, this.avatarMediaId,
  });
  final String userId, precision, state;
  final String? displayName, avatarMediaId;
  final double latitude, longitude;
  final DateTime observedAt;
  final int ageSeconds;
  String get freshness => (state=='paused'?'Paused · ':'Updated ')+
      ageSeconds.toString()+'s ago';

  factory OrbitLocationMarker.fromJson(Map<String,dynamic> j) {
    final id=j['user_id'],lat=j['latitude'],lng=j['longitude'];
    final age=j['age_seconds'];
    final observed=DateTime.tryParse(j['observed_at'] as String? ?? '');
    if(id is! String||id.isEmpty||lat is! num||lng is! num||
       !lat.toDouble().isFinite||!lng.toDouble().isFinite||
       lat < -90||lat > 90||lng < -180||lng > 180||
       age is! num||age<0||observed==null||
       !['precise','approximate'].contains(j['precision'])||
       !['updated','paused'].contains(j['state'])) {
      throw const FormatException('Invalid private marker.');
    }
    final display=j['display_name'];
    final avatar=j['avatar_media_id'];
    return OrbitLocationMarker(
      userId:id,latitude:lat.toDouble(),longitude:lng.toDouble(),
      precision:j['precision'] as String,observedAt:observed.toUtc(),
      ageSeconds:age.toInt(),state:j['state'] as String,
      displayName:display is String && display.trim().isNotEmpty
          ?display.trim():null,
      avatarMediaId:avatar is String && avatar.length==36
          ?avatar:null,
    );
  }
}
class OrbitLocationMapSnapshot {
  const OrbitLocationMapSnapshot({required this.markers,
    required this.serverTime,required this.realtimeAvailable});
  final List<OrbitLocationMarker> markers;
  final DateTime serverTime;
  final bool realtimeAvailable;
  /// Use only this viewer's authorized snapshot and its remaining freshness.
  OrbitLocationMarker? focusMarker(String userId,Duration elapsed){
    if(elapsed.isNegative||elapsed>=const Duration(seconds:120))return null;
    for(final marker in markers){
      if(marker.userId==userId&&marker.ageSeconds+elapsed.inSeconds<120)return marker;
    }
    return null;
  }
  factory OrbitLocationMapSnapshot.fromJson(Map<String,dynamic> j) {
    final list=j['markers'];
    final time=DateTime.tryParse(j['server_time'] as String? ?? '');
    if(list is! List||time==null||j['live_claimed']==true) {
      throw const FormatException('Untrusted map.');
    }
    final markers=<OrbitLocationMarker>[],seen=<String>{};
    for(final raw in list) {
      if(raw is! Map)throw const FormatException('Invalid marker list.');
      final m=OrbitLocationMarker.fromJson(Map<String,dynamic>.from(raw));
      if(m.ageSeconds>120||!seen.add(m.userId))continue;
      markers.add(m);
    }
    return OrbitLocationMapSnapshot(markers:List.unmodifiable(markers),
      serverTime:time.toUtc(),realtimeAvailable:j['realtime_available']==true);
  }
}

/// Ephemeral chat-only projection. Never persist to the message vault.
class OrbitChatLocationPreview {
  const OrbitChatLocationPreview(this.marker,this.validUntil);
  final OrbitLocationMarker marker;
  final DateTime validUntil;
  static OrbitChatLocationPreview? parse(Map<String,dynamic> json,String senderId){
    final ttl=json['preview_ttl_seconds'];
    // Older API responses have no scoped TTL: fail closed rather than use
    // a general map's potentially precise or differently scoped marker.
    if(ttl is! int||ttl<1||ttl>20)return null;
    final snapshot=OrbitLocationMapSnapshot.fromJson(json);
    if(snapshot.markers.length!=1)return null;
    final marker=snapshot.markers.single;
    if(marker.userId!=senderId||marker.precision!='approximate'||marker.ageSeconds>=120)return null;
    return OrbitChatLocationPreview(marker,DateTime.now().add(Duration(seconds:ttl)));
  }
}
