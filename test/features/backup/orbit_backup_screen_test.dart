import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/core/widgets/app_text_field.dart';
import 'package:orbit_ui/core/widgets/app_two_option_segmented_control.dart';
import 'package:orbit_ui/features/backup/presentation/orbit_backup_screen.dart';

void main(){
  testWidgets('Backup uses existing Orbit styling and a single recovery password', (tester) async {
    await tester.pumpWidget(const MaterialApp(home:OrbitBackupScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(AppTwoOptionSegmentedControl),findsOneWidget);
    expect(find.byType(AppTextField),findsOneWidget);
    expect(find.text('Confirm recovery password'),findsNothing);
    expect(find.text('Registered email'),findsNothing);
    expect(find.text('Create & share backup'),findsOneWidget);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText,false);
    await tester.tap(find.text('Restore backup'));
    await tester.pumpAndSettle();
    expect(find.text('Choose backup file'),findsOneWidget);
    expect(find.byType(AppTextField),findsNothing);
    expect(find.text('Registered email'),findsNothing);
    await tester.tap(find.text('Create backup'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText,true);
    expect(tester.takeException(),isNull);
  });
}
