import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/features/notifications/data/orbit_notification_repository.dart';
import 'package:orbit_ui/features/notifications/presentation/orbit_live_notifications_screen.dart';

class _Identity extends OrbitIdentityClient {
  @override
  Future<String?> currentLocalSocialOwner() async => 'owner';
}

class _Notices extends OrbitNotificationRepository {
  int reads=0;
  @override
  Future<OrbitNotificationPage> page({int limit=20,String? cursor,String? category}) async {
    reads++;
    return const OrbitNotificationPage([],null);
  }
}

void main(){
  testWidgets('Empty inbox stays stable and reloads on pull only',(tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final repo=_Notices();
    await tester.pumpWidget(MaterialApp(home:OrbitLiveNotificationsScreen(repository:repo,identity:_Identity())));
    await tester.pumpAndSettle();
    expect(repo.reads,1);
    expect(find.text('No notifications'),findsOneWidget);
    await tester.pump(const Duration(minutes:2));
    expect(repo.reads,1);
    await tester.drag(find.byType(CustomScrollView),const Offset(0,400));
    await tester.pumpAndSettle();
    expect(repo.reads,2);
    expect(find.text('No notifications'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
