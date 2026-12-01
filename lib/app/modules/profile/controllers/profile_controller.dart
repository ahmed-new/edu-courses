import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:universa/app/theme/app_theme.dart';
import '../../../data/models/profile_model.dart';
import '../../../data/services/auth_service.dart';
import '../../../data/services/content_service.dart';
import '../../../data/services/logger_service.dart';

class ProfileController extends GetxController with WidgetsBindingObserver {
  final AuthService _authService = Get.find<AuthService>();
  final ContentService _contentService = Get.find<ContentService>();

  final profile = Rxn<Profile>();
  final isLoading = false.obs;
  final isLinkingTelegram = false.obs;

  bool _isFetchingProfile = false;
  bool _awaitingTelegramReturn = false;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    fetchProfile();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh the profile when the student returns from Telegram so the
    // backend-confirmed linking status is displayed.
    if (state == AppLifecycleState.resumed && _awaitingTelegramReturn) {
      _awaitingTelegramReturn = false;
      fetchProfile();
    }
  }

  Future<void> fetchProfile() async {
    if (_isFetchingProfile) return;
    _isFetchingProfile = true;
    isLoading.value = true;
    try {
      final data = await _authService.getProfile();
      profile.value = data;
    } finally {
      isLoading.value = false;
      _isFetchingProfile = false;
    }
  }

  Future<void> linkTelegram() async {
    if (isLinkingTelegram.value) return;
    final user = profile.value;
    if (user == null || user.role != 'student') return;

    isLinkingTelegram.value = true;
    try {
      final result = await _contentService.getTelegramLink();

      if (result.alreadyLinked) {
        await fetchProfile();
        LoggerService().success('حساب تلجرام مرتبط بنجاح.', title: 'ربط تلجرام');
        return;
      }

      final url = result.url;
      if (url == null || url.isEmpty) {
        LoggerService().error(
          result.detail ?? 'تعذر إنشاء رابط الربط.',
          title: 'ربط تلجرام',
        );
        return;
      }

      // Only open the backend-provided HTTPS Telegram URL. Bot usernames and
      // linking tokens are never hardcoded or generated in Flutter.
      final uri = Uri.tryParse(url);
      final isTelegramUrl = uri != null &&
          uri.scheme == 'https' &&
          (uri.host == 't.me' || uri.host == 'telegram.me');
      if (!isTelegramUrl) {
        LoggerService().error('تعذر إنشاء رابط الربط.', title: 'ربط تلجرام');
        return;
      }

      bool opened;
      try {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }

      if (!opened) {
        LoggerService().error(
          'تعذر فتح تلجرام. تأكد من تثبيت التطبيق.',
          title: 'ربط تلجرام',
        );
        return;
      }

      // Opening Telegram must not mark the account as linked locally. The
      // profile is refreshed when the student returns to EduCourses.
      _awaitingTelegramReturn = true;
    } catch (_) {
      LoggerService().error(
        'تعذر ربط حساب تلجرام. تحقق من اتصالك بالإنترنت.',
        title: 'ربط تلجرام',
      );
    } finally {
      isLinkingTelegram.value = false;
    }
  }

  void logout() {
    Get.dialog(
      AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'تأكيد تسجيل الخروج',
          style: GoogleFonts.cairo(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'هل أنت متأكد من أنك تريد تسجيل الخروج؟',
          style: GoogleFonts.cairo(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text(
              'إلغاء',
              style: GoogleFonts.cairo(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: AppColors.textPrimary,
            ),
            onPressed: () async {
              await _authService.logout();
              Get.offAllNamed('/login');
            },
            child: Text(
              'تسجيل الخروج',
              style: GoogleFonts.cairo(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void deleteAccount() {
    Get.dialog(
      AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'تأكيد حذف الحساب',
          style: GoogleFonts.cairo(
            color: AppColors.danger,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'هل أنت متأكد من حذف الحساب بشكل نهائي؟ سيتم حذف كافة بياناتك وصلاحيات الوصول المرتبطة بحسابك ولا يمكن التراجع عن هذا الإجراء.',
          style: GoogleFonts.cairo(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text(
              'إلغاء',
              style: GoogleFonts.cairo(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: AppColors.textPrimary,
            ),
            onPressed: () async {
              await _authService.logout();
              Get.offAllNamed('/login');
              Get.snackbar(
                'حذف الحساب',
                'تم تقديم طلب حذف الحساب وتسجيل الخروج بنجاح',
                snackPosition: SnackPosition.BOTTOM,
                backgroundColor: AppColors.danger,
                colorText: AppColors.textPrimary,
              );
            },
            child: Text(
              'حذف الحساب نهائياً',
              style: GoogleFonts.cairo(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
