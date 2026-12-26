import 'dart:convert';
import 'dart:typed_data';

import '../../playback/stream_facts.dart';
import 'mp4_boxes.dart';
import 'mp4_fragment.dart';

/// What the samples of a track consist of.
class SampleKind {
  SampleKind._(this.name, this.number, this.facts, this.size);

  /// Throws [FormatException].
  factory SampleKind.of(Mp4Track track) {
    final description = BoxReader(track.box.find(['mdia', 'minf', 'stbl', 'stsd']))..skip(4);
    final entry = readBoxes(description.rest).firstOrNull ?? (throw const FormatException('Nothing about the samples'));
    final fixed = track.isVideo ? _lengthOfPicture : _lengthOfSound;
    if (entry.content.length < fixed) {
      throw const FormatException('Too little about the samples');
    }

    int? number;
    final facts = [entry.type, base64Encode(Uint8List.sublistView(entry.content, 0, fixed))];
    for (final box in readBoxes(Uint8List.sublistView(entry.content, fixed))) {
      switch (box.type) {
        case _bitrate:
          break;
        case _stream:
          final stream = _readStream(BoxReader(box));
          number = stream.number;
          facts.addAll(['$number', base64Encode(stream.rest)]);
        case _:
          facts.add(base64Encode(box.bytes));
      }
    }
    final sides = track.isVideo ? ByteData.sublistView(entry.content, _sidesAt) : null;
    return SampleKind._(
      entry.type,
      number,
      facts.join(' '),
      sides == null ? null : (width: sides.getUint16(0), height: sides.getUint16(2)),
    );
  }

  /// How much of a description there is before the boxes in it.
  static const _lengthOfPicture = 78;
  static const _lengthOfSound = 28;

  /// Where a picture says how large it is.
  static const _sidesAt = 24;

  static const _bitrate = 'btrt';
  static const _stream = 'esds';

  /// The letters that stand for it, such as `hvc1`.
  final String name;

  /// Several kinds share the name `mp4a`, and have a number then.
  final int? number;

  /// What the server calls it. Null for what it never makes.
  String? get codec => number == null ? codecsByLetters[name] : _numbered[number];

  static const _numbered = {0x40: 'aac', 0x69: 'mp3', 0x6b: 'mp3'};

  /// All that a decoder has to know. The bitrates are left out, which the server guesses anew whenever it begins.
  final String facts;

  /// Of a picture.
  final ({int width, int height})? size;

  static ({int number, Uint8List rest}) _readStream(BoxReader box) {
    // A tag and a length, which takes as many bytes as it needs.
    void enter() {
      box.nextByte();
      while (box.nextByte() & 0x80 != 0) {}
    }

    enter();
    box.skip(3);
    enter();
    final number = box.nextByte();
    // Among these are the bitrates.
    box.skip(12);
    return (number: number, rest: box.rest);
  }
}
