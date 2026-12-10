import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_policy.dart';

class AdHelper with WidgetsBindingObserver {
  final _policy = AdPolicy();
  final banner = ValueNotifier<BannerAd?>(null);
  final privacyRequired = ValueNotifier<bool>(false);

  final _sessionStart = DateTime.now();
  DateTime? _appOpenLoadedAt;
  AppOpenAd? _appOpen;
  InterstitialAd? _interstitial;
  bool _loadingOpen = false;
  bool _loadingInterstitial = false;
  bool _loadingBanner = false;
  int _generation = 0;
  bool _disposed = false;
  bool _allowed = false;
  bool _privacyBusy = true;
  bool _initialized = false;
  Ad? _presenting;
  final coveringReturn = ValueNotifier<bool>(false);
  Timer? _retry;

  bool get _active =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool _current(int generation) =>
      !_disposed && _allowed && generation == _generation;

  String get _openId => kReleaseMode
      ? 'ca-app-pub-8204427937072562/${Platform.isIOS ? '9158760593' : '1450563480'}'
      : 'ca-app-pub-3940256099942544/${Platform.isIOS ? '5575463023' : '9257395921'}';
  String get _interstitialId => kReleaseMode
      ? 'ca-app-pub-8204427937072562/${Platform.isIOS ? '2572073462' : '5411087278'}'
      : 'ca-app-pub-3940256099942544/${Platform.isIOS ? '4411468910' : '1033173712'}';
  String get _bannerId => kReleaseMode
      ? 'ca-app-pub-8204427937072562/${Platform.isIOS ? '1471842262' : '4289577292'}'
      : 'ca-app-pub-3940256099942544/${Platform.isIOS ? '2934735716' : '6300978111'}';

  Future<void> start() async {
    if (_disposed) return;
    WidgetsBinding.instance.addObserver(this);
    try {
      final refreshed = Completer<bool>();
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () => refreshed.complete(true),
        (_) => refreshed.complete(false),
      );
      if (await refreshed.future && !_disposed) {
        await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
      }
      if (!_disposed) await _applyConsent();
    } catch (error) {
      debugPrint('Ad setup unavailable: $error');
    } finally {
      _privacyBusy = false;
      _policy.clearReturn();
    }
  }

  Future<void> showPrivacyOptions() async {
    if (_disposed || _privacyBusy || _presenting != null) return;
    _privacyBusy = true;
    _resetInventory();
    try {
      await ConsentForm.showPrivacyOptionsForm((_) {});
      if (!_disposed) await _applyConsent();
    } catch (error) {
      debugPrint('Privacy options unavailable: $error');
    } finally {
      _privacyBusy = false;
      _policy.clearReturn();
    }
  }

  Future<void> _applyConsent() async {
    final consent = ConsentInformation.instance;
    final options = await consent.getPrivacyOptionsRequirementStatus();
    final allowed = await consent.canRequestAds();
    if (_disposed) return;
    privacyRequired.value = options == PrivacyOptionsRequirementStatus.required;
    if (!allowed) return;
    if (!_initialized) {
      await MobileAds.instance.initialize();
      _initialized = true;
    }
    if (_disposed) return;
    _allowed = true;
    _preload();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed || _privacyBusy || !_allowed) return;
    final now = DateTime.now();
    if (state == AppLifecycleState.paused) {
      _policy.background(now);
    } else if (state == AppLifecycleState.resumed) {
      final returning = _policy.consumeReturn(now);
      final loaded = _appOpenLoadedAt;
      if (_appOpen != null &&
          (loaded == null || !_policy.isFresh(loaded, now))) {
        _appOpen!.dispose();
        _appOpen = null;
      }
      if (returning) _showOpen(now);
      _preload();
    }
  }

  void _retryLater() {
    if (_disposed || _retry?.isActive == true) return;
    _retry = Timer(const Duration(minutes: 1), _preload);
  }

  void _preload() {
    if (_disposed || !_allowed || !_active) return;
    final generation = _generation;
    if (_appOpen == null && !_loadingOpen) {
      _loadingOpen = true;
      AppOpenAd.load(
        adUnitId: _openId,
        request: const AdRequest(),
        adLoadCallback: AppOpenAdLoadCallback(
          onAdLoaded: (ad) {
            if (!_current(generation)) {
              ad.dispose();
              return;
            }
            _loadingOpen = false;
            _appOpen = ad;
            _appOpenLoadedAt = DateTime.now();
          },
          onAdFailedToLoad: (_) {
            if (!_current(generation)) return;
            _loadingOpen = false;
            _retryLater();
          },
        ),
      );
    }
    if (_interstitial == null && !_loadingInterstitial) {
      _loadingInterstitial = true;
      InterstitialAd.load(
        adUnitId: _interstitialId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (ad) {
            if (!_current(generation)) {
              ad.dispose();
              return;
            }
            _loadingInterstitial = false;
            _interstitial = ad;
          },
          onAdFailedToLoad: (_) {
            if (!_current(generation)) return;
            _loadingInterstitial = false;
            _retryLater();
          },
        ),
      );
    }
    if (banner.value == null && !_loadingBanner) {
      _loadingBanner = true;
      BannerAd(
        adUnitId: _bannerId,
        size: AdSize.banner,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (ad) {
            if (!_current(generation)) {
              ad.dispose();
              return;
            }
            _loadingBanner = false;
            banner.value = ad as BannerAd;
          },
          onAdFailedToLoad: (ad, _) {
            ad.dispose();
            if (!_current(generation)) return;
            _loadingBanner = false;
            _retryLater();
          },
        ),
      ).load();
    }
  }

  void _showOpen(DateTime now) {
    final ad = _appOpen;
    if (ad == null || !_policy.reserve(now)) return;
    _appOpen = null;
    _presenting = ad;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (_) => _finished(ad, true),
      onAdFailedToShowFullScreenContent: (_, __) => _finished(ad, false),
    );
    coveringReturn.value = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !_active) {
        _finished(ad, false);
      } else {
        ad.show().catchError((Object _) => _finished(ad, false));
      }
    });
  }

  /// Only called on leaving the conversion guide after a real navigation.
  void finishedGuide() {
    final now = DateTime.now();
    final ad = _interstitial;
    if (_disposed ||
        !_active ||
        _privacyBusy ||
        !_allowed ||
        ad == null ||
        now.difference(_sessionStart) < const Duration(seconds: 70) ||
        !_policy.reserve(now)) {
      return;
    }
    _interstitial = null;
    _presenting = ad;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (_) => _finished(ad, true),
      onAdFailedToShowFullScreenContent: (_, __) => _finished(ad, false),
    );
    ad.show().catchError((Object _) => _finished(ad, false));
  }

  void _finished(Ad ad, bool shown) {
    if (!identical(_presenting, ad)) return;
    _presenting = null;
    if (!_disposed) coveringReturn.value = false;
    ad.dispose();
    _policy.finish(DateTime.now(), shown: shown);
    _preload();
  }

  void _resetInventory() {
    _generation++;
    _allowed = false;
    _retry?.cancel();
    _appOpen?.dispose();
    _appOpen = null;
    _interstitial?.dispose();
    _interstitial = null;
    final previous = banner.value;
    banner.value = null;
    previous?.dispose();
    _loadingOpen = _loadingInterstitial = _loadingBanner = false;
    _policy.clearReturn();
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _resetInventory();
    privacyRequired.dispose();
    banner.dispose();
    coveringReturn.dispose();
  }
}
