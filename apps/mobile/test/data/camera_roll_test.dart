import 'package:day30/data/camera_roll.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fingerprints match to the second', () {
    Fingerprint at(DateTime takenAt) => Fingerprint(
      takenAt: takenAt,
      duration: const Duration(seconds: 4),
      sizeBytes: 1000,
      fileName: 'IMG_0001.MOV',
    );

    expect(
      at(DateTime.utc(2026, 12, 11, 9, 30, 0, 400)),
      at(DateTime.utc(2026, 12, 11, 9, 30).toLocal()),
    );
    expect(
      at(DateTime.utc(2026, 12, 11, 9, 30)),
      isNot(at(DateTime.utc(2026, 12, 11, 9, 30, 1))),
    );
  });
}
