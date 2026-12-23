import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../../features/settings/presentation/providers/ad_provider.dart';
import '../config/app_config.dart';
import '../services/ad_service.dart';
import '../theme/app_colors.dart';

class AdBannerWidget extends ConsumerStatefulWidget {
  final bool isTopBanner;

  const AdBannerWidget({
    super.key,
    required this.isTopBanner,
  });

  @override
  ConsumerState<AdBannerWidget> createState() => _AdBannerWidgetState();
}

class _AdBannerWidgetState extends ConsumerState<AdBannerWidget> {
  BannerAd? _bannerAd;
  bool _isAdLoaded = false;
  int _retryAttempts = 0;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bannerAd == null) {
      _loadBannerAd();
    }
  }

  void _loadBannerAd() {
    if (!mounted || !AppConfig.enableAds) return;

    final adUnitId = Theme.of(context).platform == TargetPlatform.iOS
        ? AdService.iosBannerId
        : AdService.androidBannerId;
    if (!kDebugMode && !AdService.isValidUnitId(adUnitId)) return;

    _bannerAd?.dispose();
    _bannerAd = BannerAd(
      adUnitId: adUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          debugPrint('[AdBanner] LOADED id=$adUnitId');
          _retryAttempts = 0;
          if (!mounted) return;
          setState(() {
            _isAdLoaded = true;
          });
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('[AdBanner] FAILED code=${error.code} msg=${error.message}');
          ad.dispose();
          _bannerAd = null;
          if (!mounted) return;
          setState(() {
            _isAdLoaded = false;
          });
          if (_retryAttempts < 4) {
            final delaySec = 3 * (1 << _retryAttempts);
            _retryAttempts++;
            _retryTimer?.cancel();
            _retryTimer = Timer(Duration(seconds: delaySec), _loadBannerAd);
          }
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _bannerAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AppConfig.enableAds) {
      return const SizedBox.shrink();
    }

    final adState = ref.watch(adProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: AdService().streakAdFreeNotifier,
      builder: (context, streakAdFree, _) {
        if (adState.isAdFreePurchased ||
            streakAdFree ||
            !_isAdLoaded ||
            _bannerAd == null) {
          debugPrint('[AdBanner] HIDDEN adFree=${adState.isAdFreePurchased} streak=$streakAdFree loaded=$_isAdLoaded');
          return const SizedBox.shrink();
        }
        return Container(
          width: _bannerAd!.size.width.toDouble(),
          height: _bannerAd!.size.height.toDouble(),
          alignment: Alignment.center,
          child: AdWidget(ad: _bannerAd!),
        );
      },
    );
  }
}
