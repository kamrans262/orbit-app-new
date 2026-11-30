import 'package:flutter/material.dart';
import 'package:orbit_ui/features/welcome/data/orbit_circle_onboarding_permissions.dart';
import 'package:orbit_ui/features/circles/presentation/widgets/circle_setting_toggle.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/core/widgets/app_primary_button.dart';
import 'package:orbit_ui/features/circles/data/orbit_circle_repository.dart';
import 'package:orbit_ui/features/circles/presentation/screens/circle_setting_screen.dart';
import 'package:orbit_ui/features/circles/presentation/screens/orbit_live_circle_settings_screen.dart';

class _FakeCircleRepo extends OrbitCircleRepository {
  int writes = 0;
  String? lastName;
  @override
  Future<OrbitCircle> update(String id,
      {String? name, String? color, String? icon}) async {
    writes++;
    lastName = name;
    return OrbitCircle(
      id: id,
      name: name ?? 'Friends',
      colorValue: color,
      ownerId: 'owner-1',
      role: 'owner',
      memberCount: 2,
      revision: writes + 1,
      capabilities: const {'edit': true, 'archive': true},
    );
  }
}

class _FakePermissions extends OrbitCircleOnboardingPermissions {
  _FakePermissions():super('circle-1');
  final values=<bool?>[false,true,false,true,null];
  int writes=0;
  bool cancel=false;
  @override
  Future<List<bool?>> load()async=>List<bool?>.of(values);
  @override
  Future<bool?> set(BuildContext context,int index,bool enabled)async{
    writes++;
    if(cancel)return null;
    values[index]=enabled;
    return enabled;
  }
}

void main() {
  testWidgets('Circle settings load actual consent and persist only confirmed toggles',(tester)async{
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final repo=_FakeCircleRepo();
    final permissions=_FakePermissions();
    const circle=OrbitCircle(id:'circle-1',name:'Friends',ownerId:'owner-1',
      role:'owner',memberCount:2,revision:1,capabilities:{'edit':true,'archive':true});
    await tester.pumpWidget(MaterialApp(home:OrbitLiveCircleSettingsScreen(
      circle:circle,repository:repo,permissions:permissions)));
    await tester.pumpAndSettle();
    CircleSettingToggle toggle(String id)=>tester.widget<CircleSettingToggle>(
      find.byKey(CircleSettingKeys.toggle(id)));
    expect(toggle('moment_sharing').value,true);
    expect(toggle('sos_alerts').value,true);
    expect(toggle('ping').value,false);
    expect(toggle('ping').enabled,true);
    await tester.enterText(find.byType(TextField).first,'Draft name');
    await tester.pump();
    permissions.cancel=true;
    await tester.ensureVisible(find.byKey(CircleSettingKeys.toggle('ping')));
    await tester.tap(find.byKey(CircleSettingKeys.toggle('ping')));
    await tester.pumpAndSettle();
    expect(toggle('ping').value,false);
    permissions.cancel=false;
    await tester.tap(find.byKey(CircleSettingKeys.toggle('ping')));
    await tester.pumpAndSettle();
    expect(toggle('ping').value,true);
    expect(permissions.writes,2);
    expect(repo.writes,0);
    expect(find.text('Draft name'),findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home:OrbitLiveCircleSettingsScreen(
      circle:circle,repository:repo,permissions:permissions)));
    await tester.pumpAndSettle();
    expect(toggle('ping').value,true);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Circle edits are draft-only until primary Save Changes tap',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FakeCircleRepo();
    const circle = OrbitCircle(
      id: 'circle-1',
      name: 'Friends',
      ownerId: 'owner-1',
      role: 'owner',
      memberCount: 2,
      revision: 1,
      capabilities: {'edit': true, 'archive': true},
    );
    await tester.pumpWidget(MaterialApp(
      home: OrbitLiveCircleSettingsScreen(circle: circle, repository: repo, permissions:_FakePermissions()),
    ));
    expect(find.byKey(CircleSettingKeys.saveButton), findsOneWidget);
    expect(find.byKey(CircleSettingKeys.deleteButton), findsOneWidget);
    expect(find.byType(AppPrimaryButton), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Renamed Circle');
    await tester.pump(const Duration(seconds: 2));
    expect(repo.writes, 0);
    final saveButton = find.descendant(
      of: find.byKey(CircleSettingKeys.saveButton),
      matching: find.byType(AppPrimaryButton));
    final save = tester.widget<AppPrimaryButton>(saveButton);
    expect(save.enabled, isTrue);

    await tester.ensureVisible(find.byKey(CircleSettingKeys.saveButton));
    await tester.tap(find.byKey(CircleSettingKeys.saveButton));
    await tester.pumpAndSettle();
    expect(repo.writes, 1);
    expect(repo.lastName, 'Renamed Circle');
    expect(tester.widget<AppPrimaryButton>(saveButton).enabled, isFalse);
    expect(tester.takeException(), isNull);
  });
}
