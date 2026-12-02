import 'package:flutter/material.dart';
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
class _OrbitMainTabsState extends State<OrbitMainTabs>{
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
