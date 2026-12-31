import '../../../core/utils/json_parsing.dart';
import '../../association/notices/notice_item.dart' show NoticeImageItem;

// Methodological by psychologists; technical by administrators and teacher after a lesson, the pupil's diary;
// administrator: an administrator's note on a teacher.
enum StudentNoteKind
{
  methodological('methodological-notes'),
  technical('technical-notes'),
  teacher('teacher-notes'),
  administrator('administrator-notes');

  // The collection under /people/{tax_code}/.
  final String path;

  const StudentNoteKind(this.path);
}

class StudentNoteItem
{
  final int id;
  // For a teacher's note in parts, the parts joined.
  final String text;
  final String authorTaxCode;
  final String authorName;
  final DateTime createdAt;

  // False for plain text, as the diary's notes are.
  final bool markdown;

  // The images the text shows; plain text has none.
  final List<NoticeImageItem> images;

  // A teacher's note only: the lesson it follows and its parts, any left out; none when it is one text.
  final DateTime? lessonDate;
  final List<String> subjects;
  final String? workedOn;
  final String? leftToDo;
  final String? difficulties;

  // For the teacher reading: never opened yet.
  final bool unread;

  const StudentNoteItem({
    required this.id,
    required this.text,
    required this.authorTaxCode,
    required this.authorName,
    required this.createdAt,
    this.markdown = true,
    this.images = const [],
    this.lessonDate,
    this.subjects = const [],
    this.workedOn,
    this.leftToDo,
    this.difficulties,
    this.unread = false,
  });

  // In the diary's order.
  List<String?> get parts => [workedOn, leftToDo, difficulties];

  bool get hasParts => parts.any((part) => part != null);

  factory StudentNoteItem.fromJson(Map<String, dynamic> json)
  {
    return StudentNoteItem(
      id: json['id'] as int,
      text: json['text'] as String,
      authorTaxCode: json['author_tax_code'] as String,
      authorName: json['author_name'] as String,
      createdAt: parseInstant(json['created_at'])!.toLocal(),
      markdown: json['markdown'] as bool? ?? true,
      images: parseOptionalList(json['images'], NoticeImageItem.fromJson) ?? const [],
      lessonDate: parseDate(json['lesson_date']),
      subjects: [...?(json['subjects'] as List?)?.cast<String>()],
      workedOn: json['worked_on'] as String?,
      leftToDo: json['left_to_do'] as String?,
      difficulties: json['difficulties'] as String?,
      unread: json['unread'] as bool? ?? false,
    );
  }
}
