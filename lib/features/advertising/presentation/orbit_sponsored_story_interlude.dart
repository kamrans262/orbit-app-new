import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../app/theme/app_colors.dart';
import '../data/orbit_advertising_repository.dart';
import '../../billing/presentation/orbit_live_subscription_screen.dart';
import 'orbit_ad_visibility.dart';

/// Sponsored stories are part of the normal story flow, never a system popup.
/// Only image creatives are supported by the current signed M20 asset pipeline.
/// Video/Google providers require separate native verification before activation.
class OrbitSponsoredStoryInterlude extends StatefulWidget {
  const OrbitSponsoredStoryInterlude({required this.ad,required this.onNext,super.key});
  final OrbitSponsoredDecision ad;
  final VoidCallback onNext;
  @override State<OrbitSponsoredStoryInterlude> createState()=>_OrbitSponsoredStoryInterludeState();
}
class _OrbitSponsoredStoryInterludeState extends State<OrbitSponsoredStoryInterlude>
    with WidgetsBindingObserver {
  Timer? _end;
  bool _viewed=false,_measuring=false,_foreground=true,_done=false,_dialogOpen=false;
  final OrbitAdvertisingRepository _repository=OrbitAdvertisingRepository();
  @override void initState(){
    super.initState();WidgetsBinding.instance.addObserver(this);
    _startAutoAdvance();
  }
  void _startAutoAdvance(){
    _end?.cancel();
    if(_foreground&&!_dialogOpen&&!_done){
      _end=Timer(const Duration(seconds:6),()=>_next());
    }
  }
  void _next({bool skipped=false}){
    if(_done)return;
    _done=true;_end?.cancel();
    // Natural six-second completion is not a user skip.
    if(skipped)unawaited(_repository.feedback(widget.ad,'skip')
      .catchError((Object _)=>false));
    widget.onNext();
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    _foreground=state==AppLifecycleState.resumed;
    if(!_foreground){_end?.cancel();}else if(!_done){
      _startAutoAdvance();
    }
  }
  Future<void> _visible(int milliseconds)async{
    if(!_foreground||_viewed||_measuring||widget.ad.expired)return;
    _measuring=true;
    try{
      if(await _repository.impression(widget.ad,milliseconds))_viewed=true;
    }catch(_){}
    finally{_measuring=false;}
  }
  Future<void> _option(String value)async{
    if(value=='why'){
      _dialogOpen=true;
      _end?.cancel();
      try{
        await showDialog<void>(context:context,builder:(dialog)=>AlertDialog(
        title:const Text('Why this ad?'),
        content:const Text('This is a sponsored story placement. Your private messages, location, friends and viewing history are not shared with the advertiser.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog),
          child:const Text('Close'))]));
      }finally{
        _dialogOpen=false;
        if(mounted)_startAutoAdvance();
      }
    }else if(value=='remove'){
      _dialogOpen=true;
      _end?.cancel();
      try{
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder:(_)=>const OrbitLiveSubscriptionScreen()));
      }finally{
        _dialogOpen=false;
        if(mounted)_startAutoAdvance();
      }
    }else if(value=='hide'||value=='report'){
      try{if(await _repository.feedback(widget.ad,value))_next();}catch(_){}
    }
  }
  Future<void> _open()async{
    if(!_viewed||widget.ad.expired)return;
    try{
      if(await _repository.click(widget.ad))
        await launchUrl(widget.ad.destination,mode:LaunchMode.externalApplication);
    }catch(_){}
  }
  @override void dispose(){
    _end?.cancel();WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override Widget build(BuildContext context){
    return Material(color:AppColors.background,child:SafeArea(
      child:OrbitAdVisibility(
        minimumVisibleMs:widget.ad.minimumVisibleMs,
        onVisible:(elapsed)=>unawaited(_visible(elapsed)),
        child:GestureDetector(
          behavior:HitTestBehavior.opaque,
          onHorizontalDragEnd:(details){
            if((details.primaryVelocity??0)<-180)_next(skipped:true);
          },
          child:Stack(fit:StackFit.expand,children:[
          Positioned.fill(child:Image.memory(widget.ad.imageBytes,
            fit:BoxFit.cover)),
          Positioned.fill(child:IgnorePointer(child:DecoratedBox(
            decoration:BoxDecoration(gradient:LinearGradient(
              begin:Alignment.topCenter,end:Alignment.bottomCenter,
              colors:[Colors.black.withValues(alpha:.6),
                Colors.transparent,Colors.black.withValues(alpha:.7)]))))),
          Positioned(top:20,left:18,right:18,child:Row(children:[
            const Text('Sponsored',style:TextStyle(color:Colors.white,
              fontWeight:FontWeight.w700,fontSize:15)),
            const Spacer(),
            TextButton(onPressed:()=>_next(skipped:true),
              child:const Text('Skip',style:TextStyle(color:Colors.white))),
            PopupMenuButton<String>(
              tooltip:'Sponsored options',
              icon:const Icon(Icons.more_horiz_rounded,color:Colors.white),
              onSelected:(value)=>unawaited(_option(value)),
              itemBuilder:(_)=>const [
                PopupMenuItem(value:'why',child:Text('Why this ad')),
                PopupMenuItem(value:'hide',child:Text('Hide ad')),
                PopupMenuItem(value:'report',child:Text('Report ad')),
                PopupMenuItem(value:'remove',child:Text('Remove ads')),
              ]),
          ])),
          Positioned(bottom:32,left:22,right:22,child:Column(
            mainAxisSize:MainAxisSize.min,children:[
            Text(widget.ad.title,textAlign:TextAlign.center,
              style:const TextStyle(color:Colors.white,fontSize:24,
                fontWeight:FontWeight.w700)),
            const SizedBox(height:9),
            Text(widget.ad.subtitle,textAlign:TextAlign.center,
              style:const TextStyle(color:Colors.white,fontSize:14)),
            const SizedBox(height:18),
            SizedBox(width:double.infinity,child:ElevatedButton(
              onPressed:()=>unawaited(_open()),child:const Text('View offer'))),
          ])),
        ]),
        ),
      ),
    ));
  }
}
