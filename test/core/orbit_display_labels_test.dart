import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/core/formatting/orbit_display_labels.dart';
import 'package:orbit_ui/features/profile/presentation/widgets/orbit_dropdown_field.dart';

void main(){
  test('Duration and status values have readable labels',(){
    expect(OrbitDisplayLabels.duration('one_hour'),'One Hour');
    expect(OrbitDisplayLabels.duration('until_tonight'),'Until Tonight');
    expect(OrbitDisplayLabels.duration('manual'),'Until I Stop');
    expect(OrbitDisplayLabels.duration('always'),'Always');
    expect(OrbitDisplayLabels.duration('until_leaving'),'Until I Leave');
    expect(OrbitDisplayLabels.status('active'),'Active');
    expect(OrbitDisplayLabels.status('unknown_internal_value'),'Unavailable');
  });
  testWidgets('Dropdown shows friendly text but returns original API value',(tester)async{
    String? selected;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:OrbitDropdownField(
      label:'Duration',value:'one_hour',items:const ['one_hour','until_tonight'],
      itemLabel:OrbitDisplayLabels.duration,onChanged:(value)=>selected=value,
    ))));
    expect(find.text('One Hour'),findsOneWidget);
    expect(find.text('one_hour'),findsNothing);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Until Tonight').last);
    await tester.pumpAndSettle();
    expect(selected,'until_tonight');
  });
}
