import 'dart:io';
import 'dart:math' as math;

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

class _Rgba {
  const _Rgba(this.r, this.g, this.b, [this.a = 1.0]);

  final int r;
  final int g;
  final int b;
  final double a;

  _Rgba compositeOver(_Rgba background) {
    final outA = a + background.a * (1 - a);
    if (outA == 0) return const _Rgba(0, 0, 0, 0);
    int mix(int fg, int bg) =>
        ((fg * a + bg * background.a * (1 - a)) / outA).round().clamp(0, 255);
    return _Rgba(
      mix(r, background.r),
      mix(g, background.g),
      mix(b, background.b),
      outA,
    );
  }

  double get relativeLuminance {
    double toLinear(int channel) {
      final s = channel / 255.0;
      return s <= 0.04045
          ? s / 12.92
          : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * toLinear(r) + 0.7152 * toLinear(g) + 0.0722 * toLinear(b);
  }
}

_Rgba _parseCssColor(String raw) {
  final value = raw.trim().toLowerCase();
  if (value.startsWith('#')) {
    var hex = value.substring(1);
    if (hex.length == 3) {
      hex = '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
    }
    if (hex.length != 6) {
      throw ArgumentError('Unsupported hex color: $raw');
    }
    return _Rgba(
      int.parse(hex.substring(0, 2), radix: 16),
      int.parse(hex.substring(2, 4), radix: 16),
      int.parse(hex.substring(4, 6), radix: 16),
    );
  }
  final rgbaMatch = RegExp(
    r'^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([0-9.]+))?\s*\)$',
  ).firstMatch(value);
  if (rgbaMatch != null) {
    return _Rgba(
      int.parse(rgbaMatch.group(1)!),
      int.parse(rgbaMatch.group(2)!),
      int.parse(rgbaMatch.group(3)!),
      rgbaMatch.group(4) == null ? 1.0 : double.parse(rgbaMatch.group(4)!),
    );
  }
  throw ArgumentError('Unsupported CSS color: $raw');
}

double _contrastRatio(_Rgba a, _Rgba b) {
  final l1 = math.max(a.relativeLuminance, b.relativeLuminance);
  final l2 = math.min(a.relativeLuminance, b.relativeLuminance);
  return (l1 + 0.05) / (l2 + 0.05);
}

Map<String, String> _parseCssDeclarations(String block) {
  final declRe = RegExp(r'(--[a-z0-9-]+)\s*:\s*([^;]+);');
  return <String, String>{
    for (final m in declRe.allMatches(block)) m.group(1)!: m.group(2)!.trim(),
  };
}

Map<String, String> _parseRuleDeclarations(String block) {
  final stripped = block.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
  final declRe = RegExp(r'([a-z-]+)\s*:\s*([^;]+);');
  return <String, String>{
    for (final m in declRe.allMatches(stripped))
      m.group(1)!.trim().toLowerCase(): m.group(2)!.trim(),
  };
}

_Rgba? _resolveRuleVarColor({
  required String selector,
  required Map<String, String> ruleDecls,
  required String property,
  required String theme,
  required Map<String, String> themeTokens,
  required List<String> violations,
}) {
  final raw = ruleDecls[property];
  if (raw == null) {
    violations.add('[$theme] $selector missing declaration: $property');
    return null;
  }
  final varMatch = RegExp(r'^var\(\s*(--[a-z0-9-]+)\s*\)$').firstMatch(raw);
  if (varMatch == null) {
    violations.add(
      '[$theme] $selector.$property must reference var(--token), got "$raw"',
    );
    return null;
  }
  final tokenName = varMatch.group(1)!;
  final tokenVal = themeTokens[tokenName];
  if (tokenVal == null) {
    violations.add(
      '[$theme] $selector.$property references undefined token $tokenName',
    );
    return null;
  }
  return _parseCssColor(tokenVal);
}

List<String> _findSemanticContrastViolations(String css) {
  final violations = <String>[];
  final rootTokens = _parseCssDeclarations(_extractCssBlock(css, ':root'));
  final lightTokens = _parseCssDeclarations(
    _extractCssBlock(css, 'html[data-theme="light"]'),
  );

  Map<String, String> rule(String selector) =>
      _parseRuleDeclarations(_extractCssBlock(css, selector));

  final warnPillRestSel = 'button.warn-pill';
  final warnPillHoverSel = 'button.warn-pill:hover:not(:disabled)';
  final permCountBadgeSel = '.perm-count-badge';
  final dangerGhostHoverSel =
      'button.danger-ghost:hover:not(:disabled),\n'
      '.card-quick-delete:hover:not(:disabled),\n'
      '.lane-clear-btn:hover:not(:disabled)';
  final primaryRestSel = 'button.primary';
  final primaryHoverSel = 'button.primary:hover:not(:disabled)';
  final dangerRestSel = 'button.danger';
  final dangerHoverSel = 'button.danger:hover:not(:disabled)';
  final badgeConflictSel =
      '.badge.conflict,\n'
      '.badge.failed,\n'
      '.badge.integ-conflict,\n'
      '.badge.integ-failed';

  final warnPillRestRule = rule(warnPillRestSel);
  final warnPillHoverRule = rule(warnPillHoverSel);
  final permCountBadgeRule = rule(permCountBadgeSel);
  final dangerGhostHoverRule = rule(dangerGhostHoverSel);
  final primaryRestRule = rule(primaryRestSel);
  final primaryHoverRule = rule(primaryHoverSel);
  final dangerRestRule = rule(dangerRestSel);
  final dangerHoverRule = rule(dangerHoverSel);
  final badgeConflictRule = rule(badgeConflictSel);

  final themes = <String, Map<String, String>>{
    'dark': rootTokens,
    'light': lightTokens,
  };

  for (final entry in themes.entries) {
    final theme = entry.key;
    final tokens = entry.value;

    _Rgba tokenColor(String name) => _parseCssColor(tokens[name]!);
    _Rgba? resolve(String sel, Map<String, String> decls, String prop) =>
        _resolveRuleVarColor(
          selector: sel,
          ruleDecls: decls,
          property: prop,
          theme: theme,
          themeTokens: tokens,
          violations: violations,
        );

    void checkRatio(String label, _Rgba fg, _Rgba back, double minRatio) {
      final ratio = _contrastRatio(fg, back);
      if (ratio < minRatio) {
        violations.add(
          '[$theme] $label expected >= $minRatio, got ${ratio.toStringAsFixed(2)}',
        );
      }
    }

    final bg = tokenColor('--bg');
    final surface = tokenColor('--surface');
    final surface2 = tokenColor('--surface-2');
    final surface3 = tokenColor('--surface-3');

    // button.warn-pill (rest) — bound to actual CSS declarations
    final wpRestBg = resolve(warnPillRestSel, warnPillRestRule, 'background');
    final wpRestBd = resolve(warnPillRestSel, warnPillRestRule, 'border-color');
    final wpRestTx = resolve(warnPillRestSel, warnPillRestRule, 'color');
    if (wpRestBg != null && wpRestBd != null && wpRestTx != null) {
      final effBg = wpRestBg.compositeOver(surface);
      final effBd = wpRestBd.compositeOver(surface);
      checkRatio('button.warn-pill border vs surface', effBd, surface, 3.0);
      checkRatio('button.warn-pill border vs self bg', effBd, effBg, 3.0);
      checkRatio('button.warn-pill text vs self bg', wpRestTx, effBg, 4.5);
    }

    // button.warn-pill:hover — bound to actual CSS declarations
    final wpHoverBg = resolve(
      warnPillHoverSel,
      warnPillHoverRule,
      'background',
    );
    final wpHoverBd = resolve(
      warnPillHoverSel,
      warnPillHoverRule,
      'border-color',
    );
    final wpHoverTx = resolve(warnPillHoverSel, warnPillHoverRule, 'color');
    if (wpHoverBg != null && wpHoverBd != null && wpHoverTx != null) {
      final effBg = wpHoverBg.compositeOver(surface);
      final effBd = wpHoverBd.compositeOver(surface);
      checkRatio(
        'button.warn-pill:hover border vs surface',
        effBd,
        surface,
        3.0,
      );
      checkRatio('button.warn-pill:hover border vs self bg', effBd, effBg, 3.0);
      checkRatio(
        'button.warn-pill:hover text vs self bg',
        wpHoverTx,
        effBg,
        4.5,
      );
    }

    // .perm-count-badge non-regression — bound to actual CSS declarations
    final pcbBg = resolve(permCountBadgeSel, permCountBadgeRule, 'background');
    final pcbTx = resolve(permCountBadgeSel, permCountBadgeRule, 'color');
    if (pcbBg != null && pcbTx != null) {
      checkRatio('.perm-count-badge text vs bg', pcbTx, pcbBg, 4.5);
    }

    // button.danger-ghost:hover — bound to actual CSS declarations
    final dgBg = resolve(
      dangerGhostHoverSel,
      dangerGhostHoverRule,
      'background',
    );
    final dgBd = resolve(
      dangerGhostHoverSel,
      dangerGhostHoverRule,
      'border-color',
    );
    final dgTx = resolve(dangerGhostHoverSel, dangerGhostHoverRule, 'color');
    if (dgBg != null && dgBd != null && dgTx != null) {
      final effBgS2 = dgBg.compositeOver(surface2);
      final effBdS2 = dgBd.compositeOver(surface2);
      final effBgS = dgBg.compositeOver(surface);
      final effBdS = dgBd.compositeOver(surface);
      final effBgRoot = dgBg.compositeOver(bg);
      checkRatio(
        'button.danger-ghost:hover border vs surface-2',
        effBdS2,
        surface2,
        3.0,
      );
      checkRatio(
        'button.danger-ghost:hover border vs surface',
        effBdS,
        surface,
        3.0,
      );
      checkRatio(
        'button.danger-ghost:hover border vs self bg',
        dgBd.compositeOver(effBgS2),
        effBgS2,
        3.0,
      );
      checkRatio(
        'button.danger-ghost:hover bg vs surface-2',
        effBgS2,
        surface2,
        3.0,
      );
      checkRatio(
        'button.danger-ghost:hover bg vs surface',
        effBgS,
        surface,
        3.0,
      );
      checkRatio('button.danger-ghost:hover bg vs bg', effBgRoot, bg, 3.0);
      checkRatio(
        'button.danger-ghost:hover text vs self bg',
        dgTx,
        effBgS2,
        4.5,
      );
    }

    // button.primary & button.danger (rest & hover) — bound to actual CSS declarations
    for (final (label, sel, decls) in <(String, String, Map<String, String>)>[
      ('button.primary', primaryRestSel, primaryRestRule),
      ('button.primary:hover', primaryHoverSel, primaryHoverRule),
      ('button.danger', dangerRestSel, dangerRestRule),
      ('button.danger:hover', dangerHoverSel, dangerHoverRule),
    ]) {
      final rBg = resolve(sel, decls, 'background');
      final rBd = resolve(sel, decls, 'border-color');
      final rTx = resolve(sel, decls, 'color');
      if (rBg != null && rBd != null && rTx != null) {
        for (final (surfName, surf) in <(String, _Rgba)>[
          ('bg', bg),
          ('surface', surface),
          ('surface-2', surface2),
          ('surface-3', surface3),
        ]) {
          final effBg = rBg.compositeOver(surf);
          final effBd = rBd.compositeOver(surf);
          checkRatio('$label bg vs $surfName', effBg, surf, 3.0);
          checkRatio('$label border vs $surfName', effBd, surf, 3.0);
        }
        checkRatio(
          '$label text vs self bg',
          rTx,
          rBg.compositeOver(surface),
          4.5,
        );
      }
    }

    // .badge.conflict non-regression — bound to actual CSS declarations
    final bcBg = resolve(badgeConflictSel, badgeConflictRule, 'background');
    final bcTx = resolve(badgeConflictSel, badgeConflictRule, 'color');
    if (bcBg != null && bcTx != null) {
      checkRatio(
        '.badge.conflict text vs self bg',
        bcTx,
        bcBg.compositeOver(surface2),
        4.5,
      );
    }

    // Existing passing tokens non-regression
    checkRatio(
      'control-border vs surface',
      tokenColor('--control-border'),
      surface,
      3.0,
    );
    checkRatio(
      'control-border vs surface-2',
      tokenColor('--control-border'),
      surface2,
      3.0,
    );
    checkRatio(
      'focus-ring vs surface',
      tokenColor('--focus-ring'),
      surface,
      3.0,
    );
    checkRatio(
      'focus-ring vs surface-2',
      tokenColor('--focus-ring'),
      surface2,
      3.0,
    );
    checkRatio('focus-ring vs bg', tokenColor('--focus-ring'), bg, 3.0);
  }

  return violations;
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
    '--danger-ghost-hover-bg',
    '--danger-ghost-hover-text',
    '--warn-border',
    '--warn-border-hover',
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

    test(
      'meets WCAG contrast contracts bound to actual CSS selector declarations in both themes [WP-1-fix1]',
      () {
        final css = readWebFile(const <String>['styles.css']);
        final violations = _findSemanticContrastViolations(css);
        expect(
          violations,
          isEmpty,
          reason:
              'Semantic contrast contract violations:\n${violations.join('\n')}',
        );
      },
    );

    test(
      'fails contrast contract when selector declarations or tokens regress to legacy failing values [WP-1-fix1]',
      () {
        final css = readWebFile(const <String>['styles.css']);

        String replaceUnique(String source, String from, String to) {
          final first = source.indexOf(from);
          expect(first, greaterThanOrEqualTo(0), reason: 'Missing: $from');
          expect(
            source.indexOf(from, first + 1),
            equals(-1),
            reason: 'Expected unique occurrence: $from',
          );
          return source.replaceFirst(from, to);
        }

        // 1. button.primary:hover declarations switched to failing var(--border)
        final primaryHoverBorderMutated = replaceUnique(
          css,
          'button.primary:hover:not(:disabled) {\n'
              '  background: var(--accent-hover);\n'
              '  border-color: var(--accent-hover);\n'
              '  color: var(--on-accent);\n'
              '}',
          'button.primary:hover:not(:disabled) {\n'
              '  background: var(--border);\n'
              '  border-color: var(--border);\n'
              '  color: var(--on-accent);\n'
              '}',
        );
        expect(
          _findSemanticContrastViolations(primaryHoverBorderMutated),
          anyElement(contains('button.primary:hover')),
        );

        // 2. button.primary:hover dark token reverted to legacy #1d4ed8 (2.81 vs --surface)
        final primaryHoverLegacyToken = replaceUnique(
          css,
          '--accent-hover: #2b6bf0;',
          '--accent-hover: #1d4ed8;',
        );
        expect(
          _findSemanticContrastViolations(primaryHoverLegacyToken),
          anyElement(
            allOf(contains('[dark]'), contains('button.primary:hover')),
          ),
        );

        // 3. button.danger:hover declarations switched to failing var(--border)
        final dangerHoverBorderMutated = replaceUnique(
          css,
          'button.danger:hover:not(:disabled) {\n'
              '  background: var(--danger-hover);\n'
              '  border-color: var(--danger-hover);\n'
              '  color: var(--on-danger);\n'
              '}',
          'button.danger:hover:not(:disabled) {\n'
              '  background: var(--border);\n'
              '  border-color: var(--border);\n'
              '  color: var(--on-danger);\n'
              '}',
        );
        expect(
          _findSemanticContrastViolations(dangerHoverBorderMutated),
          anyElement(contains('button.danger:hover')),
        );

        // 4. button.danger:hover dark token reverted to legacy #b91c1c (2.91 vs --surface)
        final dangerHoverLegacyToken = replaceUnique(
          css,
          '--danger-hover: #e02828;',
          '--danger-hover: #b91c1c;',
        );
        expect(
          _findSemanticContrastViolations(dangerHoverLegacyToken),
          anyElement(
            allOf(contains('[dark]'), contains('button.danger:hover')),
          ),
        );

        // 5. button.warn-pill (rest) border-color switched to low-contrast token
        final warnPillRestMutated = replaceUnique(
          css,
          'button.warn-pill {\n'
              '  background: var(--warn-soft);\n'
              '  border-color: var(--warn-border);\n'
              '  color: var(--warn-text);\n'
              '}',
          'button.warn-pill {\n'
              '  background: var(--warn-soft);\n'
              '  border-color: var(--warn-border-subtle);\n'
              '  color: var(--warn-text);\n'
              '}',
        );
        expect(
          _findSemanticContrastViolations(warnPillRestMutated),
          anyElement(contains('button.warn-pill border')),
        );

        // 6. button.warn-pill (rest) tokens reverted to legacy translucent rgba borders
        final warnPillRestLegacyDark = replaceUnique(
          css,
          '--warn-border: #d97706;',
          '--warn-border: rgba(217, 119, 6, 0.4);',
        );
        expect(
          _findSemanticContrastViolations(warnPillRestLegacyDark),
          anyElement(
            allOf(contains('[dark]'), contains('button.warn-pill border')),
          ),
        );
        final warnPillRestLegacyLight = replaceUnique(
          css,
          '--warn-border: #b45309;',
          '--warn-border: rgba(180, 83, 9, 0.45);',
        );
        expect(
          _findSemanticContrastViolations(warnPillRestLegacyLight),
          anyElement(
            allOf(contains('[light]'), contains('button.warn-pill border')),
          ),
        );

        // 7. button.warn-pill:hover border reverted to legacy var(--warn) (light 2.51 vs self bg)
        final warnPillHoverLegacyBorder = replaceUnique(
          css,
          'button.warn-pill:hover:not(:disabled) {\n'
              '  background: var(--warn-hover);\n'
              '  border-color: var(--warn-border-hover);\n'
              '  color: var(--warn-text);\n'
              '}',
          'button.warn-pill:hover:not(:disabled) {\n'
              '  background: var(--warn-hover);\n'
              '  border-color: var(--warn);\n'
              '  color: var(--warn-text);\n'
              '}',
        );
        expect(
          _findSemanticContrastViolations(warnPillHoverLegacyBorder),
          anyElement(
            allOf(
              contains('[light]'),
              contains('button.warn-pill:hover border vs self bg'),
            ),
          ),
        );

        // 8. button.warn-pill:hover text or background switched to failing tokens
        final warnPillHoverTextMutated = replaceUnique(
          css,
          'button.warn-pill:hover:not(:disabled) {\n'
              '  background: var(--warn-hover);\n'
              '  border-color: var(--warn-border-hover);\n'
              '  color: var(--warn-text);\n'
              '}',
          'button.warn-pill:hover:not(:disabled) {\n'
              '  background: var(--warn-hover);\n'
              '  border-color: var(--warn-border-hover);\n'
              '  color: var(--border);\n'
              '}',
        );
        expect(
          _findSemanticContrastViolations(warnPillHoverTextMutated),
          anyElement(contains('button.warn-pill:hover text vs self bg')),
        );

        // 9. button.danger-ghost:hover reverted to legacy var(--danger-soft) / var(--border)
        final dangerGhostLegacyBg = replaceUnique(
          css,
          '  background: var(--danger-ghost-hover-bg);\n'
              '  border-color: var(--danger-border);\n'
              '  color: var(--danger-ghost-hover-text);',
          '  background: var(--danger-soft);\n'
              '  border-color: var(--border);\n'
              '  color: var(--danger-ghost-hover-text);',
        );
        expect(
          _findSemanticContrastViolations(dangerGhostLegacyBg),
          anyElement(contains('button.danger-ghost:hover')),
        );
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
