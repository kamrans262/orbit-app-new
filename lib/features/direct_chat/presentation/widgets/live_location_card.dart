import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gl;
import '../../../location/data/orbit_location_models.dart';
import '../../../location/presentation/orbit_location_live_map.dart';

import '../../../../app/theme/app_typography.dart';
import '../../../../core/chat/chat_media_image.dart';

class LiveLocationCard extends StatefulWidget {
  const LiveLocationCard({
    this.mapImagePath,
    required this.title,
    required this.subtitle,
    required this.onViewMap,
    this.previewLoader,this.previewExpiresAt,this.expandedMap=false,
    super.key,
  });

  final String? mapImagePath;
  final String title;
  final String subtitle;
  final VoidCallback onViewMap;
  final Future<OrbitChatLocationPreview?> Function()? previewLoader;
  final DateTime? previewExpiresAt;
  final bool expandedMap;

  @override
  State<LiveLocationCard> createState()=>_LiveLocationCardState();
}

class _LiveLocationCardState extends State<LiveLocationCard> with WidgetsBindingObserver {
  OrbitChatLocationPreview? _preview;
  Timer? _poll,_expiry;
  bool _foreground=true,_visible=true,_busy=false,_provider=false;
  int _generation=0;
  bool get _eligible=>widget.previewLoader!=null&&_foreground&&_visible&&
    (widget.previewExpiresAt?.isAfter(DateTime.now())??true);

  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle=WidgetsBinding.instance.lifecycleState;
    _foreground=lifecycle==null||lifecycle==AppLifecycleState.resumed;
    if(widget.previewLoader!=null){
      _poll=Timer.periodic(const Duration(seconds:10),(_)=>unawaited(_refresh()));
    }
  }
  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    final visible=(ModalRoute.of(context)?.isCurrent??true)&&TickerMode.of(context);
    if(_visible!=visible){_visible=visible;if(!visible)_clear();}
    if(_eligible&&_preview==null)unawaited(_refresh());
  }
  @override
  void didUpdateWidget(covariant LiveLocationCard oldWidget){
    super.didUpdateWidget(oldWidget);
    if((oldWidget.previewLoader==null)!=(widget.previewLoader==null)||
        oldWidget.previewExpiresAt!=widget.previewExpiresAt){
      _clear();_poll?.cancel();
      if(widget.previewLoader!=null){
        _poll=Timer.periodic(const Duration(seconds:10),(_)=>unawaited(_refresh()));
        unawaited(_refresh());
      }
    }
  }
  void _clear(){
    ++_generation;_busy=false;_expiry?.cancel();
    if(_preview!=null&&mounted)setState(()=>_preview=null);
  }
  Future<void> _refresh() async{
    if(!_eligible){
      if(widget.previewExpiresAt?.isAfter(DateTime.now())==false)_poll?.cancel();
      _clear();return;
    }
    if(_busy)return;
    _busy=true;
    final generation=++_generation;
    try{
      final provider=await OrbitMapProvider.configured();
      if(!mounted||generation!=_generation||!_eligible)return;
      final preview=await widget.previewLoader!();
      if(!mounted||generation!=_generation||!_eligible)return;
      if(preview==null||!preview.validUntil.isAfter(DateTime.now())){_clear();return;}
      _expiry?.cancel();
      setState((){_preview=preview;_provider=provider;});
      final until=widget.previewExpiresAt;
      final deadline=until!=null&&until.isBefore(preview.validUntil)?until:preview.validUntil;
      _expiry=Timer(deadline.difference(DateTime.now()),_clear);
    }catch(_){
      if(mounted&&generation==_generation)_clear();
    }finally{if(generation==_generation)_busy=false;}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    _foreground=state==AppLifecycleState.resumed;
    if(!_foreground)_clear();else if(_eligible)unawaited(_refresh());
  }
  @override
  void dispose(){
    ++_generation;_poll?.cancel();_expiry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview=_eligible?_preview:null;
    final marker=preview?.marker;
    final title=marker==null?widget.title:
      marker.state=='snapshot'?'Shared location':marker.state=='updated'?'Sharing live location':'Location sharing paused';
    final subtitle=marker==null?widget.subtitle:marker.state=='snapshot'?'Approximate · Sent location':'Approximate · '+marker.freshness;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: DecoratedBox(
        decoration: const BoxDecoration(color: Colors.white),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (widget.mapImagePath != null) SizedBox(
              width: double.infinity,
              height: 118,
              child: ChatMediaImage(
                source: widget.mapImagePath!,
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
              ),
            ),
            if(widget.mapImagePath==null)
              SizedBox(width:double.infinity,height:widget.expandedMap?380:118,
                child:marker!=null&&_provider
                  ?AbsorbPointer(absorbing:!widget.expandedMap,child:gl.GoogleMap(
                    key:ValueKey('chat-map-'+marker.latitude.toString()+'-'+marker.longitude.toString()),
                    initialCameraPosition:gl.CameraPosition(
                      target:gl.LatLng(marker.latitude,marker.longitude),zoom:12),
                    markers:{gl.Marker(markerId:const gl.MarkerId('shared'),
                      position:gl.LatLng(marker.latitude,marker.longitude))},
                    liteModeEnabled:!widget.expandedMap&&Theme.of(context).platform==TargetPlatform.android,
                    myLocationEnabled:false,myLocationButtonEnabled:false,
                    mapToolbarEnabled:false,compassEnabled:false,zoomControlsEnabled:false,
                    scrollGesturesEnabled:widget.expandedMap,zoomGesturesEnabled:widget.expandedMap,
                    tiltGesturesEnabled:false,rotateGesturesEnabled:false,
                  ))
                  :const ColoredBox(color:Color(0xFFF1EAFB),
                    child:Center(child:Icon(Icons.location_on_outlined,
                      color:Color(0xFF7C3AED),size:36))),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: <Widget>[
                  const SizedBox.square(
                    dimension: 30,
                    child: Center(
                      child: ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: _gradientShader,
                        child: Icon(
                          Icons.near_me_outlined,
                          size: 24,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppTypography.fontFamily,
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F1724),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppTypography.fontFamily,
                            fontSize: 11,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF8B95A1),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if(!widget.expandedMap)DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: <Color>[Color(0xFFC857D6), Color(0xFF7C5CFC)],
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        onTap: widget.onViewMap,
                        borderRadius: BorderRadius.circular(18),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          child: Text(
                            'View map',
                            style: TextStyle(
                              fontFamily: AppTypography.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Shader _gradientShader(Rect bounds) => const LinearGradient(
    colors: <Color>[Color(0xFFC857D6), Color(0xFF7C5CFC)],
  ).createShader(bounds);
}
