import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/features/friends/data/orbit_social_repository.dart';
import 'package:orbit_ui/features/friends/presentation/screens/orbit_discover_friends_screen.dart';
import 'package:orbit_ui/features/welcome/domain/models/nearby_person.dart';
import 'package:orbit_ui/features/welcome/presentation/widgets/nearby_person_tile.dart';

class _NearbyRepository extends OrbitSocialRepository {
  final sent=<String>[];
  Completer<void> pending=Completer<void>();
  @override
  Future<void> sendRequest(String id) {
    sent.add(id);
    return pending.future;
  }
}

const _nearby=NearbyPerson(id:'nearby-1',name:'Nearby member',
  distance:'Within 5 km',imageAsset:'');
const _add=Key('find_friends_nearby_add_nearby-1');

Future<void> _open(WidgetTester tester,_NearbyRepository repo) async {
  await tester.binding.setSurfaceSize(const Size(390,1000));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home:OrbitDiscoverFriendsScreen(
    repository:repo,nearbyPeople:const [_nearby])));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(_add));
}

void main() {
  testWidgets('Nearby plus sends one request and removes confirmed result', (tester) async {
    final repo=_NearbyRepository();
    await _open(tester,repo);
    await tester.tap(find.byKey(_add));
    await tester.pump();
    expect(repo.sent,['nearby-1']);
    expect(tester.widget<NearbyPersonTile>(find.byType(NearbyPersonTile)).enabled,isFalse);
    await tester.tap(find.byKey(_add));
    expect(repo.sent,['nearby-1']);
    repo.pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Friend request sent.'),findsOneWidget);
    expect(find.byKey(_add),findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Rejected nearby request stays retryable and does not claim success', (tester) async {
    final repo=_NearbyRepository();
    await _open(tester,repo);
    await tester.tap(find.byKey(_add));
    await tester.pump();
    repo.pending.completeError(OrbitIdentityException('Person unavailable.',404));
    await tester.pumpAndSettle();
    expect(find.text('Friend request sent.'),findsNothing);
    expect(find.textContaining('not accepting friend requests'),findsOneWidget);
    expect(tester.widget<NearbyPersonTile>(find.byType(NearbyPersonTile)).enabled,isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
