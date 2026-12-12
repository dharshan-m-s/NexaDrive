import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/core/utils/file_kind.dart';

void main() {
  test('common image extensions are classified as images', () {
    for (final name in <String>[
      'a.jpg',
      'b.jpeg',
      'c.PNG',
      'd.png',
      'e.webp',
      'f.gif',
      'g.bmp',
      'h.heic',
      'i.heif',
      'j.tif',
      'k.tiff',
      'l.svg',
      'm.avif',
      'n.raw',
      'o.dng',
      'p.cr2',
    ]) {
      expect(FileKind.category(name: name, type: 'file'), Category.image,
          reason: name);
    }
  });

  test('video extensions are classified as videos', () {
    for (final name in <String>[
      'a.mp4',
      'b.mkv',
      'c.mov',
      'd.webm',
      'e.avi',
      'f.3gp',
      'g.m4v'
    ]) {
      expect(FileKind.category(name: name, type: 'file'), Category.video,
          reason: name);
    }
  });

  test('audio, document, sheet and archive extensions classify correctly', () {
    expect(FileKind.category(name: 'a.mp3', type: 'file'), Category.audio);
    expect(FileKind.category(name: 'a.flac', type: 'file'), Category.audio);
    expect(FileKind.category(name: 'a.pdf', type: 'file'), Category.pdf);
    expect(FileKind.category(name: 'a.docx', type: 'file'), Category.document);
    expect(FileKind.category(name: 'a.xlsx', type: 'file'), Category.document);
    expect(FileKind.category(name: 'a.zip', type: 'file'), Category.archive);
    expect(FileKind.category(name: 'a.iso', type: 'file'), Category.archive);
  });

  test('unknown and extensionless files are unknown', () {
    expect(FileKind.category(name: 'archive', type: 'file'), Category.unknown);
    expect(FileKind.category(name: 'noext', type: 'file'), Category.unknown);
    expect(
        FileKind.category(name: 'weird.xyz', type: 'file'), Category.unknown);
  });

  test('multi-part filenames only use the last extension', () {
    expect(
        FileKind.category(name: 'pack.tar.gz', type: 'file'), Category.archive);
    expect(
        FileKind.category(name: 'report.pdf.txt', type: 'file'), Category.text);
  });

  test('extensions are case-insensitive', () {
    expect(FileKind.ext('A.PDF'), 'pdf');
    expect(FileKind.formatOf('A.PDF'), FileFormat.pdf);
  });

  test('mimeFor maps known extensions and falls back to octet-stream', () {
    expect(
      FileKind.mimeFor(name: 'app.apk', type: 'file'),
      'application/vnd.android.package-archive',
    );
    expect(
      FileKind.mimeFor(name: 'book.epub', type: 'file'),
      'application/epub+zip',
    );
    expect(
      FileKind.mimeFor(name: 'doc.docx', type: 'file'),
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    );
    expect(
      FileKind.mimeFor(name: 'font.ttf', type: 'file'),
      'font/ttf',
    );
    expect(
      FileKind.mimeFor(name: 'font.woff2', type: 'file'),
      'font/woff2',
    );
    expect(
      FileKind.mimeFor(name: 'model.obj', type: 'file'),
      'model/obj',
    );
    expect(
      FileKind.mimeFor(name: 'model.stl', type: 'file'),
      'model/stl',
    );
    expect(
      FileKind.mimeFor(name: 'model.blend', type: 'file'),
      'model/blend',
    );
    expect(
      FileKind.mimeFor(name: 'model.fbx', type: 'file'),
      'application/x-fbx',
    );
    expect(
      FileKind.mimeFor(name: 'cad.dwg', type: 'file'),
      'application/autodesk.dwg',
    );
    expect(
      FileKind.mimeFor(name: 'cad.step', type: 'file'),
      'application/step',
    );
    expect(
      FileKind.mimeFor(name: 'data.db', type: 'file'),
      'application/x-sqlite3',
    );
    expect(
      FileKind.mimeFor(name: 'cert.pem', type: 'file'),
      'application/x-pem-file',
    );
    expect(
      FileKind.mimeFor(name: 'ca.crt', type: 'file'),
      'application/x-x509-ca-cert',
    );
    expect(
      FileKind.mimeFor(name: 'mystery.zzz', type: 'file'),
      'application/octet-stream',
    );
    expect(
      FileKind.mimeFor(name: 'folder', type: 'folder'),
      'application/vnd.nexadrive.folder',
    );
  });

  test('format marks identify each format family', () {
    expect(FileKind.formatMark(FileFormat.pdf), 'PDF');
    expect(FileKind.formatMark(FileFormat.word), 'DOC');
    expect(FileKind.formatMark(FileFormat.sheet), 'XLS');
    expect(FileKind.formatMark(FileFormat.slides), 'PPT');
    expect(FileKind.formatMark(FileFormat.text), 'TXT');
    expect(FileKind.formatMark(FileFormat.code), '</>');
    expect(FileKind.formatMark(FileFormat.archive, 'bundle.zip'), 'ZIP');
    expect(FileKind.formatMark(FileFormat.audio), 'AUD');
    expect(FileKind.formatMark(FileFormat.video), 'VID');
    expect(FileKind.formatMark(FileFormat.image), 'IMG');
  });
}
