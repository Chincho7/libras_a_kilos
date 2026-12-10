import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:libras_a_kilogramos/main.dart';
import 'package:libras_a_kilogramos/services/ad_policy.dart';

class OfflineConsent extends Fake implements ConsentInformation {
  @override
  void requestConsentInfoUpdate(
    ConsentRequestParameters params,
    OnConsentInfoUpdateSuccessListener success,
    OnConsentInfoUpdateFailureListener failure,
  ) {
    failure(FormError(errorCode: 2, message: 'Offline'));
  }

  @override
  Future<PrivacyOptionsRequirementStatus>
  getPrivacyOptionsRequirementStatus() async =>
      PrivacyOptionsRequirementStatus.notRequired;
  @override
  Future<bool> canRequestAds() async => false;
}

void main() {
  test('only a qualifying return creates a single opportunity', () {
    final policy = AdPolicy();
    final start = DateTime.utc(2026);
    expect(policy.consumeReturn(start), isFalse);
    policy.background(start);
    expect(
      policy.consumeReturn(start.add(const Duration(seconds: 5))),
      isFalse,
    );
    policy.background(start);
    expect(
      policy.consumeReturn(start.add(const Duration(seconds: 30))),
      isTrue,
    );
    expect(
      policy.consumeReturn(start.add(const Duration(seconds: 31))),
      isFalse,
    );
  });

  test(
    'a full-screen ad locks both placements and dismissal starts cooldown',
    () {
      final policy = AdPolicy();
      final start = DateTime.utc(2026);
      expect(policy.reserve(start), isTrue);
      expect(policy.reserve(start), isFalse);
      policy.background(start);
      final end = start.add(const Duration(minutes: 1));
      expect(policy.consumeReturn(end), isFalse);
      policy.finish(end, shown: true);
      expect(policy.reserve(end.add(const Duration(seconds: 119))), isFalse);
      expect(policy.reserve(end.add(AdPolicy.minInterval)), isTrue);
    },
  );

  test(
    'expired app-open creatives are discarded; failed shows free the lock',
    () {
      final policy = AdPolicy();
      final start = DateTime.utc(2026);
      expect(
        policy.isFresh(start, start.add(const Duration(hours: 3))),
        isTrue,
      );
      expect(
        policy.isFresh(start, start.add(const Duration(hours: 4))),
        isFalse,
      );
      expect(policy.reserve(start), isTrue);
      policy.finish(start, shown: false);
      expect(policy.reserve(start), isTrue);
    },
  );

  testWidgets('offline consent never blocks Spanish converter or guide', (
    t,
  ) async {
    final original = ConsentInformation.instance;
    ConsentInformation.instance = OfflineConsent();
    addTearDown(() => ConsentInformation.instance = original);
    t.view.physicalSize = const Size(430, 932);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const MyApp());
    await t.pumpAndSettle();
    await t.tap(find.text('2'));
    await t.pump();
    expect(
      t
          .widgetList<CupertinoTextField>(find.byType(CupertinoTextField))
          .map((field) => field.controller!.text),
      contains('0.907'),
    );
    await t.tap(find.byIcon(CupertinoIcons.info_circle));
    await t.pumpAndSettle();
    expect(find.text('Guía de Conversión'), findsOneWidget);
    Navigator.of(t.element(find.text('Guía de Conversión'))).pop();
    await t.pumpAndSettle();
    await t.tap(find.text('Borrar'));
    await t.pump();
    expect(
      t
          .widgetList<CupertinoTextField>(find.byType(CupertinoTextField))
          .every((field) => field.controller!.text.isEmpty),
      isTrue,
    );
  });
}
