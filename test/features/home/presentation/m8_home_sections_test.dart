import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:orbit_ui/features/home/domain/models/home_models.dart';
import 'package:orbit_ui/core/widgets/app_circular_icon_button.dart';
import 'package:orbit_ui/app/theme/app_colors.dart';
import 'package:orbit_ui/features/home/presentation/screens/home_screen.dart';
import 'package:orbit_ui/features/home/presentation/widgets/home_circle_avatar_tile.dart';
import 'package:orbit_ui/features/more_menu/presentation/widgets/more_menu_tile.dart';
import 'package:orbit_ui/features/home/presentation/widgets/home_circle_summary_tile.dart';

Widget buildHome({
  required VoidCallback onCircle,
  bool showCircles=true,
  bool showPeople=true,
  bool showMoments=true,
  double textScale=1.0,
  List<HomeCircleSummaryData>? circles,
}) => MaterialApp(
  builder:(context, child)=>MediaQuery(
    data:MediaQuery.of(context).copyWith(
      textScaler:TextScaler.linear(textScale),
    ),
    child:child!,
  ),
  home:HomeScreen(
    greetingName:'Authorized Member',useLiveDate:true,
    circleSummaries:circles ?? const <HomeCircleSummaryData>[
      HomeCircleSummaryData(id:'c1',name:'Family',role:'member',memberCount:3),
    ],
    showCircleSection:showCircles,
    showPeopleSection:showPeople,showMomentsSection:showMoments,
    onCirclePressed:(_)=>onCircle(),
    peopleSectionTitle:'Friends',planUnavailable:true,
    dashboardNotice:'Some Home sections could not be verified. Retry.',
    onDashboardRetry:(){},
    quickActions:const <QuickActionData>[],
    upcomingPlans:const <UpcomingPlanData>[],
    promoBanner:null,
    favoritePeople:const <FavoritePersonData>[
      FavoritePersonData(id:'u2',name:'Actual Friend',
        status:'Friend',imagePath:''),
    ],
    recentMoments:const <MomentData>[],
    onNotificationPressed:(){},
    onQuickActionPressed:(_){},
    onPlanPressed:(_){},
    onPromoPressed:(){},
    onFavoritePersonPressed:(_){},
    onFavoriteToggle:(_){},
    onMomentPressed:(_){},
    onTabSelected:(_){},
    onAddPressed:(){},
  ),
);

// A stateful route harness exercises the real Home presentation's callbacks,
// route return/cancel and content transitions without network or native hardware.
Widget emptyActionHome({required void Function(String) open,
    Set<String> populated=const {},HomeSectionStatus status=HomeSectionStatus.ready,
    HomeSectionStatus? momentStatus}) {
  return HomeScreen(greetingName:'Orbit member',showCircleSection:true,
    peopleSectionTitle:'Friends',quickActions:const [],promoBanner:null,
    plansStatus:status,circlesStatus:status,friendsStatus:status,momentsStatus:momentStatus??status,
    upcomingPlans:populated.contains('plan')?const [
      UpcomingPlanData(id:'p1',title:'Test Plan',schedule:'Tomorrow',participants:[])]:const [],
    circleSummaries:populated.contains('circle')?const [
      HomeCircleSummaryData(id:'c1',name:'Test Circle',memberCount:1,role:'owner')]:const [],
    favoritePeople:populated.contains('friend')?const [
      FavoritePersonData(id:'f1',name:'Test Friend',status:'Friend',imagePath:'')]:const [],
    recentMoments:populated.contains('moment')?const [
      MomentData(id:'m1',name:'Test Moment',timeLabel:'Just now',imagePath:'')]:const [],
    onCreatePlan:()=>open('plan'),onCreateCircle:()=>open('circle'),
    onFindFriends:()=>open('friend'),onCreateMoment:()=>open('moment'),
    onSeeAllCirclesPressed:(){},onSeeAllFriendsPressed:(){},
    onSeeAllPlansPressed:(){},onSeeAllMomentsPressed:(){},
    onNotificationPressed:(){},onQuickActionPressed:(_){},onPlanPressed:(_){},
    onPromoPressed:(){},onFavoritePersonPressed:(_){},onFavoriteToggle:(_){},
    onMomentPressed:(_){},onTabSelected:(_){},onAddPressed:(){});
}

