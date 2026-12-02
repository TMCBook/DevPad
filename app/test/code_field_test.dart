import 'package:devpad/editor/code_block_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue typed(String before, String typed) => AutoIndent().formatEditUpdate(
      TextEditingValue(text: before, selection: TextSelection.collapsed(offset: before.length)),
      TextEditingValue(text: before + typed, selection: TextSelection.collapsed(offset: before.length + typed.length)),
    );

void main() {
  test('Return after a colon indents one level', () {
    expect(typed('def f(n):', '\n').text, 'def f(n):\n    ');
  });

  test('Return keeps the current indent', () {
    expect(typed('if x:\n    y = 1', '\n').text, 'if x:\n    y = 1\n    ');
  });

  test('Return on an unindented line adds nothing', () {
    expect(typed('x = 1', '\n').text, 'x = 1\n');
  });

  testWidgets('typing Return in the editor indents', (tester) async {
    var code = '';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SizedBox(height: 200, child: CodeField(code: '', onChanged: (c) => code = c))),
    ));
    await tester.enterText(find.byType(TextField), 'def f(n):');
    await tester.enterText(find.byType(TextField), 'def f(n):\n'); // what the keyboard sends for Return
    await tester.pump();
    expect(code, 'def f(n):\n    ');
  });
}
