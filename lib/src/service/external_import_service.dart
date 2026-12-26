import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'local_gallery_service.dart';
import 'log.dart';
import 'path_service.dart';
import '../setting/download_setting.dart';

/// Receives "external comic" manifests (see docs/external-import.md) from other
/// apps via an Intent, copies the pages into the local gallery scan directory
/// and refreshes the local library.
class ExternalImportService extends GetxController {
  static const MethodChannel _channel = MethodChannel('top.jtmonster.jhentai.external_import');

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onManifest' && call.arguments is String) {
        try {
          await importManifest(call.arguments as String);
        } catch (e, s) {
          log.error('external import failed', e, s);
        }
        return true;
      }
      return null;
    });

    _channel.invokeMethod<String>('getPendingImport').then((String? json) {
      if (json != null && json.isNotEmpty) {
        importManifest(json).catchError((e, s) {
          log.error('pending external import failed', e, s);
          return 0;
        });
      }
    }).catchError((_) {});
  }

  /// Returns the number of imported pages.
  Future<int> importManifest(String jsonStr) async {
    final dynamic root = jsonDecode(jsonStr);
    if (root is! Map<String, dynamic>) {
      throw const FormatException('manifest is not a JSON object');
    }
    final Object? version = root['version'];
    if (version != null && version != 1) {
      throw FormatException('unsupported manifest version: $version');
    }
    final dynamic comicRaw = root['comic'] ?? root;
    if (comicRaw is! Map<String, dynamic>) {
      throw const FormatException('manifest.comic missing');
    }
    final Map<String, dynamic> comic = comicRaw;
    final String title = (comic['title'] ?? 'Imported').toString().trim();

    final List<String> pages = <String>[];
    final Object? chapters = comic['chapters'];
    if (chapters is List) {
      for (final Object? ch in chapters) {
        if (ch is Map && ch['pages'] is List) {
          pages.addAll((ch['pages'] as List).map((e) => e.toString()));
        }
      }
    }
    if (pages.isEmpty && comic['pages'] is List) {
      pages.addAll((comic['pages'] as List).map((e) => e.toString()));
    }
    if (pages.isEmpty) {
      throw const FormatException('manifest has no pages');
    }

    final Directory rootDir = Directory(downloadSetting.defaultExtraGalleryScanPath);
    if (!rootDir.existsSync()) {
      await rootDir.create(recursive: true);
    }
    final Directory dir = Directory(p.join(rootDir.path, _safeDirName(title)));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);

    int index = 0;
    for (final String uri in pages) {
      index++;
      final String dest = p.join(dir.path, '${index.toString().padLeft(4, '0')}${_extOf(uri)}');
      await _copyOne(uri, dest);
    }

    // Keep the original manifest for metadata consumers / future UI.
    await File(p.join(dir.path, 'external_comic.json')).writeAsString(jsonStr);

    // Emit ComicInfo.xml so the folder matches the on-disk external comic format.
    final Object? rawTags = comic['tags'];
    final String tags = rawTags is List ? rawTags.map((e) => e.toString()).join(', ') : '';
    final String comicInfo = '<ComicInfo>\n'
        '  <Series>${_xml(title)}</Series>\n'
        '  <Writer>${_xml((comic['author'] ?? '').toString())}</Writer>\n'
        '  <Genre>${_xml(tags)}</Genre>\n'
        '  <PageCount>$index</PageCount>\n'
        '  <LanguageISO>${_xml((comic['language'] ?? '').toString())}</LanguageISO>\n'
        '</ComicInfo>\n';
    await File(p.join(dir.path, 'ComicInfo.xml')).writeAsString(comicInfo);

    await localGalleryService.refreshLocalGalleries();
    log.info('External import done: $title, $index pages -> ${dir.path}');
    return index;
  }

  Future<void> _copyOne(String uri, String dest) async {
    if (uri.startsWith('content:')) {
      await _channel.invokeMethod('copyUri', <String, String>{'uri': uri, 'dest': dest});
      return;
    }
    final String path = uri.startsWith('file://') ? Uri.parse(uri).toFilePath() : uri;
    await File(path).copy(dest);
  }

  static String _xml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _extOf(String uri) {
    final String clean = uri.split('?').first.split('#').first;
    final String ext = p.extension(clean).toLowerCase();
    if (ext == '.jpg' || ext == '.jpeg' || ext == '.png' || ext == '.webp' || ext == '.gif' || ext == '.bmp') {
      return ext;
    }
    return '.jpg';
  }

  /// Folder name: no separators / dot-segments, limited length.
  static String _safeDirName(String title) {
    String s = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').replaceAll('..', '_').trim();
    if (s.isEmpty) s = 'Imported';
    if (s.length > 80) s = s.substring(0, 80);
    return s;
  }
}

ExternalImportService externalImportService = ExternalImportService();
