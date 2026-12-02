import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Something went wrong talking to the backend. `status` is the HTTP status (0 = never reached the server).
class ApiException implements Exception {
  final int status;
  final String message;
  ApiException(this.status, this.message);

  bool get isUnauthorized => status == 401;

  /// Worth retrying later without the user doing anything (autosave uses this).
  bool get isTransient => status == 0 || status == 429 || status == 503 || status >= 500;

  @override
  String toString() => message;
}

typedef TokenProvider = Future<String?> Function();

/// One method per backend endpoint (backend/README.md lists them). Sends the sign-in token on every request, retries
/// 429s after the server's Retry-After, and turns failures into [ApiException].
class ApiClient {
  final Uri baseUrl;
  final TokenProvider tokenProvider;
  final http.Client _http;
  final Duration timeout;

  ApiClient({required this.baseUrl, required this.tokenProvider, http.Client? client, this.timeout = const Duration(seconds: 30)})
      : _http = client ?? http.Client();

  // ---------- Folders ----------
  Future<List<FolderDto>> listFolders({String? parentId}) async =>
      _list(await _send('GET', 'folders', query: {'limit': '500', 'parent_id': ?parentId}),
          FolderDto.fromJson);

  Future<FolderDto> createFolder(String name, {String? parentId}) async =>
      FolderDto.fromJson(await _send('POST', 'folders', body: {'name': name, 'parent_id': parentId}));

  Future<FolderDto> renameFolder(String id, String name) async =>
      FolderDto.fromJson(await _send('PATCH', 'folders/$id', body: {'name': name}));

  Future<void> deleteFolder(String id) => _send('DELETE', 'folders/$id');

  // ---------- Notebooks ----------
  Future<List<NotebookDto>> listNotebooks({String? folderId}) async =>
      _list(await _send('GET', 'notebooks', query: {'limit': '500', 'folder_id': ?folderId}),
          NotebookDto.fromJson);

  Future<NotebookDto> notebook(String id) async => NotebookDto.fromJson(await _send('GET', 'notebooks/$id'));

  Future<NotebookDto> createNotebook({required String title, String? folderId, required String coverColor,
          required String template}) async =>
      NotebookDto.fromJson(await _send('POST', 'notebooks',
          body: {'title': title, 'folder_id': folderId, 'cover_color': coverColor, 'template': template}));

  Future<NotebookDto> renameNotebook(String id, String title) async =>
      NotebookDto.fromJson(await _send('PATCH', 'notebooks/$id', body: {'title': title}));

  Future<void> deleteNotebook(String id) => _send('DELETE', 'notebooks/$id');

  // ---------- Pages ----------
  Future<List<PageSummaryDto>> listPages(String notebookId) async =>
      _list(await _send('GET', 'notebooks/$notebookId/pages'), PageSummaryDto.fromJson);

  Future<PageDto> page(String notebookId, String pageId) async =>
      PageDto.fromJson(await _send('GET', 'notebooks/$notebookId/pages/$pageId'));

  Future<PageDto> createPage(String notebookId, {required String template, int? position}) async =>
      PageDto.fromJson(await _send('POST', 'notebooks/$notebookId/pages',
          body: {'template': template, 'position': ?position}));

  Future<PageDto> updatePage(String notebookId, String pageId, {String? title, String? template}) async =>
      PageDto.fromJson(await _send('PATCH', 'notebooks/$notebookId/pages/$pageId',
          body: {'title': ?title, 'template': ?template}));

  Future<void> deletePage(String notebookId, String pageId) => _send('DELETE', 'notebooks/$notebookId/pages/$pageId');

  // ---------- Cells ----------
  String _cells(String nb, String page) => 'notebooks/$nb/pages/$page/cells';

  Future<CellDto> createCell(String nb, String page,
          {required CellKind kind, String language = 'python', String code = '', List<InkStroke> strokes = const [],
          BlockFrame? frame}) async =>
      CellDto.fromJson(await _send('POST', _cells(nb, page), body: {
        'kind': kind.name,
        'language': language,
        'code': code,
        'strokes': [for (final s in strokes) s.toJson()],
        if (frame != null) 'frame': frame.toJson(),
      }));

  Future<CellDto> updateCell(String nb, String page, String cell, {String? code, String? language, BlockFrame? frame}) async =>
      CellDto.fromJson(await _send('PATCH', '${_cells(nb, page)}/$cell', body: {
        'code': ?code,
        'language': ?language,
        if (frame != null) 'frame': frame.toJson(),
      }));

  Future<void> deleteCell(String nb, String page, String cell) => _send('DELETE', '${_cells(nb, page)}/$cell');

  /// Replaces every stroke in the cell. Safe to retry, so autosave uses it.
  Future<CellDto> replaceStrokes(String nb, String page, String cell, List<InkStroke> strokes) async =>
      CellDto.fromJson(await _send('PUT', '${_cells(nb, page)}/$cell/strokes', body: [for (final s in strokes) s.toJson()]));

  // ---------- Running and reading code ----------

  /// Runs Python on the server (only when it has RUNNER_ENABLED=1) and returns the trace for the visualizer.
  Future<Map<String, dynamic>> runCode(String code, {List<String> history = const []}) async =>
      (await _send('POST', 'run', body: {'code': code, 'history': history, 'language': 'python'})) as Map<String, dynamic>;

  /// Reads the cell's saved handwriting with the DevPad model. Nothing is saved on the server.
  Future<String> recognize(String nb, String page, String cell) async {
    final answer = await _send('POST', '${_cells(nb, page)}/$cell/recognize', query: {'save': 'false'});
    return (answer as Map<String, dynamic>)['code'] as String;
  }

  // ---------- Plumbing ----------

  List<T> _list<T>(dynamic json, T Function(Map<String, dynamic>) parse) =>
      [for (final item in json as List) parse(item as Map<String, dynamic>)];

  Future<dynamic> _send(String method, String path, {Map<String, String>? query, Object? body}) async {
    final token = await tokenProvider();
    if (token == null || token.isEmpty) throw ApiException(401, "You're signed out. Please sign in again.");
    final url = baseUrl.resolve(path).replace(queryParameters: query);

    for (var attempt = 0;; attempt++) {
      final request = http.Request(method, url)
        ..headers['Accept'] = 'application/json'
        ..headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final http.Response response;
      try {
        response = await http.Response.fromStream(await _http.send(request).timeout(timeout));
      } on TimeoutException {
        throw ApiException(0, 'The server took too long to answer.');
      } catch (e) {
        throw ApiException(0, "Couldn't reach the server at $baseUrl. Is it running?");
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response.body.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
      }
      if (response.statusCode == 429 && attempt < 2) {
        final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 1;
        await Future<void>.delayed(Duration(seconds: wait.clamp(1, 30)));
        continue;
      }
      throw ApiException(response.statusCode, _message(response));
    }
  }

  /// FastAPI errors: {"detail": "text"} or, for 422, {"detail": [{"loc": [...], "msg": "..."}]}.
  static String _message(http.Response response) {
    if (response.statusCode == 401) return "You're signed out. Please sign in again.";
    if (response.statusCode == 404) return 'That item no longer exists.';
    try {
      final detail = (jsonDecode(response.body) as Map<String, dynamic>)['detail'];
      if (detail is String) return detail;
      if (detail is List) {
        return detail.map((issue) {
          final loc = (issue['loc'] as List).where((p) => p != 'body').join('.');
          return loc.isEmpty ? issue['msg'] : '$loc: ${issue['msg']}';
        }).join('; ');
      }
    } catch (_) {}
    return 'The server answered ${response.statusCode}.';
  }
}
