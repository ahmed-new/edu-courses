class Profile {
  final int id;
  final String username;
  final String role;
  final int activeSubjectsCount;
  final bool telegramLinked;

  Profile({
    required this.id,
    required this.username,
    required this.role,
    required this.activeSubjectsCount,
    this.telegramLinked = false,
  });

  factory Profile.fromJson(Map<String, dynamic> json) {
    return Profile(
      id: json['id'] ?? 0,
      username: json['username'] ?? '',
      role: json['role'] ?? '',
      activeSubjectsCount: json['active_subjects_count'] ?? 0,
      telegramLinked: json['telegram_linked'] == true,
    );
  }
}

/// Result of `POST /api/mobile/telegram/link/`.
class TelegramLinkResult {
  final bool alreadyLinked;
  final String? url;
  final String? detail;

  TelegramLinkResult({
    required this.alreadyLinked,
    this.url,
    this.detail,
  });

  factory TelegramLinkResult.fromJson(Map<String, dynamic> json) {
    final rawUrl = json['url']?.toString();
    final rawDetail = json['detail']?.toString();
    return TelegramLinkResult(
      alreadyLinked: json['already_linked'] == true,
      url: (rawUrl != null && rawUrl.isNotEmpty) ? rawUrl : null,
      detail: (rawDetail != null && rawDetail.isNotEmpty) ? rawDetail : null,
    );
  }
}
