import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the web Content-Security-Policy (firebase.json) against drift.
/// The full check in a browser is tool/csp_check.py, run by
/// tool/firebase_deploy.ps1 before every deploy.
void main() {
  final csp = _contentSecurityPolicy();

  Map<String, List<String>> directives() => {
        for (final part in csp.split(';').map((p) => p.trim()).where((p) => p.isNotEmpty))
          part.split(RegExp(r'\s+')).first: part.split(RegExp(r'\s+')).skip(1).toList(),
      };

  test('the policy allows no inline script, no eval and no framing', () {
    final d = directives();
    expect(d['default-src'], ["'none'"]);
    expect(d['script-src'], isNot(contains("'unsafe-inline'")));
    expect(d['script-src'], isNot(contains("'unsafe-eval'")));
    expect(d['style-src'], isNot(contains("'unsafe-inline'")));
    expect(d['object-src'], ["'none'"]);
    expect(d['frame-ancestors'], ["'none'"]);
    expect(d['base-uri'], ["'self'"]);
    for (final sources in d.values) {
      expect(sources, isNot(contains('*')));
      expect(sources, isNot(contains('http:')));
      expect(sources, isNot(contains('https:')));
    }
  });

  test('the API server is a placeholder filled in at deploy time', () {
    // No server address is chosen in the repository; firebase_deploy.ps1
    // writes -ApiBaseUrl here. Deploying firebase.json as is blocks the API.
    expect(directives()['connect-src'], contains('__LEARNLITE_API_ORIGIN__'));
  });

  test('index.html has no inline script, style or event handler', () {
    final html = File('web/index.html')
        .readAsStringSync()
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
    for (final tag in RegExp(r'<script\b[^>]*>').allMatches(html)) {
      expect(tag.group(0), contains('src='), reason: 'inline script: ${tag.group(0)}');
    }
    expect(html, isNot(contains('<style')));
    expect(RegExp(r'\sstyle\s*=').hasMatch(html), isFalse);
    expect(RegExp(r'\son[a-z]+\s*=', caseSensitive: false).hasMatch(html), isFalse);
  });

  test('scripts from other sites are limited to the Firebase SDK folder', () {
    // A whole host (https://www.gstatic.com) would also allow every other
    // script Google serves there, some of them known CSP bypasses.
    final loader = File('web/firebase_sdk.js').readAsStringSync();
    final version = RegExp(r"const VERSION = '([^']+)'").firstMatch(loader)!.group(1);
    final remote = directives()['script-src']!.where((s) => s.startsWith('https://')).toList();
    expect(remote, ['https://www.gstatic.com/firebasejs/$version/'],
        reason: 'script-src must name the folder web/firebase_sdk.js loads from');
    expect(directives()['connect-src'], isNot(contains('https://www.gstatic.com')));
  });

  test('a hand-run firebase deploy is stopped by the predeploy guard', () {
    // firebase_deploy.ps1 fills in __LEARNLITE_API_HOST__ (host[:port], no
    // "https://": the CLI's hook shell rewrites '/' on Windows); with the
    // base firebase.json the guard gets the placeholder and refuses.
    final config = jsonDecode(File('../firebase.json').readAsStringSync()) as Map<String, dynamic>;
    final predeploy = (config['hosting'] as Map<String, dynamic>)['predeploy'] as List;
    expect(predeploy, contains('node mobile/tool/predeploy_guard.mjs __LEARNLITE_API_HOST__'));
    expect(File('tool/predeploy_guard.mjs').existsSync(), isTrue);
  });

  test('web/firebase_sdk.js loads the Firebase JS SDK version the plugins expect', () {
    final config = jsonDecode(
      File('.dart_tool/package_config.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final package = (config['packages'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((p) => p['name'] == 'firebase_core_web');
    final rootText = package['rootUri'] as String;
    final root = Uri.parse(rootText.endsWith('/') ? rootText : '$rootText/');
    final base = root.isAbsolute ? root : Uri.file('${Directory.current.path}/.dart_tool/').resolveUri(root);
    final versionFile = File.fromUri(base.resolve('lib/src/firebase_sdk_version.dart'));
    final expected = RegExp(r"supportedFirebaseJsSdkVersion = '([^']+)'")
        .firstMatch(versionFile.readAsStringSync())!
        .group(1);

    final loader = File('web/firebase_sdk.js').readAsStringSync();
    final actual = RegExp(r"const VERSION = '([^']+)'").firstMatch(loader)!.group(1);
    expect(actual, expected, reason: 'update VERSION in web/firebase_sdk.js');
  });
}

String _contentSecurityPolicy() {
  final config = jsonDecode(File('../firebase.json').readAsStringSync()) as Map<String, dynamic>;
  final hosting = config['hosting'] as Map<String, dynamic>;
  for (final block in (hosting['headers'] as List).cast<Map<String, dynamic>>()) {
    if (block['source'] != '**') continue;
    for (final header in (block['headers'] as List).cast<Map<String, dynamic>>()) {
      if (header['key'] == 'Content-Security-Policy') return header['value'] as String;
    }
  }
  throw StateError('firebase.json has no Content-Security-Policy for **');
}
