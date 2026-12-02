import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../data/orbit_profile_avatar_service.dart';

class OrbitAuthorizedAvatarImage extends StatefulWidget {
  const OrbitAuthorizedAvatarImage({required this.mediaId,required this.fallback,this.personId,super.key});
  final String? mediaId,personId;
  final Widget fallback;
  @override
  State<OrbitAuthorizedAvatarImage> createState()=>_OrbitAuthorizedAvatarImageState();
}
class _OrbitAuthorizedAvatarImageState extends State<OrbitAuthorizedAvatarImage> with WidgetsBindingObserver {
  Uint8List? _bytes;
  int _generation=0;
  DateTime? _checked;
  bool _loading=false;
  @override
  void initState(){super.initState();WidgetsBinding.instance.addObserver(this);unawaited(_load());}
  @override
  void didUpdateWidget(covariant OrbitAuthorizedAvatarImage oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.mediaId!=widget.mediaId||oldWidget.personId!=widget.personId){++_generation;_bytes=null;_checked=null;_loading=false;unawaited(_load());}
    else if(_checked==null||DateTime.now().difference(_checked!)>=const Duration(seconds:15)){unawaited(_load());}
  }
  Future<void> _load() async{
    final original=widget.mediaId,person=widget.personId;
    if(((original==null||original.isEmpty)&&person==null)||_loading)return;
    _loading=true;final generation=++_generation;
    try{
      final service=OrbitProfileAvatarService.instance;
      final id=original??(person==null?null:await service.referenceForPerson(person));
      final bytes=id==null?null:await service.load(id);
      if(mounted&&generation==_generation&&widget.mediaId==original&&widget.personId==person)setState(()=>_bytes=bytes);
    }catch(_){if(mounted&&generation==_generation)setState(()=>_bytes=null);}
    finally{if(generation==_generation){_loading=false;_checked=DateTime.now();}}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed){unawaited(_load());}
    else if(state==AppLifecycleState.paused||state==AppLifecycleState.hidden||state==AppLifecycleState.detached){++_generation;_loading=false;_checked=null;if(mounted)setState(()=>_bytes=null);}
  }
  @override
  void dispose(){++_generation;WidgetsBinding.instance.removeObserver(this);super.dispose();}
  @override
  Widget build(BuildContext context)=>_bytes!=null&&(widget.mediaId!=null||widget.personId!=null)
    ?Image.memory(_bytes!,fit:BoxFit.cover,errorBuilder:(_,__,___)=>widget.fallback)
    :widget.fallback;
}
