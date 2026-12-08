import 'dart:convert';
import 'dart:io';

/// Expected ordered list of Vanilla ES2022 JS source files under `web/js/` ([D-1424]).
const List<String> expectedWebJsFiles = <String>[
  '01_state_and_api.js',
  '02_markdown_renderer.js',
  '03_pane_left_and_header.js',
  '04_pane_center_chat.js',
  '05_pane_right_kanban.js',
  '06_pane_right_boards_profiles.js',
  '07_pane_right_growth_logs.js',
  '08_ws_and_init.js',
];

const String _cssPlaceholder = '/*__INLINE_CSS__*/';
const String _jsPlaceholder = '/*__INLINE_JS__*/';

/// Normalizes CRLF (`\r\n`) and standalone CR (`\r`) to LF (`\n`) for OS-independent
/// deterministic asset bundling ([D-1325]).
String normalizeLineEndingsToLf(String input) {
  return input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

/// Deterministic in-memory result of bundling `web/` sources into Dart constants ([D-1325]).
class EmbeddedWebBundle {
  const EmbeddedWebBundle({
    required this.styles,
    required this.script,
    required this.indexHtml,
    required this.dartSource,
  });

  final String styles;
  final String script;
  final String indexHtml;
  final String dartSource;
}

/// Pure deterministic bundler operating on in-memory source strings (used by CLI & unit tests).
EmbeddedWebBundle buildEmbeddedWebAssetsFromSources({
  required String htmlTemplate,
  required String cssSource,
  required Map<String, String> jsSourcesByFileName,
}) {
  final normalizedHtml = normalizeLineEndingsToLf(htmlTemplate);
  final normalizedCss = normalizeLineEndingsToLf(cssSource).trimRight();

  final sortedNames = jsSourcesByFileName.keys.toList()..sort();
  if (sortedNames.length != expectedWebJsFiles.length) {
    throw StateError(
      'Expected ${expectedWebJsFiles.length} JS files ($expectedWebJsFiles), '
      'but found ${sortedNames.length} ($sortedNames).',
    );
  }
  for (var i = 0; i < expectedWebJsFiles.length; i++) {
    if (sortedNames[i] != expectedWebJsFiles[i]) {
      throw StateError(
        'JS file mismatch at index $i: expected "${expectedWebJsFiles[i]}", '
        'found "${sortedNames[i]}".',
      );
    }
  }

  final cssMatches = _cssPlaceholder.allMatches(normalizedHtml).length;
  if (cssMatches != 1) {
    throw StateError(
      'Expected exactly 1 "$_cssPlaceholder" placeholder in index.html, found $cssMatches.',
    );
  }
  final jsMatches = _jsPlaceholder.allMatches(normalizedHtml).length;
  if (jsMatches != 1) {
    throw StateError(
      'Expected exactly 1 "$_jsPlaceholder" placeholder in index.html, found $jsMatches.',
    );
  }

  final jsParts = <String>[];
  for (final name in sortedNames) {
    final normalizedJs = normalizeLineEndingsToLf(jsSourcesByFileName[name]!).trimRight();
    jsParts.add(normalizedJs);
  }
  final wrappedScript = '(() => {\n${jsParts.join('\n\n')}\n})();';

  final indexHtml = normalizedHtml
      .replaceFirst(_cssPlaceholder, normalizedCss)
      .replaceFirst(_jsPlaceholder, wrappedScript);

  final dartSource = _renderDartAssetsFile(
    styles: normalizedCss,
    script: wrappedScript,
    indexHtml: indexHtml,
  );

  return EmbeddedWebBundle(
    styles: normalizedCss,
    script: wrappedScript,
    indexHtml: indexHtml,
    dartSource: dartSource,
  );
}

/// Reads `web/index.html`, `web/styles.css`, and `web/js/*.js` from [webDir] and bundles them.
EmbeddedWebBundle buildEmbeddedWebAssets(Directory webDir) {
  final sep = Platform.pathSeparator;
  final indexFile = File('${webDir.path}${sep}index.html');
  final stylesFile = File('${webDir.path}${sep}styles.css');
  final jsDir = Directory('${webDir.path}${sep}js');

  if (!indexFile.existsSync()) {
    throw StateError('Missing HTML template: ${indexFile.path}');
  }
  if (!stylesFile.existsSync()) {
    throw StateError('Missing CSS stylesheet: ${stylesFile.path}');
  }
  if (!jsDir.existsSync()) {
    throw StateError('Missing JS source directory: ${jsDir.path}');
  }

  final htmlTemplate = utf8.decode(indexFile.readAsBytesSync());
  final cssSource = utf8.decode(stylesFile.readAsBytesSync());
  final jsSources = <String, String>{};
  for (final entity in jsDir.listSync()) {
    if (entity is! File) {
      continue;
    }
    final name = _basename(entity.path);
    if (!name.endsWith('.js')) {
      continue;
    }
    jsSources[name] = utf8.decode(entity.readAsBytesSync());
  }

  return buildEmbeddedWebAssetsFromSources(
    htmlTemplate: htmlTemplate,
    cssSource: cssSource,
    jsSourcesByFileName: jsSources,
  );
}

String _basename(String filePath) {
  final normalized = filePath.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  return idx >= 0 ? normalized.substring(idx + 1) : normalized;
}

String _encodeDartRawStringLiteral(String value) {
  if (!value.contains("'''") && !value.endsWith("'")) {
    // Dart strips a single leading newline immediately after opening triple quotes.
    return "r'''\n$value'''";
  }
  // Safe fallback for arbitrary strings containing triple single quotes.
  final buf = StringBuffer("'");
  for (var i = 0; i < value.length; i++) {
    final ch = value[i];
    switch (ch) {
      case r'\':
        buf.write(r'\\');
      case "'":
        buf.write(r"\'");
      case r'$':
        buf.write(r'\$');
      case '\n':
        buf.write(r'\n');
      case '\r':
        buf.write(r'\r');
      default:
        buf.write(ch);
    }
  }
  buf.write("'");
  return buf.toString();
}

String _renderDartAssetsFile({
  required String styles,
  required String script,
  required String indexHtml,
}) {
  final buf = StringBuffer()
    ..write('// GENERATED CODE - DO NOT MODIFY BY HAND.\n')
    ..write('// Source: packages/agent_workbench/web/{index.html,styles.css,js/*.js}\n')
    ..write('// Regenerate: dart run packages/agent_workbench/tool/embed_web_assets.dart\n')
    ..write('\n')
    ..write('/// Embedded CSS styles for the self-contained 3-pane Bot & Kanban Workbench UI ([D-918], [D-1325]).\n')
    ..write('/// Strictly contains zero external network URLs or CDN references.\n')
    ..write('const String kanbanUiStyles = ')
    ..write(_encodeDartRawStringLiteral(styles))
    ..write(';\n')
    ..write('\n')
    ..write('/// Embedded Vanilla ES2022 JS bundle for the self-contained 3-pane Bot & Kanban Workbench UI ([D-918], [D-1325], [D-1326]).\n')
    ..write('/// Strictly contains zero external network URLs and enforces safe DOM rendering / XSS escaping.\n')
    ..write('const String kanbanUiScript = ')
    ..write(_encodeDartRawStringLiteral(script))
    ..write(';\n')
    ..write('\n')
    ..write('/// Self-contained embedded HTML/CSS/Vanilla ES2022 JS for the local 3-pane\n')
    ..write('/// Bot & Kanban Workbench UI ([D-323], [D-918], [D-919], [D-1325]).\n')
    ..write('/// Strictly contains ZERO external network URLs or CDN references (`TA-P4-06`).\n')
    ..write('const String kanbanIndexHtml = ')
    ..write(_encodeDartRawStringLiteral(indexHtml))
    ..write(';\n');
  return buf.toString();
}

Directory _resolveWorkbenchPackageDir() {
  final sep = Platform.pathSeparator;
  if (Platform.script.scheme == 'file') {
    final scriptFile = File.fromUri(Platform.script);
    final candidate = scriptFile.parent.parent;
    if (File('${candidate.path}${sep}pubspec.yaml').existsSync() &&
        Directory('${candidate.path}${sep}web').existsSync()) {
      return candidate;
    }
  }

  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final direct = File('${dir.path}${sep}pubspec.yaml');
    final directWeb = Directory('${dir.path}${sep}web');
    if (direct.existsSync() && directWeb.existsSync()) {
      return dir;
    }
    final nested = Directory('${dir.path}${sep}packages${sep}agent_workbench');
    if (File('${nested.path}${sep}pubspec.yaml').existsSync() &&
        Directory('${nested.path}${sep}web').existsSync()) {
      return nested;
    }
    dir = dir.parent;
  }
  throw StateError(
    'Could not locate packages/agent_workbench from ${Directory.current.path}',
  );
}

