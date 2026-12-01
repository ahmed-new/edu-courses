import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:better_player_plus/better_player_plus.dart';
import 'dart:async';
import 'dart:io';
import '../../../data/models/subject_model.dart';
import 'package:universa/app/data/services/content_service.dart';
import 'package:universa/app/data/services/download_service.dart';
import 'package:universa/app/data/services/logger_service.dart';
import 'package:universa/app/theme/app_theme.dart';

import '../../subject_details/controllers/subject_details_controller.dart';
import '../views/widgets/video_watermark_overlay.dart';

class LessonDetailsController extends GetxController with WidgetsBindingObserver {
  final ContentService _contentService = Get.find<ContentService>();
  final DownloadService _downloadService = Get.find<DownloadService>();
  HttpServer? _localHlsServer;

  final RxInt lessonId = 0.obs;
  final RxnInt nextLessonId = RxnInt();
  final RxnInt prevLessonId = RxnInt();

  final isLocked = false.obs;
  final RxnInt suggestedLessonId = RxnInt();

  final isLoading = true.obs;
  final lesson = Rxn<Lesson>();

  BetterPlayerController? betterPlayerController;
  final isVideoLoading = true.obs;
  final hasVideoError = false.obs;
  final videoErrorMessage = ''.obs;
  StreamSubscription? _downloadProgressSubscription;
  bool _handlingVideoError = false;

  final downloadProgress = 0.obs;
  final isDownloading = false.obs;
  final isPaused = false.obs;
  final isDownloaded = false.obs;
  String? currentTaskId;

  // ---------------------------------------------------------------------------
  // Viewing-window state
  // ---------------------------------------------------------------------------
  final viewingWindowState = ViewingWindowState.unknown.obs;
  final viewingWindowError = ''.obs;
  final remainingSeconds = 0.obs;
  final isOfflinePlayback = false.obs;

