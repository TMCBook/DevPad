// Wire types for the DevPad API (backend/app/schemas.py). JSON keys are the backend's snake_case.
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

String newId() => _uuid.v4();

enum InkTool { pen, highlighter, eraser }

class InkPoint {
  final double x;
  final double y;
  final double t; // seconds since the stroke began
  final double pressure; // 0...1

  const InkPoint(this.x, this.y, {this.t = 0, this.pressure = 1});

  factory InkPoint.fromJson(Map<String, dynamic> j) => InkPoint(
        (j['x'] as num).toDouble(),
        (j['y'] as num).toDouble(),
        t: (j['t'] as num?)?.toDouble() ?? 0,
        pressure: (j['pressure'] as num?)?.toDouble() ?? 1,
      );

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 't': t, 'pressure': pressure};
}

class InkStroke {
  final String id;
  final List<InkPoint> points;
  final InkTool tool;
  final String color; // #RRGGBB or #RRGGBBAA
  final double width;

  InkStroke({String? id, required this.points, this.tool = InkTool.pen, this.color = '#000000', this.width = 2})
      : id = id ?? newId();

  factory InkStroke.fromJson(Map<String, dynamic> j) => InkStroke(
        id: j['id'] as String?,
        points: [for (final p in j['points'] as List) InkPoint.fromJson(p as Map<String, dynamic>)],
        tool: InkTool.values.firstWhere((t) => t.name == j['tool'], orElse: () => InkTool.pen),
        color: j['color'] as String? ?? '#000000',
        width: (j['width'] as num?)?.toDouble() ?? 2,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'points': [for (final p in points) p.toJson()],
        'tool': tool.name,
        'color': color,
        'width': width,
      };
}

/// Where a block sits on the page, in page points.
class BlockFrame {
  final double x, y, width, height;
  const BlockFrame(this.x, this.y, this.width, this.height);

  factory BlockFrame.fromJson(Map<String, dynamic> j) => BlockFrame(
      (j['x'] as num).toDouble(), (j['y'] as num).toDouble(), (j['width'] as num).toDouble(), (j['height'] as num).toDouble());

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'width': width, 'height': height};

  BlockFrame copyWith({double? x, double? y, double? width, double? height}) =>
      BlockFrame(x ?? this.x, y ?? this.y, width ?? this.width, height ?? this.height);

  double get bottom => y + height;
}

enum CellKind { code, text, ink }

class CellDto {
  final String id;
  final String pageId;
  final CellKind kind;
  final String language;
  final String code;
  final List<InkStroke> strokes;
  final BlockFrame? frame;

  CellDto({required this.id, required this.pageId, required this.kind, required this.language, required this.code,
      required this.strokes, this.frame});

  factory CellDto.fromJson(Map<String, dynamic> j) => CellDto(
        id: j['id'] as String,
        pageId: j['page_id'] as String,
        kind: CellKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => CellKind.code),
        language: j['language'] as String? ?? 'python',
        code: j['code'] as String? ?? '',
        strokes: [for (final s in j['strokes'] as List? ?? const []) InkStroke.fromJson(s as Map<String, dynamic>)],
        frame: j['frame'] == null ? null : BlockFrame.fromJson(j['frame'] as Map<String, dynamic>),
      );
}

class PageDto {
  final String id;
  final String notebookId;
  final String title;
  final String template;
  final List<CellDto> cells;

  PageDto({required this.id, required this.notebookId, required this.title, required this.template, required this.cells});

  factory PageDto.fromJson(Map<String, dynamic> j) => PageDto(
        id: j['id'] as String,
        notebookId: j['notebook_id'] as String,
        title: j['title'] as String? ?? '',
        template: j['template'] as String? ?? 'blank',
        cells: [for (final c in j['cells'] as List? ?? const []) CellDto.fromJson(c as Map<String, dynamic>)],
      );
}

class PageSummaryDto {
  final String id;
  final String title;
  final String template;

  PageSummaryDto({required this.id, required this.title, required this.template});

  factory PageSummaryDto.fromJson(Map<String, dynamic> j) =>
      PageSummaryDto(id: j['id'] as String, title: j['title'] as String? ?? '', template: j['template'] as String? ?? 'blank');
}

class NotebookDto {
  final String id;
  final String? folderId;
  final String title;
  final String coverColor;
  final List<String> pageOrder;

  NotebookDto({required this.id, this.folderId, required this.title, required this.coverColor, required this.pageOrder});

  factory NotebookDto.fromJson(Map<String, dynamic> j) => NotebookDto(
        id: j['id'] as String,
        folderId: j['folder_id'] as String?,
        title: j['title'] as String,
        coverColor: j['cover_color'] as String? ?? '#4A6FA5',
        pageOrder: [for (final id in j['page_order'] as List? ?? const []) id as String],
      );
}

class FolderDto {
  final String id;
  final String? parentId;
  final String name;

  FolderDto({required this.id, this.parentId, required this.name});

  factory FolderDto.fromJson(Map<String, dynamic> j) =>
      FolderDto(id: j['id'] as String, parentId: j['parent_id'] as String?, name: j['name'] as String);
}
