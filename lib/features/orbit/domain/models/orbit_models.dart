import 'dart:typed_data';

class OrbitPersonData {
  const OrbitPersonData({
    required this.id,
    required this.name,
    required this.imagePath,
    required this.markerX,
    required this.markerY,
    this.isNew = false,
    this.imageBytes,
    this.avatarMediaId,this.momentBytes,this.momentId,
    this.allowFriendAvatarLookup=false,
  });

  final String id;
  final String name;
  final String? imagePath;
  final Uint8List? imageBytes,momentBytes;
  final String? avatarMediaId,momentId;
  final bool allowFriendAvatarLookup;

  /// Relative map position in the 0..1 range.
  final double markerX;
  final double markerY;
  final bool isNew;
}

class OrbitGiftData {
  const OrbitGiftData({required this.id, required this.emoji, this.label});

  final String id;
  final String emoji;
  final String? label;
}