void main(List<String> args) {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(
      'Usage: dart run packages/agent_workbench/tool/embed_web_assets.dart [--check]',
    );
    return;
  }

  final checkOnly = args.contains('--check');
  final unknownArgs = args.where((a) => a != '--check').toList();
  if (unknownArgs.isNotEmpty) {
    stderr.writeln('Unknown argument(s): ${unknownArgs.join(', ')}');
    exitCode = 64;
    return;
  }

  final pkgDir = _resolveWorkbenchPackageDir();
  final sep = Platform.pathSeparator;
  final webDir = Directory('${pkgDir.path}${sep}web');
  final outFile = File('${pkgDir.path}${sep}lib${sep}src${sep}kanban_ui_assets.dart');

  final bundle = buildEmbeddedWebAssets(webDir);

  if (checkOnly) {
    if (!outFile.existsSync()) {
      stderr.writeln(
        '[embed_web_assets] FAIL: Missing generated file ${outFile.path}. '
        'Run: dart run packages/agent_workbench/tool/embed_web_assets.dart',
      );
      exitCode = 1;
      return;
    }
    final diskContent = normalizeLineEndingsToLf(
      utf8.decode(outFile.readAsBytesSync()),
    );
    if (diskContent != bundle.dartSource) {
      stderr.writeln(
        '[embed_web_assets] FAIL: ${outFile.path} is out of date with web/ sources '
        '(disk=${diskContent.length} chars, expected=${bundle.dartSource.length} chars). '
        'Run: dart run packages/agent_workbench/tool/embed_web_assets.dart',
      );
      exitCode = 1;
      return;
    }
    stdout.writeln(
      '[embed_web_assets] OK: kanban_ui_assets.dart matches web/ sources (${bundle.dartSource.length} bytes, LF).',
    );
    return;
  }

  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(utf8.encode(bundle.dartSource), flush: true);
  stdout.writeln(
    '[embed_web_assets] Generated ${outFile.path} (${bundle.dartSource.length} bytes, LF).',
  );
}
