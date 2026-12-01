import 'dart:convert';
import 'package:flutter/foundation.dart' hide Category;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'auth_service.dart';
import '../models/subject_model.dart';
import '../models/category_model.dart';
import '../models/instructor_model.dart';
import '../models/enrollment_model.dart';
import '../models/profile_model.dart';

class LessonLockedException implements Exception {
  final String message;
  final int? suggestedLessonId;
  LessonLockedException(this.message, this.suggestedLessonId);
}

/// Raised when a viewing-window request fails or returns a malformed payload.
/// Callers must surface this as a viewing-verification failure, never as
/// unrestricted viewing.
class ViewingWindowException implements Exception {
  final String message;
  ViewingWindowException(this.message);
  @override
  String toString() => 'ViewingWindowException($message)';
}

class ContentService extends GetxService {
  final String _baseUrl = 'https://educourses.site';
  final AuthService _authService = Get.find<AuthService>();

  Future<Map<String, String>> _getHeaders({bool videoCapabilities = false}) async {
    final token = await _authService.getAccessToken();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
      if (videoCapabilities) 'X-Video-Capabilities': 'separate-download-v1',
    };
  }

  Future<List<Subject>> getSubjects({
    String? categorySlug,
    int? instructorId,
  }) async {
    String url = '$_baseUrl/api/mobile/subjects/';

    // Build query parameters
    List<String> queryParams = [];
    if (categorySlug != null && categorySlug.isNotEmpty) {
      queryParams.add('category=$categorySlug');
    }
    if (instructorId != null) {
      queryParams.add('instructor=$instructorId');
    }

    if (queryParams.isNotEmpty) {
      url += '?${queryParams.join('&')}';
    }

    try {
      final headers = await _getHeaders();
      final response = await http.get(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((json) => Subject.fromJson(json)).toList();
      } else {
        throw Exception('Failed to load subjects');
      }
    } catch (e) {
      debugPrint('Error fetching subjects: $e');
      return [];
    }
  }

  Future<List<Category>> getCategories() async {
    final url = '$_baseUrl/api/mobile/categories/';

    try {
      final headers = await _getHeaders();
      final response = await http.get(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((json) => Category.fromJson(json)).toList();
      } else {
        throw Exception('Failed to load categories');
      }
    } catch (e) {
      debugPrint('Error fetching categories: $e');
      return [];
    }
  }

  Future<List<Instructor>> getInstructors() async {
    final url = '$_baseUrl/api/mobile/instructors/';

    try {
      final headers = await _getHeaders();
      final response = await http.get(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((json) => Instructor.fromJson(json)).toList();
      } else {
        throw Exception('Failed to load instructors');
      }
    } catch (e) {
      debugPrint('Error fetching instructors: $e');
      return [];
    }
  }

  Future<Subject?> getSubjectDetails(String slug) async {
    final url = '$_baseUrl/api/mobile/subjects/$slug';
    final headers = await _getHeaders();

    try {
      final response = await http.get(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final Map<String, dynamic> data = jsonDecode(
          utf8.decode(response.bodyBytes),
        );
        return Subject.fromJson(data);
      } else {
        throw Exception('Failed to load subject details');
      }
    } catch (e) {
      debugPrint('Error fetching subject details: $e');
      return null;
    }
  }

  Future<Lesson?> getLessonDetails(int lessonId) async {
    final url = '$_baseUrl/api/mobile/lessons/$lessonId/';
    final headers = await _getHeaders(videoCapabilities: true);

    try {
      final response = await http.get(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final Map<String, dynamic> data = jsonDecode(
          utf8.decode(response.bodyBytes),
        );
        return Lesson.fromJson(data);
      } else {
        final body = jsonDecode(utf8.decode(response.bodyBytes));
        if (body['detail'] == "Previous lessons must be completed first.") {
          throw LessonLockedException(
            body['detail'],
            body['suggested_lesson_id'],
          );
        }
        throw Exception('Failed to load lesson details');
      }
    } catch (e) {
      if (e is LessonLockedException) rethrow;
      debugPrint('Error fetching lesson details: $e');
      return null;
    }
  }

  /// Read-only viewing-window state. Never starts or extends a window.
  Future<ViewingWindowInfo> getViewingWindowStatus(int lessonId) async {
    final url = '$_baseUrl/api/mobile/lessons/$lessonId/viewing-window/';
    final headers = await _getHeaders(videoCapabilities: true);

    http.Response response;
    try {
      response = await http.get(Uri.parse(url), headers: headers);
    } catch (e) {
      debugPrint('Error fetching viewing window status: $e');
      throw ViewingWindowException('viewing_window_request_failed');
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final Map<String, dynamic> data = jsonDecode(
          utf8.decode(response.bodyBytes),
        );
        return ViewingWindowInfo.fromJson(data);
      } catch (e) {
        debugPrint('Malformed viewing window status payload: $e');
        throw ViewingWindowException('viewing_window_malformed');
      }
    }

    debugPrint('Viewing window status failed: HTTP ${response.statusCode}');
    throw ViewingWindowException('viewing_window_http_${response.statusCode}');
  }

  /// Idempotent activation of the viewing window. The backend never resets or
  /// extends an existing window and refuses to restart an expired one.
  Future<ViewingWindowInfo> startViewingWindow(int lessonId) async {
    final url = '$_baseUrl/api/mobile/lessons/$lessonId/viewing-window/';
    final headers = await _getHeaders(videoCapabilities: true);

    http.Response response;
    try {
      response = await http.post(Uri.parse(url), headers: headers);
    } catch (e) {
      debugPrint('Error starting viewing window: $e');
      throw ViewingWindowException('viewing_window_request_failed');
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final Map<String, dynamic> data = jsonDecode(
          utf8.decode(response.bodyBytes),
        );
        return ViewingWindowInfo.fromJson(data);
      } catch (e) {
        debugPrint('Malformed viewing window start payload: $e');
        throw ViewingWindowException('viewing_window_malformed');
      }
    }

    debugPrint('Starting viewing window failed: HTTP ${response.statusCode}');
    throw ViewingWindowException('viewing_window_http_${response.statusCode}');
  }

  /// Requests a Telegram linking URL for the authenticated student.
  ///
  /// 503 / 403 responses are returned as [TelegramLinkResult.detail] so the UI
  /// can surface the backend-provided message. The linking token inside the
  /// returned URL is never logged here.
  Future<TelegramLinkResult> getTelegramLink() async {
    final url = '$_baseUrl/api/mobile/telegram/link/';
    final headers = await _getHeaders();

    final response = await http.post(Uri.parse(url), headers: headers);

    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        data = decoded;
      }
    } catch (e) {
      debugPrint('Malformed telegram link response: $e');
      data = null;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (data == null) {
        throw Exception('Malformed telegram link response');
      }
      return TelegramLinkResult.fromJson(data);
    }

    final detail = (data != null && data['detail'] != null)
        ? data['detail'].toString()
        : null;
    return TelegramLinkResult(alreadyLinked: false, url: null, detail: detail);
  }

  Future<Map<String, dynamic>> completeLesson(int lessonId) async {
    final url = '$_baseUrl/api/mobile/lessons/$lessonId/complete/';
    final headers = await _getHeaders();

    try {
      final response = await http.post(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return jsonDecode(utf8.decode(response.bodyBytes));
      } else {
        return jsonDecode(utf8.decode(response.bodyBytes));
      }
    } catch (e) {
      debugPrint('Error completing lesson: $e');
      return {'ok': false, 'detail': 'حدث خطأ غير متوقع'};
    }
  }

  Future<List<Enrollment>> getMyEnrollments() async {
    final url = '$_baseUrl/api/mobile/my-enrollments/';
    final headers = await _getHeaders();

    try {
      final response = await http.get(Uri.parse(url), headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((json) => Enrollment.fromJson(json)).toList();
      } else {
        throw Exception('Failed to load enrollments');
      }
    } catch (e) {
      debugPrint('Error fetching enrollments: $e');
      return [];
    }
  }
}
