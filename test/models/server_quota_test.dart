import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const gb = 1024 * 1024 * 1024;

  group('ServerQuota', () {
    test('a period runs from the reset day to the same day next month', () {
      const quota = ServerQuota(resetDay: 15, limitGb: 500);
      final now = DateTime(2026, 3, 20, 9);

      expect(quota.periodStart(now), DateTime(2026, 3, 15));
      expect(quota.nextReset(now), DateTime(2026, 4, 15));
      expect(quota.daysToReset(now), 26);
    });

    test('before the reset day the period began last month', () {
      const quota = ServerQuota(resetDay: 15, limitGb: 500);
      final now = DateTime(2026, 1, 10);

      expect(quota.periodStart(now), DateTime(2025, 12, 15));
      expect(quota.nextReset(now), DateTime(2026, 1, 15));
    });

    test('a month without the reset day resets on its last day', () {
      const quota = ServerQuota(resetDay: 31, limitGb: 500);

      expect(quota.periodStart(DateTime(2026, 3, 1)), DateTime(2026, 2, 28));
      expect(quota.nextReset(DateTime(2026, 3, 1)), DateTime(2026, 3, 31));
      expect(quota.nextReset(DateTime(2026, 4, 1)), DateTime(2026, 4, 30));
      expect(quota.periodStart(DateTime(2028, 3, 1)), DateTime(2028, 2, 29));
    });

    test('the reset day itself starts the new period', () {
      const quota = ServerQuota(resetDay: 5, limitGb: 10);

      expect(quota.periodStart(DateTime(2026, 6, 5)), DateTime(2026, 6, 5));
      expect(quota.daysToReset(DateTime(2026, 7, 4, 23)), 1);
    });

    test('traffic from before the period counts as nothing and the next '
        'bytes start it over', () {
      final quota = ServerQuota(
        resetDay: 1,
        limitGb: 10,
        used: 9 * gb,
        since: DateTime(2026, 5, 3),
      );

      expect(quota.usedAt(DateTime(2026, 5, 31)), 9 * gb);
      expect(quota.shareAt(DateTime(2026, 5, 31)), closeTo(0.9, 1e-9));
      expect(quota.usedAt(DateTime(2026, 6, 1)), 0);

      final next = quota.add(100, DateTime(2026, 6, 2));
      expect(next.used, 100);
      expect(next.since, DateTime(2026, 6, 2));
      expect(next.add(50, DateTime(2026, 6, 3)).used, 150);
    });

    test('the share stops at the whole allowance', () {
      final quota = ServerQuota(
        resetDay: 1,
        limitGb: 1,
        used: 3 * gb,
        since: DateTime(2026, 5, 1),
      );

      expect(quota.shareAt(DateTime(2026, 5, 2)), 1);
      expect(quota.usedGbAt(DateTime(2026, 5, 2)), 3);
    });

    test('survives a round trip through JSON', () {
      final quota = ServerQuota(
        resetDay: 9,
        limitGb: 2.5,
        used: 42,
        since: DateTime(2026, 5, 9, 8, 30),
      );

      expect(ServerQuota.fromJson(quota.toJson()), quota);
    });
  });
}
