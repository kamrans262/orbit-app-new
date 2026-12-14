import 'dart:async';
import 'package:flutter/material.dart';
import '../features/messaging/data/orbit_messaging_coordinator.dart';
import '../features/auth/data/orbit_identity_client.dart';
import 'package:flutter/services.dart';
import '../features/home/presentation/screens/orbit_live_home_screen.dart';
import '../features/orbit/presentation/screens/orbit_screen.dart';
import '../features/moments/presentation/screens/orbit_live_moments_screen.dart';
import '../features/profile/presentation/screens/orbit_my_profile_screen.dart';
import '../features/moments/presentation/orbit_moment_camera_launcher.dart';

/// A single authenticated navigation owner. Existing tabs are mounted lazily
/// and retained until this account's protected route is disposed.
class OrbitMainTabs extends StatefulWidget {
  const OrbitMainTabs({this.tabBuilder,super.key});
  final Widget Function(int index,ValueChanged<int> select)? tabBuilder;
  @override
  State<OrbitMainTabs> createState()=>_OrbitMainTabsState();
}
class _OrbitMainTabsState extends State<OrbitMainTabs> with WidgetsBindingObserver{
  OrbitMessagingCoordinator? _messaging;
  Timer? _keyRetry;
  bool _registering=false;
  String? _registeredOwner;
  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Only real authenticated tabs, never demo/test builders or background engines.
    if(widget.tabBuilder==null){
      WidgetsBinding.instance.addPostFrameCallback((_)=>unawaited(_registerMessaging()));
      _keyRetry=Timer.periodic(const Duration(seconds:30),(_)=>unawaited(_registerMessaging()));
    }
  }
  Future<void> _registerMessaging() async{
    if(!mounted||widget.tabBuilder!=null||_registering||
        WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
    _registering=true;
    try{
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(!mounted||owner==null||owner.isEmpty||_registeredOwner==owner)return;
      final messenger=_messaging??=OrbitMessagingCoordinator();
      // Existing reviewed native provider, trusted device and server gates.
      if(await messenger.secureReady()&&mounted&&
          await OrbitIdentityClient.instance.currentLocalSocialOwner()==owner){
        _registeredOwner=owner;
      }
    }catch(_){/* Fail closed; next foreground attempt retries. */}
    finally{_registering=false;}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed){_registeredOwner=null;unawaited(_registerMessaging());}
  }
  @override
  void dispose(){
    _keyRetry?.cancel();WidgetsBinding.instance.removeObserver(this);super.dispose();
  }
  int _selected=0;
  final Set<int> _visited={0};
  void _select(int index){
    if(index<0||index>3||index==_selected)return;
    setState((){_selected=index;_visited.add(index);});
  }
  void _camera()=>OrbitMomentCameraLauncher.openLive(context);
  Widget _tab(int index){
    final builder=widget.tabBuilder;
    if(builder!=null)return builder(index,_select);
    switch(index){
      case 0:return OrbitLiveHomeScreen(onTabSelected:_select);
      case 1:return OrbitScreen.live(onTabSelected:_select,onAddPressed:_camera,managedTabs:true);
      case 2:return OrbitLiveMomentsScreen(onTabSelected:_select,managedTabs:true);
      default:return OrbitMyProfileScreen(onTabSelected:_select,onAddPressed:_camera);
    }
  }
  @override
  Widget build(BuildContext context)=>PopScope(
    canPop:_selected==0,
    onPopInvokedWithResult:(didPop,result){if(!didPop&&_selected!=0)_select(0);},
    child:AnnotatedRegion<SystemUiOverlayStyle>(
      value:SystemUiOverlayStyle.dark,
      child:IndexedStack(index:_selected,children:[
        for(var i=0;i<4;i++)TickerMode(enabled:i==_selected,
          child:_visited.contains(i)?_tab(i):const SizedBox.shrink()),
      ]),
    ),
  );
}
