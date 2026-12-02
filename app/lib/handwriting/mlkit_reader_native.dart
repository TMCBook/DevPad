import 'dart:io' show Platform;

import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart' as mlkit;

import '../api/models.dart';
import 'readers.dart';

LineReader createMlKitReader() {
  if (!Platform.isIOS && !Platform.isAndroid) {
    throw ReaderException('Google ML Kit only works in the iPad and Android apps. Pick another reader in the code menu.');
  }
  return MlKitReader();
}

/// Google's handwriting recognizer, on the device. It reads the pen's movements (not a picture), which suits symbols.
class MlKitReader implements LineReader {
  static const language = 'en-US';
  static final _models = mlkit.DigitalInkRecognizerModelManager();
  final _recognizer = mlkit.DigitalInkRecognizer(languageCode: language);

  @override
  Future<String> readLine(List<InkStroke> line) async {
    if (!await _models.isModelDownloaded(language)) {
      final ok = await _models.downloadModel(language, isWifiRequired: false);
      if (!ok) throw ReaderException("ML Kit's handwriting model didn't download. Is the internet reachable?");
    }
    final ink = mlkit.Ink()
      ..strokes = [
        for (final s in line)
          mlkit.Stroke()
            ..points = [
              for (final p in s.points) mlkit.StrokePoint(x: p.x, y: p.y, t: (p.t * 1000).round()),
            ],
      ];
    final candidates = await _recognizer.recognize(ink);
    return candidates.isEmpty ? '' : candidates.first.text;
  }
}
