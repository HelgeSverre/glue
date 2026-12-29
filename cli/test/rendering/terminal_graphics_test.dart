import 'dart:convert';
import 'dart:typed_data';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/terminal_graphics.dart';
import 'package:test/test.dart';

/// Builds a minimal valid PNG header with an IHDR chunk of [width]×[height].
Uint8List _fakePng(int width, int height, {int extraBytes = 0}) {
  final out = BytesBuilder();
  // PNG signature
  out.add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  // IHDR length = 13
  out.add(const [0x00, 0x00, 0x00, 0x0D]);
  // 'IHDR'
  out.add(const [0x49, 0x48, 0x44, 0x52]);
  // width & height (big-endian uint32)
  final dims = ByteData(8)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big);
  out.add(dims.buffer.asUint8List());
  // bitDepth=8, colorType=6 (RGBA), compression=0, filter=0, interlace=0
  out.add(const [8, 6, 0, 0, 0]);
  // Placeholder CRC (sniffer only checks header/IHDR dimensions)
  out.add(const [0, 0, 0, 0]);
  if (extraBytes > 0) {
    out.add(Uint8List(extraBytes));
  }
  return out.toBytes();
}

/// Builds a minimal JPEG byte stream containing an APP0 segment followed by a
/// SOF segment ([sofMarker] = 0xC0, 0xC1, or 0xC2) with [width]×[height].
Uint8List _fakeJpeg(int width, int height, {int sofMarker = 0xC0}) {
  final out = BytesBuilder();
  // SOI
  out.add(const [0xFF, 0xD8]);
  // APP0 (JFIF) dummy segment of length 8 (2 length bytes + 6 payload bytes)
  out.add(const [0xFF, 0xE0, 0x00, 0x08, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01]);
  // Extra 0xFF fill byte before SOF marker (allowed by JPEG spec)
  out.add([0xFF, 0xFF, sofMarker]);
  // Segment length = 11 (2 length + 1 precision + 2 height + 2 width + 4 tail)
  out.add([
    0x00,
    0x0B,
    0x08,
    (height >> 8) & 0xFF,
    height & 0xFF,
    (width >> 8) & 0xFF,
    width & 0xFF,
    0x01,
    0x01,
    0x11,
    0x00,
  ]);
  // EOI
  out.add(const [0xFF, 0xD9]);
  return out.toBytes();
}

/// Builds a minimal GIF87a or GIF89a logical screen descriptor.
Uint8List _fakeGif(int width, int height, {bool version89 = true}) {
  return Uint8List.fromList([
    0x47, 0x49, 0x46, 0x38, // GIF8
    version89 ? 0x39 : 0x37, 0x61, // 9a or 7a
    width & 0xFF, (width >> 8) & 0xFF,
    height & 0xFF, (height >> 8) & 0xFF,
    0x80, 0x00, 0x00,
  ]);
}

/// Builds a minimal WebP VP8 (lossy) header.
Uint8List _fakeWebpVp8(int width, int height) {
  return Uint8List.fromList([
    0x52, 0x49, 0x46, 0x46, // RIFF
    0x16, 0x00, 0x00, 0x00, // size
    0x57, 0x45, 0x42, 0x50, // WEBP
    0x56, 0x50, 0x38, 0x20, // 'VP8 '
    0x0A, 0x00, 0x00, 0x00, // chunk size
    0x00, 0x00, 0x00, // 3-byte frame tag (bit 0 == 0 -> keyframe)
    0x9D, 0x01, 0x2A, // VP8 start code
    width & 0xFF, (width >> 8) & 0x3F,
    height & 0xFF, (height >> 8) & 0x3F,
  ]);
}

