import 'category_model.dart';
import 'instructor_model.dart';

class Subject {
  final int id;
  final String name;
  final String slug;
  final String description;
  final String coverImage;
  final bool isEnrolled;
  final String enrollmentStatus;
  final Instructor instructor;
  final Category category;
  final List<Course> courses;

  Subject({
    required this.id,
    required this.name,
    required this.slug,
    required this.description,
    required this.coverImage,
    required this.isEnrolled,
    required this.enrollmentStatus,
    required this.instructor,
    required this.category,
    this.courses = const [],
  });

  factory Subject.fromJson(Map<String, dynamic> json) {
    var coursesList = <Course>[];
    if (json['courses'] != null) {
      coursesList = (json['courses'] as List)
          .map((courseJson) => Course.fromJson(courseJson))
          .toList();
    }

    return Subject(
      id: json['id'] ?? 0,
      name: json['name'] ?? '',
      slug: json['slug'] ?? '',
      description: json['description'] ?? '',
      coverImage: json['cover_image'] != null 
          ? json['cover_image'].toString().trim() 
          : '',
      isEnrolled: json['is_enrolled'] ?? false,
      enrollmentStatus: json['enrollment_status']?.toString() ?? '',
      instructor: json['instructor'] != null
          ? Instructor.fromJson(json['instructor'])
          : Instructor(id: 0, username: '', fullName: ''),
      category: json['category'] != null
          ? Category.fromJson(json['category'])
          : Category(id: 0, name: '', slug: ''),
      courses: coursesList,
    );
  }
}

class Course {
  final int id;
  final String title;
  final int orderIndex;
  final List<Lesson> lessons;

  Course({
    required this.id,
    required this.title,
    required this.orderIndex,
    required this.lessons,
  });

  factory Course.fromJson(Map<String, dynamic> json) {
    var lessonsList = <Lesson>[];
    if (json['lessons'] != null) {
      lessonsList = (json['lessons'] as List)
          .map((lessonJson) => Lesson.fromJson(lessonJson))
          .toList();
    }
    return Course(
      id: json['id'] ?? 0,
      title: json['title'] ?? '',
      orderIndex: json['order_index'] ?? 0,
      lessons: lessonsList,
    );
  }
}

class Lesson {
  final int id;
  final String title;
  final int orderIndex;
  final int? durationSeconds;
  final bool isFreePreview;
  final bool isCompleted;
  final String? videoUrl;
  final String? directHlsUrl;
  final String? downloadUrl;
  final String? pdfUrl;
  final String? externalExamUrl;
  final bool streamingLocked;
  final bool updateRequired;
  final String viewingWindowState;
  final int? viewingWindowRemainingSeconds;
  final int? viewingWindowDurationSeconds;
  final DateTime? viewingWindowExpiresAt;

  Lesson({
    required this.id,
    required this.title,
    required this.orderIndex,
    this.durationSeconds,
    required this.isFreePreview,
    required this.isCompleted,
    this.videoUrl,
    this.directHlsUrl,
    this.downloadUrl,
    this.pdfUrl,
    this.externalExamUrl,
    this.streamingLocked = false,
    this.updateRequired = false,
    this.viewingWindowState = ViewingWindowState.unknown,
    this.viewingWindowRemainingSeconds,
    this.viewingWindowDurationSeconds,
    this.viewingWindowExpiresAt,
  });

  factory Lesson.fromJson(Map<String, dynamic> json) {
    return Lesson(
      id: _asInt(json['id']) ?? 0,
      title: json['title']?.toString() ?? '',
      orderIndex: _asInt(json['order_index']) ?? 0,
      durationSeconds: _asInt(json['duration_seconds']),
      isFreePreview: json['is_free_preview'] == true,
      isCompleted: json['is_completed'] == true,
      videoUrl: json['video_url']?.toString(),
      directHlsUrl: json['direct_hls_url']?.toString(),
      downloadUrl: json['download_url']?.toString(),
      pdfUrl: json['pdf_url']?.toString(),
      externalExamUrl: json['external_exam_url']?.toString(),
      streamingLocked: json['streaming_locked'] == true,
      updateRequired: json['update_required'] == true,
      viewingWindowState: ViewingWindowState.parse(json['viewing_window_state']),
      viewingWindowRemainingSeconds:
          _asInt(json['viewing_window_remaining_seconds']),
      viewingWindowDurationSeconds:
          _asInt(json['viewing_window_duration_seconds']),
      viewingWindowExpiresAt:
          _asDateTime(json['viewing_window_expires_at']),
    );
  }

