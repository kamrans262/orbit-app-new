import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as maps;
import 'package:url_launcher/url_launcher.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../advertising/data/orbit_advertising_repository.dart';
import '../../advertising/presentation/orbit_ad_visibility.dart';
import '../../billing/presentation/orbit_live_subscription_screen.dart';
import '../../plans/presentation/screens/orbit_live_plan_editor_screen.dart';

/// First-party sponsored map overlay. It does not know the user's GPS, any
/// friend identity, location permission, past trips, or Circle contents.
class OrbitSponsoredMapOverlay extends StatefulWidget {
  const OrbitSponsoredMapOverlay({
    required this.map,required this.revision,required this.friendPositions,
    required this.bottomInset,super.key,
  });
  final maps.GoogleMapController map;
  final int revision;
  final List<Offset> friendPositions;
  final double bottomInset;
  @override State<OrbitSponsoredMapOverlay> createState()=>_OrbitSponsoredMapOverlayState();
}

class _OrbitSponsoredMapOverlayState extends State<OrbitSponsoredMapOverlay>
    with WidgetsBindingObserver {
  final OrbitAdvertisingRepository _ads=OrbitAdvertisingRepository();
  List<({OrbitSponsoredMapPin pin,double x,double y})> _pins=const [];
  final Set<String> _measured={},_measuring={};
  int _serial=0;
  bool _foreground=true;
  @override void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)unawaited(_load());});
  }
  @override void didUpdateWidget(OrbitSponsoredMapOverlay old){
    super.didUpdateWidget(old);
    if(old.map!=widget.map || old.revision!=widget.revision){
      ++_serial;
      _pins=const [];
      unawaited(_load());
    }
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    _foreground=state==AppLifecycleState.resumed;
    if(!_foreground){
      ++_serial;
      if(mounted)setState(()=>_pins=const []);
    }else{unawaited(_load());}
  }
  Future<void> _load()async{
    if(!_foreground||!mounted)return;
    final serial=++_serial,map=widget.map;
    try{
      final bounds=await map.getVisibleRegion();
      if(!mounted||serial!=_serial)return;
      final locations=await _ads.mapPins(
        south:bounds.southwest.latitude,
        north:bounds.northeast.latitude,
        west:bounds.southwest.longitude,
        east:bounds.northeast.longitude,
      );
      if(!mounted||serial!=_serial)return;
      final ratio=!kIsWeb&&defaultTargetPlatform==TargetPlatform.android
        ?MediaQuery.devicePixelRatioOf(context):1.0;
      final size=MediaQuery.sizeOf(context);
      final points=<({OrbitSponsoredMapPin pin,double x,double y})>[];
      for(final pin in locations){
        final position=await map.getScreenCoordinate(
          maps.LatLng(pin.latitude,pin.longitude));
        if(!mounted||serial!=_serial)return;
        final x=position.x/ratio,y=position.y/ratio;
        if(!x.isFinite||!y.isFinite||x<28||y<45||
           x>size.width-28||y>size.height-widget.bottomInset-28)continue;
        if(widget.friendPositions.any((p)=>
          (p.dx-x).abs()<60 && (p.dy-y).abs()<60))continue;
        points.add((pin:pin,x:x,y:y));
      }
      if(mounted&&serial==_serial)setState(()=>_pins=points);
    }catch(_){
      if(mounted&&serial==_serial)setState(()=>_pins=const []);
    }
  }
  Future<void> _impression(OrbitSponsoredMapPin pin,int millis)async{
    final ad=pin.ad;
    if(ad.expired||_measured.contains(ad.id)||!_measuring.add(ad.id))return;
    try{
      if(await _ads.impression(ad,millis)&&mounted)_measured.add(ad.id);
    }catch(_){}
    finally{_measuring.remove(ad.id);}
  }
  Future<void> _action(OrbitSponsoredMapPin pin,String action)async{
    if(action=='why'){
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(dialog)=>AlertDialog(
        title:const Text('Why this ad?'),
        content:const Text('This business sponsors the map area on screen. Orbit does not provide your location, friends, travel history or the people you visit to advertisers.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog),
          child:const Text('Close'))]));
      return;
    }
    if(action=='hide'||action=='report'){
      try{
        if(await _ads.feedback(pin.ad,action)&&mounted){
          setState(()=>_pins=_pins.where((p)=>p.pin.ad.id!=pin.ad.id).toList());
        }
      }catch(_){}
      return;
    }
    if(!mounted)return;
    if(action=='remove'){
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder:(_)=>const OrbitLiveSubscriptionScreen()));
    }else if(action=='meet'){
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder:(_)=>OrbitLivePlanEditorScreen(initialPlace:pin.address)));
    }else if(action=='directions'){
      if(!_measured.contains(pin.ad.id))return;
      try{
        if(!await _ads.click(pin.ad))return;
        final uri=Uri.https('www.google.com','/maps/dir/',{
          'api':'1','destination':'${pin.latitude},${pin.longitude}'});
        await launchUrl(uri,mode:LaunchMode.externalApplication);
      }catch(_){}
    }
  }
  void _open(OrbitSponsoredMapPin pin){
    if(!mounted||pin.ad.expired)return;
    showModalBottomSheet<void>(context:context,backgroundColor:Colors.transparent,
      isScrollControlled:true,builder:(sheet)=>SafeArea(child:Container(
        padding:const EdgeInsets.fromLTRB(20,18,20,26),
        decoration:const BoxDecoration(color:AppColors.white,
          borderRadius:BorderRadius.vertical(top:Radius.circular(24))),
        child:Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            const Icon(Icons.local_offer_outlined,color:AppColors.primaryEnd),
            const SizedBox(width:10),
            Expanded(child:Text(pin.ad.title,maxLines:2,style:const TextStyle(
              fontFamily:AppTypography.fontFamily,fontSize:16,fontWeight:FontWeight.w700))),
            PopupMenuButton<String>(tooltip:'Sponsored options',
              onSelected:(item){
                Navigator.of(sheet).pop();
                unawaited(_action(pin,item));
              },itemBuilder:(_)=>const [
                PopupMenuItem(value:'why',child:Text('Why this ad')),
                PopupMenuItem(value:'hide',child:Text('Hide ad')),
                PopupMenuItem(value:'report',child:Text('Report ad')),
                PopupMenuItem(value:'remove',child:Text('Remove ads')),
              ]),
          ]),
          const SizedBox(height:8),
          const Text('Sponsored',style:TextStyle(fontSize:12,
            color:AppColors.primaryEnd,fontWeight:FontWeight.w600)),
          const SizedBox(height:10),
          ClipRRect(borderRadius:BorderRadius.circular(14),
            child:Image.memory(pin.ad.imageBytes,height:110,
              width:double.infinity,fit:BoxFit.cover)),
          const SizedBox(height:10),
          Text(pin.ad.subtitle,style:const TextStyle(fontSize:14)),
          const SizedBox(height:7),
          Text(pin.address,style:const TextStyle(color:AppColors.textMuted,fontSize:12)),
          if(pin.hours!=null)Text(pin.hours!,
            style:const TextStyle(color:AppColors.textMuted,fontSize:12)),
          const SizedBox(height:18),
          Row(children:[
            Expanded(child:OutlinedButton(onPressed:(){
              Navigator.pop(sheet);
              unawaited(_action(pin,'meet'));},child:const Text('Meet here'))),
            const SizedBox(width:16),
            Expanded(child:ElevatedButton(onPressed:(){
              Navigator.pop(sheet);
              unawaited(_action(pin,'directions'));},child:const Text('Directions'))),
          ]),
        ]),
      )));
  }
  @override void dispose(){
    ++_serial;
    _pins=const [];_measured.clear();_measuring.clear();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override Widget build(BuildContext context)=>Stack(children:[
    for(final point in _pins)
      if(!point.pin.ad.expired)
        Positioned(left:point.x-21,top:point.y-21,
          child:OrbitAdVisibility(
            minimumVisibleMs:point.pin.ad.minimumVisibleMs,
            onVisible:(ms)=>unawaited(_impression(point.pin,ms)),
            child:Material(color:AppColors.white,elevation:3,
              borderRadius:BorderRadius.circular(8),
              child:InkWell(
                borderRadius:BorderRadius.circular(8),
                onTap:()=>_open(point.pin),
                child:const SizedBox(width:42,height:42,
                  child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                    Icon(Icons.local_offer_outlined,size:18,color:AppColors.primaryEnd),
                    Text('Ad',style:TextStyle(fontSize:10,
                      color:AppColors.primaryEnd,fontWeight:FontWeight.w700)),
                  ])),
              ),
            ),
          )),
  ]);
}