/// Builds a minimal WebP VP8L (lossless) header.
Uint8List _fakeWebpVp8l(int width, int height) {
  final bits = ((width - 1) & 0x3FFF) | (((height - 1) & 0x3FFF) << 14);
  return Uint8List.fromList([
    0x52, 0x49, 0x46, 0x46, // RIFF
    0x11, 0x00, 0x00, 0x00, // size
    0x57, 0x45, 0x42, 0x50, // WEBP
    0x56, 0x50, 0x38, 0x4C, // 'VP8L'
    0x05, 0x00, 0x00, 0x00, // chunk size
    0x2F, // VP8L signature byte
    bits & 0xFF,
    (bits >> 8) & 0xFF,
    (bits >> 16) & 0xFF,
    (bits >> 24) & 0xFF,
  ]);
}

/// Builds a minimal WebP VP8X (extended) header.
Uint8List _fakeWebpVp8x(int width, int height) {
  final w = width - 1;
  final h = height - 1;
  return Uint8List.fromList([
    0x52, 0x49, 0x46, 0x46, // RIFF
    0x16, 0x00, 0x00, 0x00, // size
    0x57, 0x45, 0x42, 0x50, // WEBP
    0x56, 0x50, 0x38, 0x58, // 'VP8X'
    0x0A, 0x00, 0x00, 0x00, // chunk size = 10
    0x00, 0x00, 0x00, 0x00, // flags
    w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF,
    h & 0xFF, (h >> 8) & 0xFF, (h >> 16) & 0xFF,
  ]);
}

