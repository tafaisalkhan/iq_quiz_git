import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AdService {
  static final AdService _instance = AdService._internal();
  factory AdService() => _instance;
  AdService._internal();

  static String get androidBannerId => kDebugMode
      ? 'ca-app-pub-3940256099942544/6300978111'
      : const String.fromEnvironment(
          'ADMOB_BANNER_ID',
          defaultValue: 'ca-app-pub-3940256099942544/6300978111',
        );
  static const String iosBannerId = 'ca-app-pub-3940256099942544/2934735716';

  static String get androidInterstitialId => kDebugMode
      ? 'ca-app-pub-3940256099942544/1033173712'
      : const String.fromEnvironment(
          'ADMOB_INTERSTITIAL_ID',
          defaultValue: 'ca-app-pub-3940256099942544/1033173712',
        );
  static const String iosInterstitialId =
      'ca-app-pub-3940256099942544/4411468910';

  static String get androidRewardedId => kDebugMode
      ? 'ca-app-pub-3940256099942544/5224354917'
      : const String.fromEnvironment(
          'ADMOB_REWARDED_ID',
          defaultValue: 'ca-app-pub-3940256099942544/5224354917',
        );
  static const String iosRewardedId = 'ca-app-pub-3940256099942544/1712485313';

  static const int streakRewardDays = 4;
  static const int _minInterstitialCooldownSec = 120;
  static const int _sessionWarmupSec = 60;
  static const int _postRewardedCooldownSec = 90;
  static const int _maxInterstitialsPerHour = 10;
  static const int _maxBackoffAttempts = 6;

  static const _prefStreakDays = 'open_streak_days';
  static const _prefLastOpenDate = 'last_open_date';
  static const _prefAdFreeUntilUnix = 'ad_free_until_unix';
  static const _prefLastInterstitialUnix = 'ads_last_interstitial_unix';
  static const _prefLastRewardedUnix = 'ads_last_rewarded_unix';
  static const _prefHourlyTimestamps = 'ads_hourly_interstitial_timestamps';

  final ValueNotifier<bool> streakAdFreeNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> privacyOptionsRequiredNotifier =
      ValueNotifier<bool>(false);

  final int _sessionStartUnix = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  bool _isInitialized = false;
  InterstitialAd? _interstitialAd;
  bool _isLoadingInterstitial = false;
  int _interstitialBackoff = 0;
  Timer? _interstitialRetryTimer;
  int _navigationCount = 0;
  int _adFreeUntilUnix = 0;
  bool _sessionAdFree = false;
  int _lastInterstitialUnix = 0;
  int _lastRewardedUnix = 0;
  List<int> _hourlyInterstitialTimestamps = <int>[];
  SharedPreferences? _prefs;

  static int _nowUnix() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static String _dateKey(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  static bool isValidUnitId(String id) {
    final trimmed = id.trim();
    if (!RegExp(r'^ca-app-pub-\d+/\d+$').hasMatch(trimmed)) return false;
    if (kReleaseMode && trimmed.contains('3940256099942544')) return false;
    return true;
  }

  bool get isStreakAdFreeActive =>
      _sessionAdFree || _adFreeUntilUnix > _nowUnix();

  String get _interstitialId => defaultTargetPlatform == TargetPlatform.iOS
      ? iosInterstitialId
      : androidInterstitialId;

  Future<void> initialize() async {
    if (_isInitialized) return;
    _isInitialized = true;
    try {
      _prefs = await SharedPreferences.getInstance();
      _adFreeUntilUnix = _prefs?.getInt(_prefAdFreeUntilUnix) ?? 0;
      _lastInterstitialUnix = _prefs?.getInt(_prefLastInterstitialUnix) ?? 0;
      _lastRewardedUnix = _prefs?.getInt(_prefLastRewardedUnix) ?? 0;
      final rawTimes =
          _prefs?.getStringList(_prefHourlyTimestamps) ?? const <String>[];
      final cutoff = _nowUnix() - 3600;
      _hourlyInterstitialTimestamps = rawTimes
          .map((e) => int.tryParse(e) ?? 0)
          .where((ts) => ts >= cutoff)
          .toList();

      await recordAppOpenStreak();
      if (!kIsWeb) {
        _requestUmpAndStart();
      }
    } catch (_) {}
  }

  Future<void> recordAppOpenStreak() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    final today = _dateKey(DateTime.now());
    final lastOpen = prefs.getString(_prefLastOpenDate) ?? '';
    var streak = prefs.getInt(_prefStreakDays) ?? 0;
    if (lastOpen != today) {
      final yesterday =
          _dateKey(DateTime.now().subtract(const Duration(days: 1)));
      streak = (lastOpen == yesterday) ? streak + 1 : 1;
      if (streak >= streakRewardDays) {
        _sessionAdFree = true;
        streak = 0;
      }
      await prefs.setString(_prefLastOpenDate, today);
      await prefs.setInt(_prefStreakDays, streak);
    }
    streakAdFreeNotifier.value = isStreakAdFreeActive;
  }

  void _requestUmpAndStart() {
    final params = ConsentRequestParameters();
    ConsentInformation.instance.requestConsentInfoUpdate(
      params,
      () async {
        await _syncPrivacyOptions();
        ConsentForm.loadAndShowConsentFormIfRequired((_) async {
          await _syncPrivacyOptions();
          if (await ConsentInformation.instance.canRequestAds()) {
            await MobileAds.instance.initialize();
            preloadInterstitial();
          }
        });
      },
      (_) async {
        await _syncPrivacyOptions();
        if (kDebugMode || await ConsentInformation.instance.canRequestAds()) {
          await MobileAds.instance.initialize();
          preloadInterstitial();
        }
      },
    );
  }

  Future<void> _syncPrivacyOptions() async {
    try {
      final status =
          await ConsentInformation.instance.getPrivacyOptionsRequirementStatus();
      privacyOptionsRequiredNotifier.value =
          status == PrivacyOptionsRequirementStatus.required;
    } catch (_) {}
  }

  void showPrivacyOptionsForm() {
    if (kIsWeb) return;
    ConsentForm.showPrivacyOptionsForm((_) {
      unawaited(_syncPrivacyOptions());
    });
  }

  void _scheduleInterstitialRetry() {
    if (_interstitialBackoff >= _maxBackoffAttempts || isStreakAdFreeActive) {
      return;
    }
    _interstitialBackoff++;
    final exp = min(_interstitialBackoff - 1, 5);
    final delaySec = min(64, 1 << (exp + 1));
    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = Timer(Duration(seconds: delaySec), () {
      preloadInterstitial();
    });
  }

  void preloadInterstitial() {
    if (!_isInitialized ||
        _isLoadingInterstitial ||
        _interstitialAd != null ||
        isStreakAdFreeActive) {
      return;
    }
    if (!isValidUnitId(_interstitialId)) return;
    _isLoadingInterstitial = true;
    InterstitialAd.load(
      adUnitId: _interstitialId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _isLoadingInterstitial = false;
          _interstitialBackoff = 0;
          if (isStreakAdFreeActive) {
            ad.dispose();
          } else {
            _interstitialAd = ad;
          }
        },
        onAdFailedToLoad: (_) {
          _isLoadingInterstitial = false;
          _scheduleInterstitialRetry();
        },
      ),
    );
  }

  Future<void> _savePacing() async {
    await _prefs?.setInt(_prefLastInterstitialUnix, _lastInterstitialUnix);
    await _prefs?.setInt(_prefLastRewardedUnix, _lastRewardedUnix);
    await _prefs?.setStringList(
      _prefHourlyTimestamps,
      _hourlyInterstitialTimestamps.map((e) => e.toString()).toList(),
    );
  }

  /// Enforces 3-navigation cadence, 120s cooldown, max 10/hr, 60s warmup, 90s post-rewarded.
  void showInterstitialAd(BuildContext context, VoidCallback onAdClosed) {
    if (isStreakAdFreeActive) {
      onAdClosed();
      return;
    }
    _navigationCount++;
    final now = _nowUnix();
    final cutoff = now - 3600;
    _hourlyInterstitialTimestamps =
        _hourlyInterstitialTimestamps.where((ts) => ts >= cutoff).toList();

    final warmingUp = (now - _sessionStartUnix) < _sessionWarmupSec;
    final coolingDown = _lastInterstitialUnix > 0 &&
        (now - _lastInterstitialUnix) < _minInterstitialCooldownSec;
    final postRewarded = _lastRewardedUnix > 0 &&
        (now - _lastRewardedUnix) < _postRewardedCooldownSec;

    final ad = _interstitialAd;
    if (_navigationCount % 3 != 0 ||
        ad == null ||
        warmingUp ||
        coolingDown ||
        postRewarded ||
        _hourlyInterstitialTimestamps.length >= _maxInterstitialsPerHour) {
      preloadInterstitial();
      onAdClosed();
      return;
    }

    _interstitialAd = null;
    _lastInterstitialUnix = now;
    _hourlyInterstitialTimestamps.add(now);
    unawaited(_savePacing());

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        preloadInterstitial();
        onAdClosed();
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        _scheduleInterstitialRetry();
        onAdClosed();
      },
    );
    try {
      ad.show();
    } catch (_) {
      ad.dispose();
      _scheduleInterstitialRetry();
      onAdClosed();
    }
  }

  /// Strictly grants rewards ONLY when onUserEarnedReward fires (never on error/timeout).
  void showRewardedAd(
    BuildContext context,
    Function(int rewardAmount) onRewardEarned,
  ) {
    initialize();
    final adUnitId = Theme.of(context).platform == TargetPlatform.iOS
        ? iosRewardedId
        : androidRewardedId;
    if (!isValidUnitId(adUnitId)) return;

    try {
      RewardedAd.load(
        adUnitId: adUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdDismissedFullScreenContent: (ad) {
                ad.dispose();
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
              },
            );
            ad.show(
              onUserEarnedReward: (adWithoutView, reward) {
                _lastRewardedUnix = _nowUnix();
                unawaited(_savePacing());
                onRewardEarned(1);
              },
            );
          },
          onAdFailedToLoad: (error) {
            debugPrint('RewardedAd failed to load: ${error.message}');
          },
        ),
      );
    } catch (e) {
      debugPrint('RewardedAd error: $e');
    }
  }

  /// Grants ad-free for the current session via rewarded video (100% opt-in).
  Future<void> grant24HoursAdFree() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    final now = _nowUnix();
    _sessionAdFree = true;
    _lastRewardedUnix = now;
    _interstitialAd?.dispose();
    _interstitialAd = null;
    streakAdFreeNotifier.value = true;
    await prefs.setInt(_prefLastRewardedUnix, _lastRewardedUnix);
  }

  void showRewardedAdFor24hAdFree(BuildContext context) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    showRewardedAd(context, (_) async {
      await grant24HoursAdFree();
      messenger?.showSnackBar(
        const SnackBar(content: Text('Ad-free unlocked for this session!')),
      );
    });
  }
}
