import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api/models.dart';
import '../config.dart';
import 'ink_layout.dart';
import 'mlkit_reader_stub.dart' if (dart.library.io) 'mlkit_reader_native.dart' as mlkit;

/// Which engine reads handwriting in a code block. Picked in the editor's code menu and remembered on the device.
enum ReaderChoice {
  apple('Apple (on iPad)', 'Built into iPadOS, works offline. iPad only.'),
  mlkit('Google ML Kit', 'On the device, iPad and Android. Downloads a 20 MB model once.'),
  myscript('MyScript', "MyScript's cloud. Needs MyScript keys in the build."),
  devpad('DevPad model (server)', 'Our model on the DevPad server. Experimental.');

  final String title;
  final String detail;
  const ReaderChoice(this.title, this.detail);
}

class ReaderException implements Exception {
  final String message;
  ReaderException(this.message);
  @override
  String toString() => message;
}

/// Reads one line of handwriting as text.
abstract class LineReader {
  Future<String> readLine(List<InkStroke> line);
}

/// Turns a block's handwriting into code on the device: splits it into lines, reads each line with the chosen
/// engine, and indents each line by where it starts. The DevPad model does all of this on the server instead.
Future<String> readOnDevice(List<InkStroke> ink, ReaderChoice choice) async {
  final reader = switch (choice) {
    ReaderChoice.apple => AppleReader(),
    ReaderChoice.mlkit => mlkit.createMlKitReader(),
    ReaderChoice.myscript => MyScriptReader(),
    ReaderChoice.devpad => throw ReaderException('The DevPad model runs on the server.'),
  };
  final lines = splitLines(ink);
  if (lines.isEmpty) throw ReaderException("There's no handwriting in this block yet.");
  final texts = <String>[];
  for (final line in lines) {
    texts.add(await reader.readLine(line));
  }
  return joinLines(texts, indentLevels(lines));
}

// ---------- Apple (Vision, through the iPad app's native code: ios/Runner/HandwritingChannel.swift) ----------

class AppleReader implements LineReader {
  static const _channel = MethodChannel('devpad/handwriting');

  AppleReader() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      throw ReaderException("Apple's handwriting reader only works in the iPad app. Pick another reader in the code menu.");
    }
  }

  @override
  Future<String> readLine(List<InkStroke> line) async {
    try {
      return await _channel.invokeMethod<String>('readLine', {
            'strokes': [
              for (final s in line) [for (final p in s.points) [p.x, p.y]],
            ],
          }) ??
          '';
    } on PlatformException catch (e) {
      throw ReaderException("Apple's reader failed: ${e.message}");
    }
  }
}

// ---------- MyScript (cloud REST API) ----------

/// MyScript's recognizer through its cloud REST API (iink batch). Needs MYSCRIPT_APP_KEY and MYSCRIPT_HMAC_KEY at
/// build time. The request follows MyScript's REST documentation; check it against their current docs when first
/// tried. In the web build the browser may block the request (CORS); the iPad and Android apps aren't affected.
class MyScriptReader implements LineReader {
  static final endpoint = Uri.parse('https://cloud.myscript.com/api/v4.0/iink/batch');

  MyScriptReader() {
    if (AppConfig.myScriptAppKey.isEmpty || AppConfig.myScriptHmacKey.isEmpty) {
      throw ReaderException('MyScript is not set up: build with MYSCRIPT_APP_KEY and MYSCRIPT_HMAC_KEY '
          '(see app/README.md), or pick another reader.');
    }
  }

  @override
  Future<String> readLine(List<InkStroke> line) async {
    final boxes = line.map(boxOf);
    final left = boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b);
    final top = boxes.map((b) => b.top).reduce((a, b) => a < b ? a : b);
    final right = boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b);
    final bottom = boxes.map((b) => b.bottom).reduce((a, b) => a > b ? a : b);
    final body = jsonEncode({
      'contentType': 'Text',
      'xDPI': 96,
      'yDPI': 96,
      'width': (right - left).ceil(),
      'height': (bottom - top).ceil(),
      'configuration': {'lang': 'en_US'},
      'strokeGroups': [
        {
          'strokes': [
            for (final s in line)
              {
                'x': [for (final p in s.points) p.x - left],
                'y': [for (final p in s.points) p.y - top],
                't': [for (final p in s.points) (p.t * 1000).round()],
                'p': [for (final p in s.points) p.pressure],
              },
          ],
        },
      ],
    });
    final hmac = Hmac(sha512, utf8.encode(AppConfig.myScriptAppKey + AppConfig.myScriptHmacKey));
    final http.Response response;
    try {
      response = await http.post(endpoint,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'text/plain, application/json',
            'applicationKey': AppConfig.myScriptAppKey,
            'hmac': hmac.convert(utf8.encode(body)).toString(),
          },
          body: body);
    } catch (e) {
      throw ReaderException("Couldn't reach MyScript: $e");
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = response.body.length > 200 ? response.body.substring(0, 200) : response.body;
      throw ReaderException('MyScript answered ${response.statusCode}. $detail');
    }
    return response.body.trim();
  }
}
