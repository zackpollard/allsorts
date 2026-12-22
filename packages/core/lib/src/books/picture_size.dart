import 'dart:typed_data';

import 'book_exception.dart';
import 'zip_archive.dart';

typedef PictureSize = ({int width, int height});

/// How much of a picture's file to look through for its size. The first is enough for nearly all, but a photo
/// can have another photo and a description of its colours in front.
const _starts = [48 * 1024, 1024 * 1024];

/// Finds out how large a picture in a book is without reading all of it. Null when it is broken or does not say.
Future<PictureSize?> measurePicture(ZipArchive archive, ZipEntry entry) async {
  try {
    for (final length in _starts) {
      final start = await archive.readStart(entry, length);
      final size = readPictureSize(start);
      if (size != null || !_isJpeg(start) || start.length < length) {
        return size;
      }
    }
  } on BookException {
    // Whoever turns to it is told.
  }
  return null;
}

bool _isJpeg(Uint8List bytes) => bytes.length > 1 && bytes[0] == 0xff && bytes[1] == 0xd8;

/// Finds out how large a picture is from the first bytes of its file. Null when they do not say.
PictureSize? readPictureSize(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  bool starts(List<int> mark, [int at = 0]) {
    if (bytes.length < at + mark.length) {
      return false;
    }

    return [for (final (index, byte) in mark.indexed) bytes[at + index] == byte].every((isSame) => isSame);
  }

  if (starts(const [0x89, 0x50, 0x4e, 0x47]) && bytes.length >= 24) {
    return (width: data.getUint32(16), height: data.getUint32(20));
  }

  if (starts(const [0x47, 0x49, 0x46]) && bytes.length >= 10) {
    return (width: data.getUint16(6, Endian.little), height: data.getUint16(8, Endian.little));
  }

  if (starts(const [0x42, 0x4d]) && bytes.length >= 26) {
    return (width: data.getInt32(18, Endian.little), height: data.getInt32(22, Endian.little).abs());
  }

  if (starts(const [0x52, 0x49, 0x46, 0x46]) && starts(const [0x57, 0x45, 0x42, 0x50], 8) && bytes.length >= 30) {
    return _readWebp(bytes, data);
  }

  return _isJpeg(bytes) ? _readJpeg(bytes, data) : null;
}

PictureSize? _readWebp(Uint8List bytes, ByteData data) => switch (bytes[15]) {
  // "VP8 ", "VP8L" and "VP8X" each say it in their own way.
  0x20 => (width: data.getUint16(26, Endian.little) & 0x3fff, height: data.getUint16(28, Endian.little) & 0x3fff),
  0x4c => (
    width: (data.getUint32(21, Endian.little) & 0x3fff) + 1,
    height: (data.getUint32(21, Endian.little) >> 14 & 0x3fff) + 1,
  ),
  0x58 => (
    width: (data.getUint32(24, Endian.little) & 0xffffff) + 1,
    height: data.getUint16(27, Endian.little) + (bytes[29] << 16) + 1,
  ),
  _ => null,
};

/// A photo's size stands behind its other facts. Cameras also write down which way they were held.
PictureSize? _readJpeg(Uint8List bytes, ByteData data) {
  var isTurned = false;
  var at = 2;
  while (at + 9 < bytes.length) {
    if (bytes[at] != 0xff) {
      return null;
    }

    final marker = bytes[at + 1];
    if (marker == 0xff) {
      at++;
      continue;
    }

    final isSize = marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc;
    if (isSize) {
      final height = data.getUint16(at + 5);
      final width = data.getUint16(at + 7);
      return isTurned ? (width: height, height: width) : (width: width, height: height);
    }

    final length = data.getUint16(at + 2);
    if (marker == 0xe1) {
      isTurned = _isTurned(Uint8List.sublistView(bytes, at + 4, (at + 2 + length).clamp(at + 4, bytes.length)));
    }
    at += 2 + length;
  }
  return null;
}

/// Whether the camera was held on its side, which swaps width and height.
bool _isTurned(Uint8List exif) {
  const tiff = 6;
  const orientation = 0x0112;
  if (exif.length < tiff + 14 || exif[0] != 0x45 || exif[1] != 0x78) {
    return false;
  }

  final data = ByteData.sublistView(exif, tiff);
  final endian = data.getUint8(0) == 0x49 ? Endian.little : Endian.big;
  final directory = data.getUint32(4, endian);
  if (directory + 2 > data.lengthInBytes) {
    return false;
  }

  final count = data.getUint16(directory, endian);
  for (var entry = directory + 2; entry + 12 <= data.lengthInBytes && entry < directory + 2 + count * 12; entry += 12) {
    if (data.getUint16(entry, endian) == orientation) {
      return data.getUint16(entry + 8, endian) >= 5;
    }
  }
  return false;
}