void main() {
  // ── sniffImageDimensions ──────────────────────────────────────────────

  group('sniffImageDimensions', () {
    test('sniffs PNG IHDR dimensions', () {
      final dims = sniffImageDimensions(_fakePng(1920, 1080));
      expect(dims, equals((width: 1920, height: 1080, format: 'png')));
    });

    test('sniffs JPEG SOF0, SOF1, and SOF2 dimensions', () {
      expect(
        sniffImageDimensions(_fakeJpeg(800, 600, sofMarker: 0xC0)),
        equals((width: 800, height: 600, format: 'jpeg')),
      );
      expect(
        sniffImageDimensions(_fakeJpeg(1024, 768, sofMarker: 0xC1)),
        equals((width: 1024, height: 768, format: 'jpeg')),
      );
      expect(
        sniffImageDimensions(
          _fakeJpeg(2560, 1440, sofMarker: 0xC2),
          mimeType: 'image/jpeg',
        ),
        equals((width: 2560, height: 1440, format: 'jpeg')),
      );
    });

    test('sniffs GIF87a and GIF89a logical screen dimensions', () {
      expect(
        sniffImageDimensions(_fakeGif(320, 240, version89: false)),
        equals((width: 320, height: 240, format: 'gif')),
      );
      expect(
        sniffImageDimensions(_fakeGif(640, 480, version89: true)),
        equals((width: 640, height: 480, format: 'gif')),
      );
    });

    test('sniffs WebP VP8, VP8L, and VP8X dimensions', () {
      expect(
        sniffImageDimensions(_fakeWebpVp8(512, 384)),
        equals((width: 512, height: 384, format: 'webp')),
      );
      expect(
        sniffImageDimensions(_fakeWebpVp8l(1200, 900)),
        equals((width: 1200, height: 900, format: 'webp')),
      );
      expect(
        sniffImageDimensions(_fakeWebpVp8x(4096, 2160), mimeType: 'image/webp'),
        equals((width: 4096, height: 2160, format: 'webp')),
      );
    });

    test('falls back to magic bytes when mimeType hint is wrong', () {
      final dims = sniffImageDimensions(
        _fakePng(128, 64),
        mimeType: 'image/jpeg',
      );
      expect(dims, equals((width: 128, height: 64, format: 'png')));
    });

    test('returns null for truncated or non-image bytes', () {
      expect(sniffImageDimensions(const []), isNull);
      expect(sniffImageDimensions(const [0x89, 0x50, 0x4E, 0x47]), isNull);
      expect(sniffImageDimensions(utf8.encode('not an image at all')), isNull);
      expect(sniffImageDimensions(_fakePng(0, 100)), isNull);
    });
  });

  // ── computeImageGrid ──────────────────────────────────────────────────

  group('computeImageGrid', () {
    test('preserves aspect ratio on default 9x18 cells for landscape', () {
      final grid = computeImageGrid(imageWidth: 1920, imageHeight: 1080);
      expect(grid.cols, inInclusiveRange(1, 44));
      expect(grid.rows, inInclusiveRange(1, 10));
      expect(grid.rows, equals(10));
      // Visual aspect: (cols * 9) / (rows * 18) ≈ 1920 / 1080 = 1.778 -> cols = 36
      expect(grid.cols, equals(36));
      final visualAspect = (grid.cols * 9.0) / (grid.rows * 18.0);
      expect(visualAspect, closeTo(1920 / 1080, 0.1));
    });

    test('preserves aspect ratio for portrait images', () {
      final grid = computeImageGrid(imageWidth: 1080, imageHeight: 1920);
      expect(grid.rows, equals(10));
      expect(grid.cols, equals(11));
      final visualAspect = (grid.cols * 9.0) / (grid.rows * 18.0);
      expect(visualAspect, closeTo(1080 / 1920, 0.1));
    });

    test('honors custom cell pixel metrics (10x22)', () {
      final grid = computeImageGrid(
        imageWidth: 1000,
        imageHeight: 1000,
        cellPixelWidth: 10.0,
        cellPixelHeight: 22.0,
        maxCols: 44,
        maxRows: 10,
      );
      // 1:1 square inside 440x220 box -> 220x220 px -> 22 cols x 10 rows
      expect(grid, equals((cols: 22, rows: 10)));
      expect((grid.cols * 10.0) / (grid.rows * 22.0), closeTo(1.0, 0.01));
    });

    test('does not upscale tiny images and clamps sub-cell images to 1x1', () {
      expect(
        computeImageGrid(imageWidth: 18, imageHeight: 36),
        equals((cols: 2, rows: 2)),
      );
      expect(
        computeImageGrid(imageWidth: 4, imageHeight: 4),
        equals((cols: 1, rows: 1)),
      );
    });

    test('bounds huge and ultra-wide images within maxCols x maxRows', () {
      final huge = computeImageGrid(
        imageWidth: 8192,
        imageHeight: 4320,
        maxCols: 40,
        maxRows: 8,
      );
      expect(huge.cols, inInclusiveRange(1, 40));
      expect(huge.rows, inInclusiveRange(1, 8));

      final ultraWide = computeImageGrid(
        imageWidth: 4000,
        imageHeight: 200,
        maxCols: 44,
        maxRows: 10,
      );
      expect(ultraWide.cols, equals(44));
      expect(ultraWide.rows, equals(1));
    });
  });

  // ── KittyPlaceholderGraphics ──────────────────────────────────────────

  group('KittyPlaceholderGraphics', () {
    test('diacritics table has all 297 entries matching Kitty spec', () {
      expect(KittyPlaceholderGraphics.diacritics.length, equals(297));
      expect(KittyPlaceholderGraphics.diacritics.first, equals(0x0305));
      expect(KittyPlaceholderGraphics.diacritics.last, equals(0x1D244));
      // Spot-check Plane-1 entries
      expect(KittyPlaceholderGraphics.diacritics, contains(0x10A0F));
      expect(KittyPlaceholderGraphics.diacritics, contains(0x10A38));
      expect(KittyPlaceholderGraphics.diacritics, contains(0x1D185));
      // All entries are unique
      expect(KittyPlaceholderGraphics.diacritics.toSet().length, equals(297));
    });

    test('encodeVirtualUpload emits single-chunk APC with U=1, f=100, q=2', () {
      final png = _fakePng(100, 50);
      final encoded = KittyPlaceholderGraphics.encodeVirtualUpload(
        imageId: 7,
        placementId: 3,
        pngBytes: png,
        cols: 12,
        rows: 4,
      );
      final b64 = base64.encode(png);
      expect(
        encoded,
        equals('\x1b_Ga=T,f=100,U=1,i=7,p=3,c=12,r=4,q=2,m=0;$b64\x1b\\'),
      );
    });

    test('encodeVirtualUpload splits large payloads into m=1 -> m=0 chunks '
        'that decode cleanly per chunk', () {
      final png = _fakePng(320, 240, extraBytes: 120);
      final wire = KittyPlaceholderGraphics.encodeVirtualUpload(
        imageId: 42,
        placementId: 9,
        pngBytes: png,
        cols: 20,
        rows: 8,
        chunkBytes: 32,
      );
      final chunks = wire
          .split('\x1b\\')
          .where((s) => s.isNotEmpty)
          .map((s) => '$s\x1b\\')
          .toList();
      expect(chunks.length, greaterThan(2));

      expect(
        chunks.first,
        startsWith('\x1b_Ga=T,f=100,U=1,i=42,p=9,c=20,r=8,q=2,m=1;'),
      );
      for (var i = 1; i < chunks.length - 1; i++) {
        expect(chunks[i], startsWith('\x1b_Gm=1;'));
      }
      expect(chunks.last, startsWith('\x1b_Gm=0;'));

      // Verify every single chunk decodes independently via canonical Base64
      // (matching Helge Terminal's decodeCanonicalBase64) and concatenates
      // back to the exact original PNG bytes.
      final rebuilt = BytesBuilder();
      for (var i = 0; i < chunks.length; i++) {
        final body = chunks[i].substring(3, chunks[i].length - 2);
        final b64Part = body.split(';')[1];
        if (i < chunks.length - 1) {
          expect(b64Part.length % 4, equals(0));
        }
        rebuilt.add(base64.decode(b64Part));
      }
      expect(rebuilt.toBytes(), equals(png));
    });

    test(
      'buildPlaceholderLines encodes 24-bit fg imageId, underline '
      'placementId, explicit row/col diacritics, and exact visibleLength',
      () {
        const imageId = 0x123456;
        const placementId = 0x0A0B0C;
        final lines = KittyPlaceholderGraphics.buildPlaceholderLines(
          imageId: imageId,
          placementId: placementId,
          cols: 6,
          rows: 3,
          indent: '   ',
        );
        expect(lines, hasLength(3));

        const expectedFg = '\x1b[38;2;18;52;86m'; // 0x12, 0x34, 0x56
        const expectedUl = '\x1b[58;2;10;11;12m'; // 0x0A, 0x0B, 0x0C

        for (var row = 0; row < 3; row++) {
          final line = lines[row];
          expect(line, startsWith('   $expectedFg$expectedUl'));
          expect(line, endsWith('\x1b[39m\x1b[59m'));
          expect(visibleLength(line), equals(3 + 6));

          // Verify every cell has U+10EEEE + diacritics[row] + diacritics[col].
          final stripped = stripAnsi(line).substring(3);
          final runes = stripped.runes.toList();
          expect(runes.length, equals(6 * 3));
          for (var col = 0; col < 6; col++) {
            expect(runes[col * 3], equals(0x10EEEE));
            expect(
              runes[col * 3 + 1],
              equals(KittyPlaceholderGraphics.diacritics[row]),
            );
            expect(
              runes[col * 3 + 2],
              equals(KittyPlaceholderGraphics.diacritics[col]),
            );
          }
        }
      },
    );

    test('buildPlaceholderLines omits underline SGR when placementId == 0', () {
      final lines = KittyPlaceholderGraphics.buildPlaceholderLines(
        imageId: 5,
        placementId: 0,
        cols: 4,
        rows: 1,
        indent: '',
      );
      expect(lines.single, startsWith('\x1b[38;2;0;0;5m'));
      expect(lines.single, isNot(contains('\x1b[58;2;')));
      expect(lines.single, endsWith('\x1b[39m\x1b[59m'));
      expect(visibleLength(lines.single), equals(4));
    });

    test('encodeDeleteImage, encodeFreeImage, and encodeDeleteAll emit quiet delete APCs', () {
      expect(
        KittyPlaceholderGraphics.encodeDeleteImage(99),
        equals('\x1b_Ga=d,d=i,i=99,q=2;\x1b\\'),
      );
      expect(
        KittyPlaceholderGraphics.encodeFreeImage(99),
        equals('\x1b_Ga=d,d=I,i=99,q=2;\x1b\\'),
      );
      expect(
        KittyPlaceholderGraphics.encodeDeleteAll(),
        equals('\x1b_Ga=d,d=a,q=2;\x1b\\'),
      );
    });
  });

  // ── InlineImageStore ──────────────────────────────────────────────────

  group('InlineImageStore', () {
    test('registers PNG, returns entry with placeholderLines, and drains '
        'upload control sequence once', () {
      final store = InlineImageStore();
      final png = _fakePng(360, 180);
      final entry = store.registerPng(
        bytes: png,
        label: 'diagram.png',
        maxCols: 44,
        maxRows: 10,
      );

      expect(entry.imageId, equals(1));
      expect(entry.placementId, equals(1));
      expect(entry.label, equals('diagram.png'));
      expect(entry.cols, equals(40));
      expect(entry.rows, equals(10));
      expect(store.length, equals(1));
      expect(store.totalBytes, equals(png.length));

      final lines = entry.placeholderLines(indent: '   ');
      expect(lines, hasLength(entry.rows));
      expect(visibleLength(lines.first), equals(3 + entry.cols));

      final pending = store.drainPendingControlSequences();
      expect(pending, hasLength(1));
      expect(pending.single, contains('a=T,f=100,U=1,i=1,p=1,c=40,r=10,q=2'));
      expect(store.drainPendingControlSequences(), isEmpty);
    });

    test('evicts LRU entry when exceeding maxImages and emits a=d,d=i', () {
      final store = InlineImageStore(maxImages: 2);
      final png = _fakePng(90, 90);

      final first = store.registerPng(
        bytes: png,
        label: 'first.png',
        maxCols: 20,
        maxRows: 10,
      );
      final second = store.registerPng(
        bytes: png,
        label: 'second.png',
        maxCols: 20,
        maxRows: 10,
      );
      store.drainPendingControlSequences();

      // Touch first so second becomes least-recently-used.
      expect(store.get(first.imageId), isNotNull);

      final third = store.registerPng(
        bytes: png,
        label: 'third.png',
        maxCols: 20,
        maxRows: 10,
      );

      expect(store.length, equals(2));
      expect(store.get(second.imageId), isNull);
      expect(store.get(first.imageId), isNotNull);
      expect(store.get(third.imageId), isNotNull);

      final seqs = store.drainPendingControlSequences();
      expect(seqs, hasLength(2));
      expect(
        seqs.first,
        equals('\x1b_Ga=d,d=i,i=${second.imageId},q=2;\x1b\\'),
      );
      expect(seqs.last, contains('a=T,f=100,U=1,i=${third.imageId}'));
    });

    test('evicts oldest entries when exceeding maxTotalBytes', () {
      final png = _fakePng(90, 90, extraBytes: 100);
      final store = InlineImageStore(
        maxImages: 10,
        maxTotalBytes: png.length * 2 - 1,
      );

      final first = store.registerPng(
        bytes: png,
        label: 'a.png',
        maxCols: 20,
        maxRows: 10,
      );
      store.drainPendingControlSequences();

      final second = store.registerPng(
        bytes: png,
        label: 'b.png',
        maxCols: 20,
        maxRows: 10,
      );

      expect(store.length, equals(1));
      expect(store.totalBytes, equals(png.length));
      final seqs = store.drainPendingControlSequences();
      expect(seqs.first, contains('a=d,d=i,i=${first.imageId},q=2'));
      expect(seqs.last, contains('i=${second.imageId}'));
    });

    test(
      'clear removes all entries and emits d=I per active image before d=a',
      () {
        final store = InlineImageStore();
        final first = store.registerPng(
          bytes: _fakePng(100, 100),
          label: 'img1.png',
          maxCols: 20,
          maxRows: 10,
        );
        final second = store.registerPng(
          bytes: _fakePng(120, 80),
          label: 'img2.png',
          maxCols: 20,
          maxRows: 10,
        );
        store.clear();

        expect(store.length, equals(0));
        expect(store.totalBytes, equals(0));
        final seqs = store.drainPendingControlSequences();
        expect(
          seqs,
          equals([
            '\x1b_Ga=d,d=I,i=${first.imageId},q=2;\x1b\\',
            '\x1b_Ga=d,d=I,i=${second.imageId},q=2;\x1b\\',
            '\x1b_Ga=d,d=a,q=2;\x1b\\',
          ]),
        );
      },
    );
  });

  // ── Iterm2InlineGraphics ──────────────────────────────────────────────

  group('Iterm2InlineGraphics', () {
    test('encodeInline formats OSC 1337 with optional base64 name', () {
      final bytes = _fakePng(64, 64);
      final b64 = base64.encode(bytes);

      final withName = Iterm2InlineGraphics.encodeInline(
        bytes: bytes,
        cols: 16,
        rows: 8,
        name: 'chart.png',
      );
      expect(
        withName,
        equals(
          '\x1b]1337;File=inline=1;width=16;height=8;'
          'preserveAspectRatio=1;size=${bytes.length};'
          'name=${base64.encode(utf8.encode('chart.png'))}:$b64\x07',
        ),
      );

      final withoutName = Iterm2InlineGraphics.encodeInline(
        bytes: bytes,
        cols: 16,
        rows: 8,
      );
      expect(
        withoutName,
        equals(
          '\x1b]1337;File=inline=1;width=16;height=8;'
          'preserveAspectRatio=1;size=${bytes.length}:$b64\x07',
        ),
      );
    });
  });

  // ── SixelGraphics ─────────────────────────────────────────────────────

  group('SixelGraphics', () {
    test('encodeRgba produces valid DCS framing, raster dims, palette, '
        'and RLE runs', () {
      // 8x12 image: top 6 rows solid red, bottom 6 rows solid blue.
      const width = 8;
      const height = 12;
      final rgba = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final o = (y * width + x) * 4;
          if (y < 6) {
            rgba[o] = 255;
            rgba[o + 1] = 0;
            rgba[o + 2] = 0;
            rgba[o + 3] = 255;
          } else {
            rgba[o] = 0;
            rgba[o + 1] = 0;
            rgba[o + 2] = 255;
            rgba[o + 3] = 255;
          }
        }
      }

      final sixel = SixelGraphics.encodeRgba(
        rgba: rgba,
        width: width,
        height: height,
      );

      expect(sixel, startsWith('\x1bPq"1;1;8;12'));
      expect(sixel, endsWith('\x1b\\'));
      // Red = 100;0;0, Blue = 0;0;100
      expect(sixel, contains('#0;2;100;0;0'));
      expect(sixel, contains('#1;2;0;0;100'));
      // All 6 bits set = 0x3F + 63 = 0x7E ('~'), repeated 8 times via RLE
      expect(sixel, contains('#0!8~-#1!8~'));
    });

    test('encodeRgba quantizes images with more colors than maxColors', () {
      // 16x6 gradient with 96 distinct colors quantized down to maxColors = 8.
      const width = 16;
      const height = 6;
      final rgba = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final o = (y * width + x) * 4;
          rgba[o] = (x * 17) & 0xFF;
          rgba[o + 1] = (y * 42) & 0xFF;
          rgba[o + 2] = ((x + y) * 11) & 0xFF;
          rgba[o + 3] = 255;
        }
      }

      final sixel = SixelGraphics.encodeRgba(
        rgba: rgba,
        width: width,
        height: height,
        maxColors: 8,
      );
      expect(sixel, startsWith('\x1bPq"1;1;16;6'));
      expect(sixel, endsWith('\x1b\\'));
      final paletteDefs = RegExp(r'#(\d+);2;\d+;\d+;\d+').allMatches(sixel);
      expect(paletteDefs.length, inInclusiveRange(1, 8));
    });
  });
}
