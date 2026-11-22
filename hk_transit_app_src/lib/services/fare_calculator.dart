import 'dart:math';
import '../models/transit_models.dart';
import 'bbi_rule_engine.dart';

class BbiResult {
  final double originalFare;
  final double discountedFare;
  final String? description;
  final BbiStackingProvider provider;
  final bool adultOnly;

  const BbiResult({
    required this.originalFare,
    required this.discountedFare,
    this.description,
    this.provider = BbiStackingProvider.kmbLwb,
    this.adultOnly = false,
  });
}

class FareCalculator {
  static double _round1(double v) => double.parse(v.toStringAsFixed(1));

  /// Calculates individual leg fare for the selected passenger type
  static double legFareForPassenger(RouteLeg leg, PassengerType type) {
    if (leg.mode == TransportMode.walk || leg.adultFare <= 0) return 0.0;
    if (leg.mode == TransportMode.redVan) {
      // Red minibus has no official $2/child/student concession
      return _round1(leg.adultFare);
    }
    if (leg.mode == TransportMode.mtr && leg.exactMtrFare != null) {
      return _round1(leg.exactMtrFare!.forPassenger(type));
    }
    return _adjustNonMtrFare(
      leg.adultFare,
      type,
      isAirportExpress: leg.mtrLine == 'AEL',
    );
  }

  /// Calculates full route passenger fare (for section-fare comparison label)
  static double legFullFareForPassenger(RouteLeg leg, PassengerType type) {
    if (leg.mode == TransportMode.walk || leg.fullAdultFare <= 0) return 0.0;
    if (leg.mode == TransportMode.mtr || leg.mode == TransportMode.redVan) {
      return legFareForPassenger(leg, type);
    }
    return _adjustNonMtrFare(
      leg.fullAdultFare,
      type,
      isAirportExpress: false,
    );
  }

  static double _adjustNonMtrFare(
    double adultFare,
    PassengerType type, {
    required bool isAirportExpress,
  }) {
    if (adultFare <= 0) return 0.0;
    switch (type) {
      case PassengerType.adult:
        return _round1(adultFare);
      case PassengerType.elderly:
        if (isAirportExpress) return _round1(adultFare * 0.5);
        // Official April 3, 2026 HK 「兩蚊兩折」 scheme
        return BbiRuleEngine.applyTwoDollarTwentyPct(adultFare);
      case PassengerType.child:
        return _round1(adultFare * 0.5);
      case PassengerType.student:
        // Hong Kong buses & GMB charge adult fare for students
        return _round1(adultFare);
    }
  }

