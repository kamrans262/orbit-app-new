import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../data/orbit_advertising_repository.dart';
import '../../billing/presentation/orbit_live_subscription_screen.dart';
import 'orbit_ad_visibility.dart';

/// A generic sponsor banner. It never reads person/location/chat data.
/// The backend independently suppresses ads during SOS and for ad-free plans.
class OrbitPersonSponsoredBanner extends StatefulWidget {
  const OrbitPersonSponsoredBanner({super.key});
  @override State<OrbitPersonSponsoredBanner> createState()=>_OrbitPersonSponsoredBannerState();
}
class _OrbitPersonSponsoredBannerState extends State<OrbitPersonSponsoredBanner>
    with WidgetsBindingObserver {
  final OrbitAdvertisingRepository _repository=OrbitAdvertisingRepository();
  OrbitSponsoredDecision? _ad;
  bool _verifiedView=false,_counting=false;
  int _epoch=0;
  @override void initState(){
    super.initState();WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }
  Future<void> _load()async{
    final serial=++_epoch;
    try{
      final ad=await _repository.load(OrbitAdvertisingRepository.personPlacement);
      if(!mounted||serial!=_epoch)return;
      setState((){_ad=ad;_verifiedView=false;_counting=false;});
    }catch(_){
      if(mounted&&serial==_epoch)setState(()=>_ad=null);
    }
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    ++_epoch;
    if(mounted)setState(()=>_ad=null);
    if(state==AppLifecycleState.resumed)unawaited(_load());
  }
  Future<void> _visible(int ms)async{
    final ad=_ad;
    if(ad==null||ad.expired||_verifiedView||_counting)return;
    _counting=true;
    try{
      if(await _repository.impression(ad,ms)&&mounted&&identical(_ad,ad))
        _verifiedView=true;
    }catch(_){}
    finally{_counting=false;}
  }
  Future<void> _option(String value)async{
    final ad=_ad;
    if(ad==null||ad.expired||!mounted)return;
    if(value=='why'){
      await showDialog<void>(context:context,builder:(dialog)=>AlertDialog(
        title:const Text('Why this ad?'),
        content:const Text('This is a general sponsored placement. The person you are viewing, their picture, location and private conversation are never provided to the advertiser.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog),
          child:const Text('Close'))]));
    }else if(value=='remove'){
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder:(_)=>const OrbitLiveSubscriptionScreen()));
    }else if(value=='hide'||value=='report'){
      try{if(await _repository.feedback(ad,value)&&mounted&&identical(_ad,ad))
        setState(()=>_ad=null);}catch(_){}
    }
  }
  Future<void> _open()async{
    final ad=_ad;
    if(ad==null||ad.expired||!_verifiedView)return;
    try{
      if(!await _repository.click(ad))return;
      await launchUrl(ad.destination,mode:LaunchMode.externalApplication);
    }catch(_){}
  }
  @override void dispose(){
    ++_epoch;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override Widget build(BuildContext context){
    final ad=_ad;
    if(ad==null||ad.expired)return const SizedBox.shrink();
    return Padding(padding:const EdgeInsets.only(top:16),child:
      OrbitAdVisibility(
        minimumVisibleMs:ad.minimumVisibleMs,
        onVisible:(ms)=>unawaited(_visible(ms)),
        child:Container(
          decoration:BoxDecoration(
            color:const Color(0xFFF4F0FF),
            borderRadius:BorderRadius.circular(16)),
          padding:const EdgeInsets.all(12),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Row(children:[
              const Text('Sponsored',style:TextStyle(
                fontFamily:AppTypography.fontFamily,fontSize:12,
                color:AppColors.primaryEnd,fontWeight:FontWeight.w600)),
              const Spacer(),
              PopupMenuButton<String>(tooltip:'Ad options',
                onSelected:(value)=>unawaited(_option(value)),
                itemBuilder:(_)=>const [
                  PopupMenuItem(value:'why',child:Text('Why this ad')),
                  PopupMenuItem(value:'hide',child:Text('Hide')),
                  PopupMenuItem(value:'report',child:Text('Report')),
                  PopupMenuItem(value:'remove',child:Text('Remove ads')),
                ]),
            ]),
            Row(children:[
              ClipRRect(borderRadius:BorderRadius.circular(9),
                child:Image.memory(ad.imageBytes,width:56,height:56,fit:BoxFit.cover)),
              const SizedBox(width:12),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(ad.title,maxLines:1,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontWeight:FontWeight.w700,fontSize:14)),
                Text(ad.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(color:AppColors.textMuted,fontSize:12)),
              ])),
              const SizedBox(width:8),
              TextButton(onPressed:()=>unawaited(_open()),
                child:const Text('View')),
            ]),
          ]),
        ),
      ),
    );
  }
}
