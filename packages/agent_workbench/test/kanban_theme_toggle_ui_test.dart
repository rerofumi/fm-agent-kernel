import 'dart:io';

import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_web_assets.dart' as embedder;

String _resolvePackageRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final candidate = p.join(
      dir.path,
      'packages',
      'agent_workbench',
      'pubspec.yaml',
    );
    if (File(candidate).existsSync()) {
      return p.normalize(p.join(dir.path, 'packages', 'agent_workbench'));
    }
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        p.basename(dir.path) == 'agent_workbench') {
      return p.normalize(dir.path);
    }
    dir = dir.parent;
  }
  throw StateError(
    'Could not locate packages/agent_workbench from ${Directory.current.path}',
  );
}

String _resolveRepoRoot(String pkgRoot) {
  return p.normalize(p.join(pkgRoot, '..', '..'));
}

String _extractCssBlock(String css, String selector) {
  final start = css.indexOf('$selector {');
  if (start < 0) {
    throw StateError('Missing CSS block for selector: $selector');
  }
  final braceOpen = css.indexOf('{', start);
  final braceClose = css.indexOf('}', braceOpen);
  if (braceClose < 0) {
    throw StateError('Unclosed CSS block for selector: $selector');
  }
  return css.substring(braceOpen + 1, braceClose);
}

String _extractSlice(String source, String startAnchor, String endAnchor) {
  final start = source.indexOf(startAnchor);
  if (start < 0) {
    throw StateError('Missing start anchor: $startAnchor');
  }
  final end = source.indexOf(endAnchor, start + startAnchor.length);
  if (end < 0) {
    throw StateError('Missing end anchor: $endAnchor');
  }
  return source.substring(start, end);
}