  /// Calculates accurate total fare for a RouteOption according to passenger type,
  /// applying the official April 3, 2026 「兩蚊兩折」 stacking order:
  /// - KMB/LWB BBI: deduct BBI first, then apply 「兩蚊兩折」
  /// - MTR BBI: apply 「兩蚊兩折」 first, then deduct MTR BBI (skipped if adult-only)
  static double calculateOptionFare(
    RouteOption opt,
    PassengerType type, {
    bool applyDiscount = true,
  }) {
    if (type == PassengerType.adult) {
      return applyDiscount ? opt.discountedAdultFare : opt.originalAdultFare;
    }

    final transit = opt.legs.where((l) => l.mode != TransportMode.walk).toList();
    double sum = 0.0;
    for (final leg in transit) {
      sum += legFareForPassenger(leg, type);
    }

    if (applyDiscount && opt.discountedAdultFare < opt.originalAdultFare - 0.05) {
      final adultDiscount = _round1(opt.originalAdultFare - opt.discountedAdultFare);
      final desc = opt.discountDescription ?? '';
      final isAdultOnly = desc.contains('成人八達通');
      final isMtrProvider = desc.contains('港鐵') && !desc.contains('城門隧道');

      if (isAdultOnly) {
        return _round1(sum);
      }

      if (type == PassengerType.child) {
        if (transit.length >= 2) {
          final eval = BbiRuleEngine.instance.evaluate(
            legs: opt.legs,
            paymentMethod: PaymentMethod.octopus,
          );
          if (eval.hasDiscount && eval.exactChildLeg2Amount != null) {
            final childLeg1 = legFareForPassenger(transit[0], type);
            final extraLegs = transit.length > 2
                ? transit
                    .skip(2)
                    .fold<double>(0.0, (s, l) => s + legFareForPassenger(l, type))
                : 0.0;
            sum = max(0.0, childLeg1 + eval.exactChildLeg2Amount! + extraLegs);
          } else {
            final childLeg2 = legFareForPassenger(transit[1], type);
            final childDisc = min(childLeg2, adultDiscount * 0.5);
            sum = max(0.0, sum - childDisc);
          }
        } else {
          sum = max(0.0, sum - adultDiscount * 0.5);
        }
      } else if (type == PassengerType.elderly) {
        if (transit.length >= 2) {
          final leg1Elderly = legFareForPassenger(transit[0], type);
          final leg2Adult = transit[1].adultFare;
          final leg2Payable = BbiRuleEngine.calculateLeg2Payable(
            leg1Paid: transit[0].adultFare,
            leg2BaseFare: leg2Adult,
            discountMode: BbiDiscountMode.fixedDiscount,
            discountValue: adultDiscount,
            isJoyYouOrDisabled: true,
            provider: isMtrProvider
                ? BbiStackingProvider.mtr
                : BbiStackingProvider.kmbLwb,
          );
          final extraLegs = transit.length > 2
              ? transit
                  .skip(2)
                  .fold<double>(0.0, (s, l) => s + legFareForPassenger(l, type))
              : 0.0;
          sum = leg1Elderly + leg2Payable + extraLegs;
        }
      } else if (type == PassengerType.student) {
        sum = max(0.0, sum - adultDiscount);
      }
    }

    return _round1(sum);
  }

  static String _legFareLabel(RouteLeg l) {
    if (l.mode == TransportMode.mtr) {
      return l.mtrLine == 'AEL' ? '機場快綫' : '港鐵';
    }
    if (l.mode == TransportMode.redVan) {
      return l.routeDisplay;
    }
    return '${l.mode.label} ${l.routeNo}';
  }

  /// Human-readable per-leg fare breakdown minus any transfer discount (no "= total" equation),
  /// e.g. "港鐵 $17.1 · 城巴 6 $4.8" or "九巴 48X $9.3 · 九巴 46X $9.3（轉乘優惠 -$9.3）"
  static String buildFareFormula(RouteOption opt, PassengerType type) {
    final paidLegs = opt.legs
        .where((l) => l.mode != TransportMode.walk && legFareForPassenger(l, type) > 0)
        .toList();
    if (paidLegs.isEmpty) return '免費';

    final origTotal = calculateOptionFare(opt, type, applyDiscount: false);
    final finalTotal = calculateOptionFare(opt, type, applyDiscount: true);
    final disc = _round1(max(0.0, origTotal - finalTotal));

    final parts = paidLegs
        .map((l) => '${_legFareLabel(l)} \$${legFareForPassenger(l, type).toStringAsFixed(1)}')
        .join(' · ');

    if (disc > 0.05) {
      return '$parts（轉乘優惠 -\$${disc.toStringAsFixed(1)}）';
    }
    return parts;
  }

  /// Delegates adult BBI evaluation to the standardized official [BbiRuleEngine]
  /// (backed by official KMB BBI_routeF1/B1.js + Shing Mun Tunnel + MTR/GMB cross-operator rules).
  static BbiResult calculateAdultWithBbi(
    List<RouteLeg> legs, {
    PaymentMethod paymentMethod = PaymentMethod.octopus,
  }) {
    final res = BbiRuleEngine.instance.evaluate(
      legs: legs,
      paymentMethod: paymentMethod,
    );
    return BbiResult(
      originalFare: res.originalAdultFare,
      discountedFare: res.discountedAdultFare,
      description: res.description,
      provider: res.provider,
      adultOnly: res.adultOnly,
    );
  }
}
