import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/ad_banner_widget.dart';
import '../../../../core/services/iap_service.dart';
import '../../../../core/services/ad_service.dart';
import '../../../../core/config/app_config.dart';
import '../../../settings/presentation/providers/ad_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/quiz_schedule_provider.dart';
import '../../../settings/presentation/screens/settings_screen.dart';
import 'dashboard_screen.dart';
import 'daily_quiz_screen.dart';
import 'quiz_schedule_screen.dart';
import 'result_screen.dart';

class MainShell extends ConsumerStatefulWidget {
  final VoidCallback onToggleTheme;
  final bool isDarkMode;

  const MainShell({
    super.key,
    required this.onToggleTheme,
    required this.isDarkMode,
  });

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  late List<Widget> _screens;
  int _tabChangesSinceAd = 0;
  bool _resultUnlockedThisSession = false;

  @override
  void initState() {
    super.initState();
    IapService().initialize(ref);
    _screens = [
      DashboardScreen(
        onToggleTheme: widget.onToggleTheme,
        isDarkMode: widget.isDarkMode,
      ),
      const DailyQuizScreen(),
      QuizScheduleScreen(
        onToggleTheme: widget.onToggleTheme,
        isDarkMode: widget.isDarkMode,
      ),
      ResultScreen(
        onToggleTheme: widget.onToggleTheme,
        isDarkMode: widget.isDarkMode,
      ),
      SettingsScreen(
        onToggleTheme: widget.onToggleTheme,
        isDarkMode: widget.isDarkMode,
      ),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ref.read(quizScheduleProvider.notifier).startScheduleChecker(context);
  }

  @override
  void dispose() {
    IapService().dispose();
    super.dispose();
  }

  void _selectDestination(int index) {
    if (index == ref.read(navigationProvider)) return;
    final adsAllowed = AppConfig.enableAds && !ref.read(adProvider).isAdFreePurchased;
    // Result tab (index 3): disabled when no results exist; rewarded ad only once per session
    if (index == 3) {
      final hasResults = ref.read(quizScheduleProvider).results.isNotEmpty;
      if (!hasResults) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(content: Text('No results yet. Complete a quiz first.')),
          );
        return;
      }
      if (adsAllowed && !_resultUnlockedThisSession) {
        AdService().showRewardedAd(context, (_) {
          if (mounted) {
            _resultUnlockedThisSession = true;
            ref.read(navigationProvider.notifier).setIndex(index);
          }
        });
        return;
      }
    }
    ref.read(navigationProvider.notifier).setIndex(index);
    if (!adsAllowed) return;
    _tabChangesSinceAd++;
    if (_tabChangesSinceAd >= 3) {
      _tabChangesSinceAd = 0;
      AdService().showInterstitialAd(context, () {});
    }
  }

  @override
  void didUpdateWidget(covariant MainShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDarkMode != widget.isDarkMode) {
      setState(() {
        _screens = [
          DashboardScreen(
            onToggleTheme: widget.onToggleTheme,
            isDarkMode: widget.isDarkMode,
          ),
          const DailyQuizScreen(),
          QuizScheduleScreen(
            onToggleTheme: widget.onToggleTheme,
            isDarkMode: widget.isDarkMode,
          ),
          ResultScreen(
            onToggleTheme: widget.onToggleTheme,
            isDarkMode: widget.isDarkMode,
          ),
          SettingsScreen(
            onToggleTheme: widget.onToggleTheme,
            isDarkMode: widget.isDarkMode,
          ),
        ];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(navigationProvider);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: IndexedStack(index: currentIndex, children: _screens),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NavigationBarTheme(
              data: NavigationBarThemeData(
                height: 54,
                indicatorColor: AppColors.primary.withOpacity(0.12),
                labelTextStyle: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    );
                  }
                  return GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey,
                  );
                }),
              ),
              child: NavigationBar(
                selectedIndex: currentIndex,
                height: 54,
                onDestinationSelected: _selectDestination,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.home_outlined, size: 20),
                    selectedIcon: Icon(
                      Icons.home,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    label: 'Home',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.today_outlined, size: 20),
                    selectedIcon: Icon(
                      Icons.today_rounded,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    label: 'Daily',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.quiz_outlined, size: 20),
                    selectedIcon: Icon(
                      Icons.quiz,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    label: 'Quiz',
                  ),
                  NavigationDestination(
                    icon: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Icon(Icons.insights_outlined, size: 20),
                        if (AppConfig.enableAds &&
                            !ref.watch(adProvider).isAdFreePurchased &&
                            ref.watch(quizScheduleProvider).results.isNotEmpty &&
                            !_resultUnlockedThisSession)
                          const Positioned(
                            right: -6,
                            top: -4,
                            child: Icon(
                              Icons.play_circle_filled,
                              color: AppColors.warning,
                              size: 12,
                            ),
                          ),
                      ],
                    ),
                    selectedIcon: Icon(
                      Icons.insights,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    label: 'Result',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined, size: 20),
                    selectedIcon: Icon(
                      Icons.settings,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    label: 'Settings',
                  ),
                ],
              ),
            ),
            const AdBannerWidget(isTopBanner: false),
          ],
        ),
      ),
    );
  }
}
