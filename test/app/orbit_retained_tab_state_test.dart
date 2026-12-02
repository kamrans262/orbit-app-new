import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/app/orbit_main_tabs.dart';
import 'package:orbit_ui/core/orbit_read_failure.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/features/friends/data/orbit_favorites_repository.dart';

class _TestTab extends StatefulWidget{
  const _TestTab(this.index,this.select);
  final int index;
  final ValueChanged<int> select;
  @override
  State<_TestTab> createState()=>_TestTabState();
}
class _TestTabState extends State<_TestTab>{
  int count=0;
  @override
  Widget build(BuildContext context)=>Scaffold(body:Column(children:[
    Text('Tab ${widget.index}: $count'),
    TextButton(onPressed:()=>setState(()=>count++),child:const Text('Increment')),
    TextButton(onPressed:()=>widget.select(0),child:const Text('Home')),
    TextButton(onPressed:()=>widget.select(2),child:const Text('Moments')),
  ]));
}
void main(){
  test('Favorites first is stable and preserves all records',(){
    final input=['A','B','C','D'];
    expect(orbitFavoritesFirst(input,(v)=>v=='C'||v=='D'),['C','D','A','B']);
    expect(orbitUpdatedFavorites({'person:A'},'person','C',true),{'person:A','person:C'});
    expect(orbitUpdatedFavorites({'person:A'},'person','A',false),isEmpty);
  });
  test('Rate limit does not mean permission revoked',(){
    expect(orbitTemporaryReadFailure(OrbitIdentityException('Rate limit',429)),isTrue);
    expect(orbitTemporaryReadFailure(OrbitIdentityException('Unavailable')),isTrue);
    for(final status in [401,403,404,409,410,503]){
      expect(orbitTemporaryReadFailure(OrbitIdentityException('Denied',status)),isFalse);
    }
  });
  testWidgets('Moments to Home retains both mounted tab states',(tester)async{
    await tester.pumpWidget(MaterialApp(home:OrbitMainTabs(
      tabBuilder:(index,select)=>_TestTab(index,select),
    )));
    await tester.tap(find.text('Increment'));await tester.pump();
    await tester.tap(find.text('Moments'));await tester.pump();
    await tester.tap(find.text('Increment'));await tester.pump();
    expect(find.text('Tab 2: 1'),findsOneWidget);
    await tester.tap(find.text('Home'));await tester.pump();
    expect(find.text('Tab 0: 1'),findsOneWidget);
    await tester.tap(find.text('Moments'));await tester.pump();
    expect(find.text('Tab 2: 1'),findsOneWidget);
  });
}