  Timer? _countdownTimer;
  Stopwatch? _countdownStopwatch;
  int _countdownSeedSeconds = 0;
  bool _viewingDialogOpen = false;
  bool _isStartingViewingWindow = false;
  bool _suppressNextRemainingDialog = false;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);

    final args = Get.arguments;
    if (args is int) {
      lessonId.value = args;
    } else if (args is Map) {
      lessonId.value = args['id'];
    }

    _updateNavigationIds();
    fetchLessonDetails();

    // Listen to global progress stream
    _downloadProgressSubscription = _downloadService.progressStream.listen((event) {
      if (lesson.value != null && event['lesson_id'] == lesson.value!.id) {
        downloadProgress.value = event['progress'];
        final status = event['status'];

        if (status == 1) {
          // Running
          isDownloading.value = true;
          isPaused.value = false;
          isDownloaded.value = false;
        } else if (status == 3) {
          // Success
          isDownloading.value = false;
          isPaused.value = false;
          isDownloaded.value = true;
          LoggerService().success('تم تحميل الدرس بنجاح', title: 'تحميل');
        } else if (status == 5) {
          // Paused
          isDownloading.value = false;
          isPaused.value = true;
        } else {
          // Failed/Cancelled
          isDownloading.value = false;
          isPaused.value = false;
          // Only show error if we were expecting it to run
          // LoggerService().error('فشل التحميل', title: 'خطأ');
        }
      }
    });
  }

  void _updateNavigationIds() {
    try {
      if (Get.isRegistered<SubjectDetailsController>()) {
        final subjectController = Get.find<SubjectDetailsController>();
        nextLessonId.value = subjectController.getNextLessonId(lessonId.value);
        prevLessonId.value = subjectController.getPrevLessonId(lessonId.value);
      }
    } catch (e) {
      debugPrint('SubjectDetailsController not found or error: $e');
    }
  }

  Future<void> loadLesson(int newId) async {
    // Stop current video
    final oldController = betterPlayerController;
    betterPlayerController = null;
    try {
      oldController?.dispose();
    } catch (_) {}
    _localHlsServer?.close(force: true);
    _localHlsServer = null;

    // Cancel the previous countdown and reset viewing state
    _closeViewingDialogIfOpen();
    _resetViewingState();

    // Reset state
    lessonId.value = newId;
    lesson.value = null;
    isLoading.value = true;
    isVideoLoading.value = true;
    hasVideoError.value = false;
    videoErrorMessage.value = '';
    isDownloading.value = false;
    isPaused.value = false;
    isDownloaded.value = false;
    downloadProgress.value = 0;

    // Update navigation
    _updateNavigationIds();

    // Fetch new details
    await fetchLessonDetails();
  }

  Future<void> fetchLessonDetails() async {
    isLoading.value = true;
    isLocked.value = false;
    viewingWindowError.value = '';
    try {
      final result = await _contentService.getLessonDetails(lessonId.value);
      if (isClosed) return;
      if (result != null) {
        lesson.value = result;
        await _checkDownloadStatus();
        if (isClosed) return;
        await _handleViewingFlow();
      }
    } on LessonLockedException catch (e) {
      isLocked.value = true;
      suggestedLessonId.value = e.suggestedLessonId;
    } catch (e) {
      debugPrint('Error fetching lesson details: $e');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> _checkDownloadStatus() async {
    final info = await _downloadService.getDownloadInfo(lessonId.value);
    if (info != null) {
      currentTaskId = info['download_id'];
      downloadProgress.value = info['download_progress'] ?? 0;
      isDownloaded.value = info['download_status'] == 3;
      isDownloading.value = info['download_status'] == 1;
      isPaused.value = info['download_status'] == 5;
    }
  }

  // ---------------------------------------------------------------------------
  // Viewing-window flow
  // ---------------------------------------------------------------------------

  Future<void> _handleViewingFlow() async {
    if (lesson.value == null) return;

    // 3) A completed and usable local copy bypasses viewing restrictions.
    final hasLocal = await _hasUsableLocalCopy();
    if (isClosed) return;
    if (hasLocal) {
      await _initializePlayer();
      return;
    }

    // 5) Otherwise follow the authoritative backend viewing state.
    final state = lesson.value!.viewingWindowState;
    viewingWindowState.value = state;

    switch (state) {
      case ViewingWindowState.disabled:
        await _initializePlayer();
        break;
      case ViewingWindowState.notStarted:
        _showInitialViewingDialog();
        break;
      case ViewingWindowState.active:
        final remaining = lesson.value!.viewingWindowRemainingSeconds ?? 0;
        if (remaining <= 0) {
          _onViewingExpired();
        } else {
          _startCountdown(remaining);
          if (_suppressNextRemainingDialog) {
            // Do not re-prompt right after a successful initial activation.
            _suppressNextRemainingDialog = false;
            await _initializePlayer();
          } else {
            _showRemainingTimeDialog();
          }
        }
        break;
      case ViewingWindowState.expired:
        _onViewingExpired();
        break;
      default:
        _applyViewingError(
          ViewingWindowState.unknown,
          'تعذر التحقق من فترة المشاهدة: حالة غير معروفة من الخادم.',
        );
        break;
    }
  }

  Future<bool> _hasUsableLocalCopy() async {
    final info = await _downloadService.getDownloadInfo(lessonId.value);
    if (info == null || info['download_status'] != 3) return false;
    final rawPath = info['local_video_path'];
    if (rawPath == null) return false;
    final file = await _downloadService.resolveVideoFile(rawPath);
    return file.exists();
  }

  /// Online playback is only allowed with an authorized, unexpired window.
  bool _canStreamOnline() {
    final current = lesson.value;
    if (current == null) return false;
    if (current.streamingLocked) return false;
    switch (viewingWindowState.value) {
      case ViewingWindowState.disabled:
        return true;
      case ViewingWindowState.active:
        return remainingSeconds.value > 0;
      default:
        return false;
    }
  }

  String _viewingErrorMessageFor(String state) {
    if (state == ViewingWindowState.unknown) {
      return 'تعذر التحقق من فترة المشاهدة: حالة غير معروفة من الخادم.';
    }
    return 'تعذر التحقق من فترة المشاهدة. يرجى إعادة المحاولة أو التواصل مع الدعم.';
  }

  void _applyViewingError(String state, String message) {
    viewingWindowState.value = state;
    viewingWindowError.value = message;
    isVideoLoading.value = false;
    hasVideoError.value = false;
    _disposeRemotePlayer();
  }

  // ---------------------------------------------------------------------------
  // Countdown (monotonic elapsed-time, anchored to server remaining seconds)
  // ---------------------------------------------------------------------------

  void _startCountdown(int seconds) {
    _cancelCountdown();
    _countdownSeedSeconds = seconds < 0 ? 0 : seconds;
    remainingSeconds.value = _countdownSeedSeconds;
    if (_countdownSeedSeconds <= 0) {
      _onViewingExpired();
      return;
    }
    _countdownStopwatch = Stopwatch()..start();
    _countdownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _tickCountdown(),
    );
  }

  void _tickCountdown() {
    final stopwatch = _countdownStopwatch;
    if (stopwatch == null) return;
    final remaining = _countdownSeedSeconds - stopwatch.elapsed.inSeconds;
    if (remaining <= 0) {
      remainingSeconds.value = 0;
      _onViewingExpired();
    } else {
      remainingSeconds.value = remaining;
    }
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _countdownStopwatch?.stop();
    _countdownStopwatch = null;
    _countdownSeedSeconds = 0;
  }

  void _onViewingExpired() {
    if (isClosed) return;
    _cancelCountdown();
    remainingSeconds.value = 0;
    viewingWindowState.value = ViewingWindowState.expired;
    viewingWindowError.value = '';
    isOfflinePlayback.value = false;
    _disposeRemotePlayer();
    _closeViewingDialogIfOpen();
  }

  void _disposeRemotePlayer() {
    final controller = betterPlayerController;
    betterPlayerController = null;
    try {
      if (controller != null && controller.isFullScreen) {
        controller.exitFullScreen();
      }
    } catch (_) {}
    try {
      controller?.dispose();
    } catch (_) {}
    _localHlsServer?.close(force: true);
    _localHlsServer = null;
  }

  void _resetViewingState() {
    _cancelCountdown();
    remainingSeconds.value = 0;
    viewingWindowState.value = ViewingWindowState.unknown;
    viewingWindowError.value = '';
    isOfflinePlayback.value = false;
    _viewingDialogOpen = false;
    _suppressNextRemainingDialog = false;
  }

  void _closeViewingDialogIfOpen() {
    if (!_viewingDialogOpen) return;
    _viewingDialogOpen = false;
    if (Get.isDialogOpen ?? false) {
      Get.back();
    }
  }

  String _formatHms(int totalSeconds) {
    final value = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = value ~/ 3600;
    final minutes = (value % 3600) ~/ 60;
    final seconds = value % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(hours)}:${two(minutes)}:${two(seconds)}';
  }

  String? _formatArabicDuration(int? seconds) {
    if (seconds == null || seconds <= 0) return null;
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;

    String minutesText(int m) => m == 1
        ? 'دقيقة'
        : (m == 2 ? 'دقيقتين' : (m <= 10 ? '$m دقائق' : '$m دقيقة'));

    if (hours > 0) {
      final hourText = hours == 1
          ? 'ساعة'
          : (hours == 2
              ? 'ساعتين'
              : (hours <= 10 ? '$hours ساعات' : '$hours ساعة'));
      if (minutes > 0) {
        return '$hourText و${minutesText(minutes)}';
      }
      return hourText;
    }

    if (minutes > 0) {
      return minutesText(minutes);
    }

    return '$seconds ثانية';
  }

  // ---------------------------------------------------------------------------
  // Dialogs
  // ---------------------------------------------------------------------------

  void _showInitialViewingDialog() {
    if (_viewingDialogOpen || isClosed) return;
    _viewingDialogOpen = true;
    isVideoLoading.value = false;

    final durationText = _formatArabicDuration(
      lesson.value?.viewingWindowDurationSeconds,
    );
    final message = durationText == null
        ? 'بمجرد المتابعة، ستبدأ فترة مشاهدة هذه المحاضرة أونلاين. بعد انتهاء المدة، يمكنك تحميل المحاضرة ومشاهدتها بدون إنترنت من خلال التطبيق.'
        : 'بمجرد المتابعة، ستبدأ فترة مشاهدة هذه المحاضرة أونلاين لمدة $durationText. بعد انتهاء المدة، يمكنك تحميل المحاضرة ومشاهدتها بدون إنترنت من خلال التطبيق.';

    Get.dialog(
      AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'بدء فترة مشاهدة المحاضرة',
          style: GoogleFonts.cairo(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.timer_outlined, color: AppColors.primaryLight),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.cairo(color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _viewingDialogOpen = false;
              Get.back(); // close dialog
              Get.back(); // close lesson screen without starting the window
            },
            child: Text(
              'إلغاء',
              style: GoogleFonts.cairo(color: AppColors.textSecondary),
            ),
          ),
          StatefulBuilder(
            builder: (context, setState) {
              return ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textPrimary,
                ),
                onPressed: _isStartingViewingWindow
                    ? null
                    : () async {
                        setState(() => _isStartingViewingWindow = true);
                        await _confirmStartViewingWindow();
                        if (context.mounted) {
                          setState(() => _isStartingViewingWindow = false);
                        }
                      },
                child: Text(
                  'موافق، متابعة',
                  style: GoogleFonts.cairo(fontWeight: FontWeight.bold),
                ),
              );
            },
          ),
        ],
      ),
      barrierDismissible: false,
    );
  }

  Future<void> _confirmStartViewingWindow() async {
    final id = lessonId.value;

    try {
      await _contentService.startViewingWindow(id);
    } on ViewingWindowException catch (e) {
      debugPrint('Failed to start viewing window: ${e.message}');
    } catch (e) {
      debugPrint('Failed to start viewing window: $e');
    }

    if (isClosed || lessonId.value != id) return;

    _viewingDialogOpen = false;
    if (Get.isDialogOpen ?? false) {
      Get.back(); // close the initial dialog
    }

    if (isClosed || lessonId.value != id) return;

    // Fetch fresh lesson details to obtain fresh authorized streaming URLs.
    // Suppress a second prompt right after activation.
    _suppressNextRemainingDialog = true;
    await fetchLessonDetails();
  }

  void _showRemainingTimeDialog() {
    if (_viewingDialogOpen || isClosed) return;
    if (remainingSeconds.value <= 0) {
      _onViewingExpired();
      return;
    }
    _viewingDialogOpen = true;
    isVideoLoading.value = false;

    Get.dialog(
      AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'الوقت المتبقي للمشاهدة',
          style: GoogleFonts.cairo(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.timer_outlined,
                  color: AppColors.primaryLight,
                ),
                const SizedBox(width: 12),
                Obx(
                  () => Text(
                    'الوقت المتبقي: ${_formatHms(remainingSeconds.value)}',
                    style: GoogleFonts.cairo(
                      color: AppColors.primaryLight,
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'يمكنك متابعة المشاهدة الآن. لا يتم إعادة تعيين الوقت عند إغلاق التطبيق.',
              style: GoogleFonts.cairo(color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _viewingDialogOpen = false;
              Get.back(); // close dialog
              Get.back(); // close lesson screen
            },
            child: Text(
              'إلغاء',
              style: GoogleFonts.cairo(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.textPrimary,
            ),
            onPressed: () async {
              _viewingDialogOpen = false;
              if (remainingSeconds.value <= 0) {
                Get.back();
                _onViewingExpired();
                return;
              }
              Get.back();
              await _initializePlayer();
            },
            child: Text(
              'متابعة المشاهدة',
              style: GoogleFonts.cairo(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      barrierDismissible: false,
    );
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _revalidateViewingWindow();
    }
  }

  Future<void> _revalidateViewingWindow() async {
    if (isClosed) return;
    if (isOfflinePlayback.value) return; // never interfere with offline playback
    if (viewingWindowState.value != ViewingWindowState.active) return;

    final id = lessonId.value;
    try {
      final info = await _contentService.getViewingWindowStatus(id);
      if (isClosed || lessonId.value != id) return;
      if (isOfflinePlayback.value) return;

      switch (info.state) {
        case ViewingWindowState.active:
          final remaining = info.remainingSeconds ?? 0;
          if (remaining <= 0) {
            _onViewingExpired();
          } else {
            // Correct drift by re-seeding the monotonic countdown.
            _startCountdown(remaining);
          }
          break;
        case ViewingWindowState.expired:
          _onViewingExpired();
          break;
        case ViewingWindowState.disabled:
          viewingWindowState.value = ViewingWindowState.disabled;
          _cancelCountdown();
          remainingSeconds.value = 0;
          if (betterPlayerController == null) {
            await _initializePlayer();
          }
          break;
        default:
          // Do not destabilize an in-progress valid session on a transient error.
          break;
      }
    } catch (e) {
      debugPrint('Viewing window revalidation failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Player
  // ---------------------------------------------------------------------------

  Future<void> _initializePlayer() async {
    if (lesson.value == null) return;

    isVideoLoading.value = true;
    hasVideoError.value = false;
    videoErrorMessage.value = '';
    _handlingVideoError = false;

    try {
      // Check if downloaded and file exists
      final downloadInfo = await _downloadService.getDownloadInfo(
        lessonId.value,
      );
      if (isClosed) return;

      String? videoSource;
      bool isLocal = false;

      if (downloadInfo != null && downloadInfo['download_status'] == 3) {
        final rawPath = downloadInfo['local_video_path'];
        if (rawPath != null) {
          final file = await _downloadService.resolveVideoFile(rawPath);
          if (await file.exists()) {
            videoSource = file.path;
            isLocal = true;
          }
        }
      }

      isOfflinePlayback.value = isLocal;

      if (!isLocal) {
        // Online playback is only permitted with an authorized, unexpired
        // viewing window and an unlocked stream.
        if (!_canStreamOnline()) {
          if (viewingWindowState.value == ViewingWindowState.expired) {
            _onViewingExpired();
          } else {
            _applyViewingError(
              ViewingWindowState.unknown,
              _viewingErrorMessageFor(viewingWindowState.value),
            );
          }
          return;
        }

        // The server may return an invalid HLS URL, so validate it before
        // handing it to ExoPlayer. Otherwise playback fails with a 404 and the
        // app appears to freeze.
        videoSource = await _resolveRemoteVideoSource();
        if (isClosed) return;
      }

      if (videoSource == null) {
        _showVideoError('تعذر تشغيل الفيديو حاليًا، حاول مرة أخرى لاحقًا');
        return;
      }

      BetterPlayerDataSource dataSource;
      if (isLocal) {
        final isLocalHls = videoSource.toLowerCase().endsWith('.m3u8');
        final localSource = isLocalHls
            ? await _createLocalHlsUrl(videoSource)
            : videoSource;
        if (isClosed) return;
        dataSource = BetterPlayerDataSource(
          isLocalHls
              ? BetterPlayerDataSourceType.network
              : BetterPlayerDataSourceType.file,
          localSource,
          videoFormat: isLocalHls
              ? BetterPlayerVideoFormat.hls
              : BetterPlayerVideoFormat.other,
          cacheConfiguration: const BetterPlayerCacheConfiguration(
            useCache: false,
          ),
        );
      } else {
        final isHls = _isHlsUrl(videoSource);
        dataSource = BetterPlayerDataSource(
          BetterPlayerDataSourceType.network,
          videoSource,
          useAsmsTracks: isHls,
          useAsmsAudioTracks: isHls,
          videoFormat: isHls
              ? BetterPlayerVideoFormat.hls
              : BetterPlayerVideoFormat.other,
        );
      }

      betterPlayerController = BetterPlayerController(
        BetterPlayerConfiguration(
          autoPlay: true,
          fit: BoxFit.contain,
          autoDetectFullscreenDeviceOrientation: true,
          autoDetectFullscreenAspectRatio: true,
          overlay: const VideoWatermarkOverlay(),
          eventListener: (event) {
            if (event.betterPlayerEventType ==
                BetterPlayerEventType.exception) {
              debugPrint(
                'Video playback error: ${event.parameters?['exception']}',
              );
              _handleVideoError();
            }
          },
          controlsConfiguration: BetterPlayerControlsConfiguration(
            enableSkips: false,
            enableFullscreen: true,
            enableQualities: true,
            controlBarColor: AppColors.surface.withValues(alpha: 0.8),
          ),
        ),
        betterPlayerDataSource: dataSource,
      );

      isVideoLoading.value = false;
    } catch (e) {
      debugPrint('Error initializing player: $e');
      _showVideoError('تعذر تشغيل الفيديو حاليًا، حاول مرة أخرى لاحقًا');
    }
  }

  /// Returns the first reachable remote video URL, or null when none works.
  ///
  /// `download_url` is never used for online playback.
  Future<String?> _resolveRemoteVideoSource() async {
    final candidates = <String>[
      if (lesson.value!.directHlsUrl != null) lesson.value!.directHlsUrl!,
      if (lesson.value!.videoUrl != null) lesson.value!.videoUrl!,
    ];

    for (final url in candidates) {
      // Embed/iframe pages can't be played directly by ExoPlayer.
      if (url.contains('/embed/') || url.contains('iframe.')) continue;
      if (await _isUrlReachable(url)) return url;
      if (isClosed) return null;
    }
    return null;
  }

  Future<bool> _isUrlReachable(String url) async {
    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 8);
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      // Read only the status; canceling avoids downloading the whole file
      // when the server ignores the Range header.
      final subscription = response.listen((_) {});
      await subscription.cancel();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  bool _isHlsUrl(String url) =>
      url.toLowerCase().contains('.m3u8');

  void _handleVideoError() {
    if (isClosed || _handlingVideoError) return;
    _handlingVideoError = true;
    _showVideoError(
      'تعذر تشغيل الفيديو حاليًا، تحقق من اتصالك بالإنترنت وحاول مرة أخرى',
    );

    // Dispose the failed player outside of its own event callback.
    Future.delayed(const Duration(milliseconds: 300), () {
      if (isClosed) return;
      final controller = betterPlayerController;
      betterPlayerController = null;
      try {
        controller?.dispose();
      } catch (_) {}
      _handlingVideoError = false;
    });
  }

  void _showVideoError(String message) {
    hasVideoError.value = true;
    videoErrorMessage.value = message;
    isVideoLoading.value = false;
  }

  Future<void> retryVideo() async {
    if (isClosed) return;
    final state = viewingWindowState.value;
    final controller = betterPlayerController;
    betterPlayerController = null;
    try {
      controller?.dispose();
    } catch (_) {}
    await _localHlsServer?.close(force: true);
    _localHlsServer = null;

    // Retry must fetch fresh lesson details (and fresh authorized URLs) for
    // expired/unknown/error viewing states instead of reusing stale URLs.
    if (state == ViewingWindowState.expired ||
        state == ViewingWindowState.unknown ||
        state == ViewingWindowState.error) {
      await fetchLessonDetails();
      return;
    }
    await _initializePlayer();
  }

  Future<void> startDownload() async {
    if (lesson.value == null) return;

    // Check internet connection first
    try {
      final result = await InternetAddress.lookup('google.com');
      if (result.isEmpty || result[0].rawAddress.isEmpty) {
        throw const SocketException('No internet');
      }
    } on SocketException catch (_) {
      LoggerService().error(
        'تأكد من اتصالك بالانترنت',
        title: 'خطأ في الاتصال',
      );
      return;
    }

    final taskId = await _downloadService.downloadLesson(lesson.value!);
    if (taskId != null) {
      currentTaskId = taskId;
      isDownloading.value = true;
      isPaused.value = false;
      LoggerService().info('بدأ تحميل الدرس في الخلفية', title: 'تحميل');
    }
  }

  Future<void> pauseDownload() async {
    await _downloadService.pauseDownload(lessonId.value);
    isDownloading.value = false;
    isPaused.value = true;
  }

  Future<void> markAsCompleted() async {
    if (lesson.value == null) return;

    try {
      final result = await _contentService.completeLesson(lessonId.value);
      if (result['ok'] == true) {
        // Update local lesson status without losing the new viewing-window
        // and download fields.
        lesson.value = lesson.value!.copyWith(isCompleted: true);
        LoggerService().success('تم تعليم الدرس كمكتمل', title: 'تم');

        // Notify SubjectDetailsController to refresh/update
        try {
          if (Get.isRegistered<SubjectDetailsController>()) {
            Get.find<SubjectDetailsController>().fetchSubjectDetails();
          }
        } catch (_) {}
      } else {
        LoggerService().error(result['detail'] ?? 'فشل العملية', title: 'خطأ');
      }
    } catch (e) {
      LoggerService().error('حدث خطأ ما', title: 'خطأ');
    }
  }

  // _monitorProgress removed as we use streams now

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _downloadProgressSubscription?.cancel();
    _cancelCountdown();
    _viewingDialogOpen = false;
    final controller = betterPlayerController;
    betterPlayerController = null;
    try {
      controller?.dispose();
    } catch (_) {}
    _localHlsServer?.close(force: true);
    super.onClose();
  }

  Future<String> _createLocalHlsUrl(String playlistPath) async {
    final playlistFile = await _downloadService.resolveVideoFile(playlistPath);
    if (!await playlistFile.exists()) {
      throw Exception('playlist_not_found');
    }

    await _localHlsServer?.close(force: true);
    final baseDirectory = playlistFile.parent.path;

    // Explicitly bind to 127.0.0.1 for consistency
    _localHlsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

    _localHlsServer!.listen((request) async {
      final response = request.response;

      // Add CORS headers
      response.headers.add('Access-Control-Allow-Origin', '*');
      response.headers.add('Access-Control-Allow-Methods', 'GET, OPTIONS');
      response.headers.add(
        'Access-Control-Allow-Headers',
        'Origin, X-Requested-With, Content-Type, Accept',
      );

      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.ok;
        await response.close();
        return;
      }

      final relative = request.uri.path.startsWith('/')
          ? request.uri.path.substring(1)
          : request.uri.path;

      if (relative.contains('..')) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }

      final targetPath = '$baseDirectory/${Uri.decodeComponent(relative)}';
      final targetFile = File(targetPath);

      if (!await targetFile.exists()) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      if (targetPath.toLowerCase().endsWith('.m3u8')) {
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
      } else if (targetPath.toLowerCase().endsWith('.ts')) {
        response.headers.contentType = ContentType('video', 'mp2t');
      } else if (targetPath.toLowerCase().endsWith('.key')) {
        response.headers.contentType = ContentType(
          'application',
          'octet-stream',
        );
      }

      await response.addStream(targetFile.openRead());
      await response.close();
    });

    final fileName = playlistFile.uri.pathSegments.last;
    return 'http://127.0.0.1:${_localHlsServer!.port}/$fileName';
  }
}