void main() {
  final pkgRoot = _resolvePackageRoot();
  final repoRoot = _resolveRepoRoot(pkgRoot);
  final webDir = Directory(p.join(pkgRoot, 'web'));

  String readWebFile(List<String> segments) {
    final file = File(p.joinAll(<String>[webDir.path, ...segments]));
    return embedder.normalizeLineEndingsToLf(file.readAsStringSync());
  }

  const expectedLegacyDarkTokens = <String>[
    '--bg: #09090b;',
    '--surface: #111114;',
    '--surface-2: #18181c;',
    '--surface-3: #222228;',
    '--surface-hover: rgba(255, 255, 255, 0.045);',
    '--border: #27272a;',
    '--border-strong: #3f3f46;',
    '--text: #fafafa;',
    '--text-sub: #d4d4d8;',
    '--muted: #a1a1aa;',
    '--accent: #2563eb;',
    '--accent-text: #60a5fa;',
    '--accent-soft: rgba(37, 99, 235, 0.16);',
    '--ok: #16a34a;',
    '--ok-text: #4ade80;',
    '--ok-soft: rgba(22, 163, 74, 0.16);',
    '--warn: #d97706;',
    '--warn-text: #fbbf24;',
    '--warn-soft: rgba(217, 119, 6, 0.16);',
    '--danger: #dc2626;',
    '--danger-text: #f87171;',
    '--danger-soft: rgba(220, 38, 38, 0.16);',
  ];

  const requiredExtendedTokenNames = <String>[
    '--on-accent',
    '--on-danger',
    '--on-warn',
    '--accent-hover',
    '--danger-hover',
    '--danger-border',
    '--warn-border',
    '--warn-border-subtle',
    '--warn-border-strong',
    '--warn-hover',
    '--control-border',
    '--control-border-hover',
    '--focus-ring',
    '--shadow-sm',
    '--shadow-md',
    '--shadow-lg',
    '--backdrop',
  ];

  const requiredBaseTokenNames = <String>[
    '--bg',
    '--surface',
    '--surface-2',
    '--surface-3',
    '--surface-hover',
    '--border',
    '--border-strong',
    '--text',
    '--text-sub',
    '--muted',
    '--accent',
    '--accent-text',
    '--accent-soft',
    '--ok',
    '--ok-text',
    '--ok-soft',
    '--warn',
    '--warn-text',
    '--warn-soft',
    '--danger',
    '--danger-text',
    '--danger-soft',
  ];

  group('REQ-01 Theme tokens & hardcoded color audit [D-001]', () {
    test('preserves all 22 legacy :root dark token declarations verbatim', () {
      final css = readWebFile(const <String>['styles.css']);
      final rootBlock = _extractCssBlock(css, ':root');

      for (final token in expectedLegacyDarkTokens) {
        expect(
          rootBlock,
          contains(token),
          reason: ':root must preserve verbatim declaration: $token',
        );
      }
      expect(rootBlock, contains('color-scheme: dark;'));
    });

    test(
      'defines html[data-theme="light"] with color-scheme: light and all tokens',
      () {
        final css = readWebFile(const <String>['styles.css']);
        final rootBlock = _extractCssBlock(css, ':root');
        final lightBlock = _extractCssBlock(css, 'html[data-theme="light"]');

        expect(lightBlock, contains('color-scheme: light;'));

        final declRe = RegExp(r'(--[a-z0-9-]+)\s*:\s*([^;]+);');
        final rootDecls = <String, String>{
          for (final m in declRe.allMatches(rootBlock))
            m.group(1)!: m.group(2)!.trim(),
        };
        final lightDecls = <String, String>{
          for (final m in declRe.allMatches(lightBlock))
            m.group(1)!: m.group(2)!.trim(),
        };

        for (final name in <String>[
          ...requiredBaseTokenNames,
          ...requiredExtendedTokenNames,
        ]) {
          expect(
            rootDecls.containsKey(name),
            isTrue,
            reason: ':root is missing token $name',
          );
          expect(
            rootDecls[name],
            isNotEmpty,
            reason: ':root token $name must not be empty',
          );
          expect(
            lightDecls.containsKey(name),
            isTrue,
            reason: 'html[data-theme="light"] is missing token $name',
          );
          expect(
            lightDecls[name],
            isNotEmpty,
            reason: 'html[data-theme="light"] token $name must not be empty',
          );
        }
      },
    );

    test(
      'has zero raw hex/rgb/hsl color literals outside :root and light token blocks',
      () {
        final css = readWebFile(const <String>['styles.css']);
        final lightStart = css.indexOf('html[data-theme="light"] {');
        expect(lightStart, greaterThan(0));
        final lightEnd = css.indexOf('}', lightStart);
        expect(lightEnd, greaterThan(lightStart));

        final remainder = css.substring(lightEnd + 1);
        final rawColorRe = RegExp(r'#[0-9a-fA-F]{3,8}\b|\brgba?\(|\bhsla?\(');
        final matches = rawColorRe
            .allMatches(remainder)
            .map((m) => m.group(0)!)
            .toList(growable: false);

        expect(
          matches,
          isEmpty,
          reason:
              'Found raw color literals outside theme token blocks: $matches',
        );
        expect(remainder, contains('var(--control-border)'));
        expect(remainder, contains('var(--control-border-hover)'));
        expect(remainder, contains('var(--focus-ring)'));
        expect(remainder, contains(':focus-visible'));

        // Regression guard: active tab hover rules must preserve focus-ring border
        for (final selector in const <String>[
          '.pane-tabs button.active:hover:not(:disabled)',
          '.mode-tab.active:hover:not(:disabled)',
          '.rtab.active:hover:not(:disabled)',
        ]) {
          final block = _extractCssBlock(css, selector);
          expect(
            block,
            contains('border-color: var(--focus-ring);'),
            reason: '$selector must preserve focus-ring selection border',
          );
        }
        expect(css, contains('.mode-tab:not(.active):hover:not(:disabled)'));
        expect(css, contains('.rtab:not(.active):hover:not(:disabled)'));
      },
    );
  });

  group('REQ-02 Appearance UI, instant apply & FOUC prevention [D-002]', () {
    test(
      'head inline script sets data-theme before <style> with try/catch',
      () {
        final html = readWebFile(const <String>['index.html']);
        final csrfIdx = html.indexOf('<meta name="csrf-token"');
        final styleIdx = html.indexOf('<style>');
        expect(csrfIdx, greaterThan(0));
        expect(styleIdx, greaterThan(csrfIdx));

        final headBetween = html.substring(csrfIdx, styleIdx);
        expect(headBetween, contains('<script>'));
        expect(headBetween, contains('try {'));
        expect(headBetween, contains('catch'));
        expect(headBetween, contains('tsuka_kanban_theme'));
        expect(
          headBetween,
          contains(
            "document.documentElement.setAttribute('data-theme', theme);",
          ),
        );
        expect(headBetween, contains("theme = 'dark'"));
        expect(
          headBetween,
          contains("stored === 'light' || stored === 'dark'"),
        );
      },
    );

    test(
      'places Appearance radio controls at end of #spanel-runtime without extra tabs or .primary',
      () {
        final html = readWebFile(const <String>['index.html']);
        final css = readWebFile(const <String>['styles.css']);
        final js03 = readWebFile(const <String>[
          'js',
          '03_pane_left_and_header.js',
        ]);

        expect(
          js03,
          contains(
            "const VALID_SETTINGS_TABS = ['workspace', 'runtime', 'profiles', 'system'];",
          ),
        );
        expect(css, contains('height: 44px;'));
        expect(css, contains('height: 40px;'));

        final panel = _extractSlice(
          html,
          '<section id="spanel-runtime"',
          '</section>',
        );
        final saveIdx = panel.indexOf('id="btn-save-runtime-limits"');
        final headingIdx = panel.indexOf('外観');
        final darkIdx = panel.indexOf('name="theme-choice" value="dark"');
        final lightIdx = panel.indexOf('name="theme-choice" value="light"');

        expect(saveIdx, greaterThan(0));
        expect(headingIdx, greaterThan(saveIdx));
        expect(darkIdx, greaterThan(headingIdx));
        expect(lightIdx, greaterThan(darkIdx));

        final appearanceSlice = panel.substring(headingIdx);
        expect(appearanceSlice, isNot(contains('class="primary"')));
        expect(appearanceSlice, contains('class="theme-fieldset"'));
        expect(appearanceSlice, contains('aria-label="外観テーマ"'));
      },
    );
  });

  group('REQ-03 Persistence, error isolation & key consistency [D-003]', () {
    test(
      'readStoredTheme and persistTheme are independently try/catch protected and decouple DOM apply from persistence',
      () {
        final js03 = readWebFile(const <String>[
          'js',
          '03_pane_left_and_header.js',
        ]);
        final js08 = readWebFile(const <String>['js', '08_ws_and_init.js']);

        expect(
          js03,
          contains("const THEME_STORAGE_KEY = 'tsuka_kanban_theme';"),
        );
        expect(js03, contains("const VALID_THEMES = ['dark', 'light'];"));

        final readFn = _extractSlice(
          js03,
          'function readStoredTheme()',
          'function persist',
        );
        expect(readFn, contains('try {'));
        expect(readFn, contains('catch'));
        expect(readFn, contains('localStorage.getItem(THEME_STORAGE_KEY)'));
        expect(readFn, contains('return null;'));

        final persistFn = _extractSlice(
          js03,
          'function persistTheme(',
          'function syncThemeRadios(',
        );
        expect(persistFn, contains('try {'));
        expect(persistFn, contains('catch'));
        expect(
          persistFn,
          contains('localStorage.setItem(THEME_STORAGE_KEY, theme)'),
        );
        expect(persistFn, contains('return false;'));

        final setFn = _extractSlice(
          js03,
          'function setTheme(',
          'function initTheme(',
        );
        final applyCallIdx = setFn.indexOf('applyTheme(theme)');
        final persistCallIdx = setFn.indexOf('persistTheme(next)');
        expect(applyCallIdx, greaterThan(0));
        expect(persistCallIdx, greaterThan(applyCallIdx));

        expect(js03, contains('syncThemeRadios(currentTheme);'));
        expect(js08, contains('input[name="theme-choice"]'));
        expect(js08, contains('setTheme(ev.target.value);'));
        expect(js08, contains('initTheme();'));
        expect(js08, contains('THEME_STORAGE_KEY,'));
        expect(js08, contains('readStoredTheme,'));
        expect(js08, contains('persistTheme,'));
      },
    );

    test(
      'docs synchronize navigation path, key name, origin scope & exclusions',
      () {
        final readmeJa = File(p.join(repoRoot, 'README.md')).readAsStringSync();
        final readmeEn = File(
          p.join(repoRoot, 'README.en.md'),
        ).readAsStringSync();
        final refApp = File(
          p.join(repoRoot, 'docs', 'ref_app.md'),
        ).readAsStringSync();
        final feature = File(
          p.join(repoRoot, 'docs', 'feature.md'),
        ).readAsStringSync();

        for (final doc in <String>[readmeJa, readmeEn, refApp, feature]) {
          expect(doc, contains('tsuka_kanban_theme'));
          expect(doc, contains('設定 → 実行・承認 → 外観'));
        }
        expect(refApp, contains('http://127.0.0.1:<port>'));
        expect(refApp, contains('ポート変更'));
        expect(refApp, contains('prefers-color-scheme'));
        expect(readmeEn, contains('same origin'));
        expect(readmeEn, contains('port changes'));
      },
    );
  });

  group('REQ-04 Asset contracts & banned pattern checks [D-004]', () {
    test(
      'keeps 10 web files / 8 JS files, zero banned patterns, and synced generated asset',
      () {
        final webFiles =
            webDir
                .listSync(recursive: true)
                .whereType<File>()
                .map(
                  (f) => p
                      .relative(f.path, from: webDir.path)
                      .replaceAll('\\', '/'),
                )
                .toList()
              ..sort();
        expect(webFiles.length, equals(10));
        final jsFiles =
            webFiles
                .where((f) => f.startsWith('js/') && f.endsWith('.js'))
                .map(p.basename)
                .toList()
              ..sort();
        expect(jsFiles, equals(embedder.expectedWebJsFiles));

        final bannedEmoji = RegExp(
          r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2300}-\u{23FF}\u{2B00}-\u{2BFF}\u{25A0}-\u{25FF}\u{FE0F}]',
          unicode: true,
        );
        final bannedSink = RegExp(
          r'\.(?:innerHTML|outerHTML)\b|\binsertAdjacentHTML\b|\bdocument\.write\b|\bDOMParser\b',
        );
        final bannedInlineHandler = RegExp(
          r'\bon(?:click|error|load|submit|change|input|keydown|keyup|mouseover)\s*=',
          caseSensitive: false,
        );

        for (final rel in webFiles) {
          final content = File(p.join(webDir.path, rel)).readAsStringSync();
          expect(bannedEmoji.allMatches(content), isEmpty, reason: rel);
          expect(bannedSink.allMatches(content), isEmpty, reason: rel);
          expect(content, isNot(contains('xmlns=')), reason: rel);
          expect(content, isNot(contains('linear-gradient')), reason: rel);
          expect(
            RegExp(r'https?://').allMatches(content),
            isEmpty,
            reason: rel,
          );
          if (rel.endsWith('.html')) {
            expect(
              bannedInlineHandler.allMatches(content),
              isEmpty,
              reason: rel,
            );
          }
        }

        expect(kanbanIndexHtml, contains('data-theme'));
        expect(kanbanIndexHtml, contains('tsuka_kanban_theme'));
        expect(kanbanUiStyles, contains('html[data-theme="light"]'));
        expect(kanbanUiScript, contains('setTheme'));
      },
    );
  });
}