  Lesson copyWith({
    int? id,
    String? title,
    int? orderIndex,
    int? durationSeconds,
    bool? isFreePreview,
    bool? isCompleted,
    String? videoUrl,
    String? directHlsUrl,
    String? downloadUrl,
    String? pdfUrl,
    String? externalExamUrl,
    bool? streamingLocked,
    bool? updateRequired,
    String? viewingWindowState,
    int? viewingWindowRemainingSeconds,
    int? viewingWindowDurationSeconds,
    DateTime? viewingWindowExpiresAt,
  }) {
    return Lesson(
      id: id ?? this.id,
      title: title ?? this.title,
      orderIndex: orderIndex ?? this.orderIndex,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      isFreePreview: isFreePreview ?? this.isFreePreview,
      isCompleted: isCompleted ?? this.isCompleted,
      videoUrl: videoUrl ?? this.videoUrl,
      directHlsUrl: directHlsUrl ?? this.directHlsUrl,
      downloadUrl: downloadUrl ?? this.downloadUrl,
      pdfUrl: pdfUrl ?? this.pdfUrl,
      externalExamUrl: externalExamUrl ?? this.externalExamUrl,
      streamingLocked: streamingLocked ?? this.streamingLocked,
      updateRequired: updateRequired ?? this.updateRequired,
      viewingWindowState: viewingWindowState ?? this.viewingWindowState,
      viewingWindowRemainingSeconds:
          viewingWindowRemainingSeconds ?? this.viewingWindowRemainingSeconds,
      viewingWindowDurationSeconds:
          viewingWindowDurationSeconds ?? this.viewingWindowDurationSeconds,
      viewingWindowExpiresAt:
          viewingWindowExpiresAt ?? this.viewingWindowExpiresAt,
    );
  }
}

/// Canonical viewing-window states.
///
/// Backend states: [disabled], [notStarted], [active], [expired].
/// Client-only states: [unknown], [error].
///
/// A missing or unrecognized backend value is always mapped to [unknown]
/// and never to [disabled].
class ViewingWindowState {
  ViewingWindowState._();

  static const String disabled = 'disabled';
  static const String notStarted = 'not_started';
  static const String active = 'active';
  static const String expired = 'expired';
  static const String unknown = 'unknown';
  static const String error = 'error';

  static String parse(dynamic raw) {
    if (raw is! String) return unknown;
    switch (raw) {
      case disabled:
        return disabled;
      case notStarted:
        return notStarted;
      case active:
        return active;
      case expired:
        return expired;
      default:
        return unknown;
    }
  }
}

/// Typed model for the viewing-window endpoint response
/// (`GET|POST /api/mobile/lessons/{id}/viewing-window/`).
class ViewingWindowInfo {
  final bool restrictionEnabled;
  final String state;
  final int? remainingSeconds;
  final DateTime? expiresAt;
  final int? viewingWindowDurationSeconds;

  ViewingWindowInfo({
    required this.restrictionEnabled,
    required this.state,
    this.remainingSeconds,
    this.expiresAt,
    this.viewingWindowDurationSeconds,
  });

  factory ViewingWindowInfo.fromJson(Map<String, dynamic> json) {
    return ViewingWindowInfo(
      restrictionEnabled: json['restriction_enabled'] == true,
      state: ViewingWindowState.parse(json['state']),
      remainingSeconds: _asInt(json['remaining_seconds']),
      expiresAt: _asDateTime(json['expires_at']),
      viewingWindowDurationSeconds:
          _asInt(json['viewing_window_duration_seconds']),
    );
  }
}

int? _asInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

DateTime? _asDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString());
}
