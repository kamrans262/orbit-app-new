import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/moments/data/orbit_moment_repository.dart';

void main(){
  test('Legacy Laravel UTC and explicitly zoned timestamps represent the same instant',(){
    final expected=DateTime.utc(2026,12,15,12,30);
    for(final stamp in [
      '2026-12-15 12:30:00',
      '2026-12-15T12:30:00',
      '2026-12-15T12:30:00Z',
      '2026-12-15T17:30:00+05:00',
      '2026-12-15T07:30:00-05:00',
    ]){
      final moment=OrbitLiveMoment.fromJson({
        'id':'moment','creator_id':'owner','media_id':'media',
        'context_id':'self','published_at':stamp,
      });
      expect(moment.publishedAt.isUtc,isTrue);
      expect(moment.publishedAt,expected);
      expect(DateTime.utc(2026,12,15,12,30,10).difference(moment.publishedAt).inMinutes,0);
    }
  });
  test('Legacy fractional seconds are retained',(){
    expect(OrbitLiveMoment.parsePublishedAt('2026-12-15 12:30:00.123456'),
      DateTime.utc(2026,12,15,12,30,0,123,456));
  });
}