const _emptyKeys=<String,Key>{
  'plan':Key('home_create_first_plan'),'circle':Key('home_create_first_circle'),
  'friend':Key('home_find_first_friend'),'moment':Key('home_create_first_moment'),
};

void main(){
  testWidgets('Public Circle uses existing rounded plus and preserves row join action', (tester) async {
    var joins=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:HomeCircleSummaryTile(
      data:const HomeCircleSummaryData(id:'public1',name:'Public Circle',memberCount:2,role:'visitor'),
      onTap:()=>joins++,
    ))));
    final plus=find.byKey(const ValueKey('home_join_circle_public1'));
    expect(plus,findsOneWidget);
    final button=tester.widget<AppCircularIconButton>(plus);
    expect(button.icon,Icons.add_rounded);
    expect(button.size,36);
    expect(button.backgroundGradient,AppColors.primaryGradient);
    expect(button.iconColor,Colors.white);
    final ink=tester.widget<Ink>(find.descendant(of:plus,matching:find.byType(Ink)));
    expect((ink.decoration as BoxDecoration).gradient,AppColors.primaryGradient);
    expect(button.semanticLabel,'Join Public Circle');
    expect(find.text('Join'),findsNothing);
    await tester.tap(plus);
    expect(joins,1);
    await tester.tap(find.text('Public Circle'));
    expect(joins,2);
  });

  testWidgets('Verified empty sections retain actions and Moments See all', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,1600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final calls=<String>[];
    await tester.pumpWidget(MaterialApp(home:emptyActionHome(open:calls.add)));
    await tester.pumpAndSettle();
    expect(find.text('See all'),findsOneWidget);
    for(final message in ['No upcoming plans yet.','No active Circles available.',
        'No friends yet.','No recent moments yet.']){
      expect(tester.widget<Text>(find.text(message)).textAlign,TextAlign.center);
    }
    for(final entry in _emptyKeys.entries){
      final action=find.byKey(entry.value);
      expect(action,findsOneWidget);
      expect(find.descendant(of:action,matching:find.byType(AppGradientActionLabel)),findsOneWidget);
      expect(find.descendant(of:action,matching:find.byType(ShaderMask)),findsOneWidget);
      await tester.tap(action);await tester.pumpAndSettle();
    }
    expect(calls,_emptyKeys.keys.toList());
    expect(tester.takeException(),isNull);
  });

  testWidgets('Successful route return replaces only its empty action, cancellation preserves it, removal restores it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,1600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final populated=<String>{};
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(home:StatefulBuilder(builder:(context,setState){
      update=setState;
      return emptyActionHome(populated:populated,open:(kind) async {
        final result=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:(routeContext)=>
          Scaffold(appBar:AppBar(),body:Column(children:[
            Text('Existing $kind workflow'),
            TextButton(onPressed:()=>Navigator.of(routeContext).pop(true),child:const Text('Complete')),
          ]))));
        if(result==true&&context.mounted)setState(()=>populated.add(kind));
      });
    })));
    await tester.pumpAndSettle();
    for(final entry in _emptyKeys.entries){
      await tester.tap(find.byKey(entry.value));await tester.pumpAndSettle();
      expect(find.text('Existing ${entry.key} workflow'),findsOneWidget);
      await tester.pageBack();await tester.pumpAndSettle();
      expect(find.byKey(entry.value),findsOneWidget);
      await tester.tap(find.byKey(entry.value));await tester.pumpAndSettle();
      await tester.tap(find.text('Complete'));await tester.pumpAndSettle();
      expect(find.byKey(entry.value),findsNothing);
      expect(find.text('See all'),findsNWidgets(populated.length+(populated.contains('moment')?0:1)));
      for(final other in _emptyKeys.entries.where((e)=>!populated.contains(e.key))){
        expect(find.byKey(other.value),findsOneWidget);
      }
    }
    update(()=>populated.clear());await tester.pumpAndSettle();
    expect(find.text('See all'),findsOneWidget);
    for(final key in _emptyKeys.values){expect(find.byKey(key),findsOneWidget);}
    expect(tester.takeException(),isNull);
  });

  testWidgets('Loading and failed reads never offer first-item creation as verified empty', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,1600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    for(final status in [HomeSectionStatus.loading,HomeSectionStatus.unavailable]){
      await tester.pumpWidget(MaterialApp(home:emptyActionHome(open:(_){},status:status)));
      await tester.pump();
      for(final key in _emptyKeys.values){expect(find.byKey(key),findsNothing);}
      expect(find.text('No upcoming plans yet.'),findsNothing);
      expect(find.text('No active Circles available.'),findsNothing);
      expect(find.text('No friends yet.'),findsNothing);
      expect(find.text('No recent moments yet.'),findsNothing);
      expect(find.text('See all'),findsOneWidget);
      expect(find.text('Recent Moments'),findsOneWidget);
    }
    expect(tester.takeException(),isNull);
  });

  testWidgets('Unavailable Moment previews retain the Moments rail and healthy sections', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,1600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    for(final populated in [<String>{'plan','circle','friend'},<String>{'plan','circle','friend','moment'}]){
      await tester.pumpWidget(MaterialApp(home:emptyActionHome(open:(_){},
        populated:populated,momentStatus:HomeSectionStatus.unavailable)));
      await tester.pumpAndSettle();
      expect(find.text('Test Plan'),findsOneWidget);
      expect(find.text('Test Circle'),findsOneWidget);
      expect(find.text('Test Friend'),findsOneWidget);
      expect(find.text('Some Moments are temporarily unavailable.'),findsNothing);
      expect(find.text('Retry Moments'),findsNothing);
      expect(find.text('Recent Moments'),findsOneWidget);
      expect(find.text('Pull to refresh Moments.'),populated.contains('moment')?findsNothing:findsOneWidget);
      expect(find.text('No recent moments yet.'),findsNothing);
      expect(find.byKey(_emptyKeys['moment']!),findsNothing);
      expect(find.text('Some Home sections could not be verified.'),findsNothing);
      expect(find.byKey(const ValueKey<String>('moment_m1')),populated.contains('moment')?findsOneWidget:findsNothing);
      expect(find.byKey(const Key('home_retry_moments')),findsNothing);
    }
    await tester.pumpWidget(MaterialApp(home:emptyActionHome(open:(_){},
      populated:const {'plan','circle','friend','moment'})));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_retry_moments')),findsNothing);
    expect(find.text('Recent Moments'),findsOneWidget);
    expect(find.byKey(const ValueKey<String>('moment_m1')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('M24 hidden sections do not render headings or cards', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,1600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildHome(onCircle:(){},showPeople:false,showMoments:false));
    await tester.pumpAndSettle();
    expect(find.text('My Circles'),findsOneWidget);
    expect(find.text('Friends'),findsNothing);
    expect(find.text('Actual Friend'),findsNothing);
    expect(find.text('Recent Moments'),findsNothing);
    expect(tester.takeException(),isNull);
  });
  testWidgets('Home header precedes retry notice and uses gradient icons',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildHome(onCircle:(){}));
    await tester.pumpAndSettle();
    final header = find.byKey(HomeKeys.greeting);
    final notice = find.text('Some Home sections could not be verified. Retry.');
    expect(header, findsOneWidget);
    expect(notice, findsOneWidget);
    expect(tester.getTopLeft(header).dy, lessThan(tester.getTopLeft(notice).dy));
    final findFriends = tester.widget<AppCircularIconButton>(
      find.byKey(HomeKeys.findFriendsButton),
    );
    final notifications = tester.widget<AppCircularIconButton>(
      find.byKey(HomeKeys.notificationButton),
    );
    expect(findFriends.iconGradient, AppColors.primaryGradient);
    expect(notifications.iconGradient, AppColors.primaryGradient);
    expect(tester.takeException(), isNull);
  });

  testWidgets('M8 uses original Orbit Menu row with Circle image and heart', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    var presses=0;
    await tester.pumpWidget(buildHome(onCircle:()=>presses++));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Family'),160,
      scrollable:find.byType(Scrollable).first);
    expect(find.text('My Circles'),findsOneWidget);
    expect(find.text('Friends'),findsOneWidget);
    expect(find.text('Family'),findsOneWidget);
    expect(find.text('3 members'),findsOneWidget);
    // M5 Circles reuse the existing Orbit Menu card proportions.
    // M4 Friends still use their original circular avatar design.
    expect(find.ancestor(
      of:find.text('Family'), matching:find.byType(MoreMenuTile),
    ),findsOneWidget);
    expect(find.byType(HomeCircleSummaryTile),findsOneWidget);
    expect(find.ancestor(
      of:find.text('Actual Friend'),
      matching:find.byType(HomeCircleAvatarTile),
    ),findsOneWidget);
    expect(find.byIcon(Icons.favorite_border_rounded),findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded),findsNothing);
    final menu=find.byType(MoreMenuTile);
    expect(tester.widget<MoreMenuTile>(menu).leadingWidget,isNotNull);
    expect(tester.widget<MoreMenuTile>(menu).trailingWidget,isNotNull);
    await tester.tap(find.text('Family'));
    expect(presses,1);
    expect(tester.takeException(),isNull);
  });

  for (final scale in <double>[1.0, 1.5, 2.0, 3.0]) {
    testWidgets(
      'M8 Orbit Menu Circles cards have no overflow at ${scale}x text',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320,568));
        addTearDown(()=>tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(buildHome(onCircle:(){},textScale:scale));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(HomeKeys.circlesList),160,
          scrollable:find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Family'),findsOneWidget);
        expect(find.text('3 members'),findsOneWidget);
        final height=tester.getSize(find.byKey(HomeKeys.circlesList)).height;
        expect(height,greaterThanOrEqualTo(MoreMenuTile.referenceHeight));
        expect(tester.takeException(),isNull);
      },
    );
  }

  testWidgets('Home shows at most 2 Orbit Menu Circle rows', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    var presses=0;
    await tester.pumpWidget(buildHome(onCircle:()=>presses++,circles:const [
      HomeCircleSummaryData(id:'c1',name:'Family',role:'member',memberCount:3),
      HomeCircleSummaryData(id:'c2',name:'Weekend crew',role:'member',memberCount:5),
      HomeCircleSummaryData(id:'c3',name:'Third Circle',role:'member',memberCount:2),
    ]));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(HomeKeys.circlesList),160,
      scrollable:find.byType(Scrollable).first);
    expect(find.byType(HomeCircleSummaryTile),findsNWidgets(2));
    expect(find.text('Family'),findsOneWidget);
    expect(find.text('Weekend crew'),findsOneWidget);
    expect(find.text('Third Circle'),findsNothing);
    final cards=tester.getSize(find.byKey(HomeKeys.circlesList));
    expect(cards.height,greaterThanOrEqualTo(2 * MoreMenuTile.referenceHeight + 10));
    await tester.tap(find.text('Weekend crew'));
    expect(presses,1);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Narrow Home stacks two menu rows without horizontal overflow',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(300,568));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildHome(onCircle:(){},circles:const [
      HomeCircleSummaryData(id:'c1',name:'Family',role:'member',memberCount:3),
      HomeCircleSummaryData(id:'c2',name:'Weekend crew',role:'member',memberCount:5),
      HomeCircleSummaryData(id:'c3',name:'Third Circle',role:'member',memberCount:2),
    ]));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(HomeKeys.circlesList),160,
      scrollable:find.byType(Scrollable).first);
    expect(find.byType(HomeCircleSummaryTile),findsNWidgets(2));
    expect(find.text('Third Circle'),findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Disabled Plans do not claim an empty deployed plan service', (tester) async {
    await tester.pumpWidget(buildHome(onCircle:(){}));
    await tester.pumpAndSettle();
    expect(find.text('Plans are not available yet.'),findsOneWidget);
    expect(find.text('No upcoming plans yet.'),findsNothing);
  });

  testWidgets('M8 safe error banner and disabled Circle mode work on compact screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320,568));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildHome(
      onCircle:(){},showCircles:false,textScale:2.0,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Some Home sections could not be verified. Retry.'),
      findsOneWidget);
    expect(find.byKey(HomeKeys.circlesList),findsNothing);
    expect(tester.takeException(),isNull);
  });
}
