import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/models/car_fuel_record.dart';
import 'package:imh/database/models/car_fuel_stats.dart';

CarFuelRecord _record({
  required double liters,
  required int mileage,
  required String date,
  double totalCost = 300,
}) {
  return CarFuelRecord(
    carId: 1,
    liters: liters,
    unitPrice: 7.5,
    totalCost: totalCost,
    mileage: mileage,
    date: date,
    createdAt: 0,
  );
}

void main() {
  group('CarFuelStats.calculate', () {
    test('空列表返回全零默认值', () {
      final stats = CarFuelStats.calculate([]);

      expect(stats.latestConsumption, isNull);
      expect(stats.averageConsumption, isNull);
      expect(stats.dailyMileage, isNull);
      expect(stats.totalLiters, 0);
      expect(stats.totalCount, 0);
      expect(stats.totalCost, 0);
      expect(stats.totalMileage, 0);
    });

    test('单条记录只有累计值，无比率指标', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01', totalCost: 300),
      ]);

      expect(stats.totalCount, 1);
      expect(stats.totalLiters, closeTo(40, 0.001));
      expect(stats.totalCost, closeTo(300, 0.001));
      expect(stats.totalMileage, 10000);
      expect(stats.latestConsumption, isNull);
      expect(stats.averageConsumption, isNull);
      expect(stats.dailyMileage, isNull);
    });

    test('两条记录：最新油耗 = 30L / 500km × 100', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10500, date: '2026-01-10'),
      ]);

      expect(stats.latestConsumption, closeTo(6.0, 0.001));
    });

    test('两条记录：平均油耗排除第一次加油量', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10500, date: '2026-01-10'),
      ]);

      // (70 - 40) / 500 × 100 = 6.0
      expect(stats.averageConsumption, closeTo(6.0, 0.001));
    });

    test('两条记录：日均里程 = 里程差 / 天数差', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10500, date: '2026-01-10'),
      ]);

      // 500km / 9天
      expect(stats.dailyMileage, closeTo(55.555, 0.01));
    });

    test('三条记录：累计值与平均油耗正确', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01', totalCost: 300),
        _record(liters: 30, mileage: 10500, date: '2026-01-10', totalCost: 225),
        _record(
          liters: 25,
          mileage: 10900,
          date: '2026-01-20',
          totalCost: 187.5,
        ),
      ]);

      expect(stats.totalCount, 3);
      expect(stats.totalLiters, closeTo(95, 0.001));
      expect(stats.totalCost, closeTo(712.5, 0.001));
      expect(stats.totalMileage, 10900);
      // 最新油耗：25 / (10900 - 10500) × 100 = 6.25
      expect(stats.latestConsumption, closeTo(6.25, 0.001));
      // 平均油耗：(95 - 40) / 900 × 100 ≈ 6.111
      expect(stats.averageConsumption, closeTo(6.111, 0.01));
    });

    test('输入乱序不影响结果（内部按里程排序）', () {
      final ordered = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10500, date: '2026-01-10'),
        _record(liters: 25, mileage: 10900, date: '2026-01-20'),
      ]);
      final shuffled = CarFuelStats.calculate([
        _record(liters: 25, mileage: 10900, date: '2026-01-20'),
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10500, date: '2026-01-10'),
      ]);

      expect(shuffled.latestConsumption, ordered.latestConsumption);
      expect(shuffled.averageConsumption, ordered.averageConsumption);
      expect(shuffled.dailyMileage, ordered.dailyMileage);
      expect(shuffled.totalMileage, ordered.totalMileage);
    });

    test('里程相同：油耗指标为 null（除零保护）', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10000, date: '2026-01-10'),
      ]);

      expect(stats.latestConsumption, isNull);
      expect(stats.averageConsumption, isNull);
    });

    test('同一天多次加油：日均里程为 null', () {
      final stats = CarFuelStats.calculate([
        _record(liters: 40, mileage: 10000, date: '2026-01-01'),
        _record(liters: 30, mileage: 10500, date: '2026-01-01'),
      ]);

      expect(stats.dailyMileage, isNull);
    });
  });

  group('CarFuelStats.formatValue', () {
    test('null 显示为 -', () {
      final stats = const CarFuelStats();
      expect(stats.formatValue(null), '-');
    });

    test('数值保留一位小数', () {
      final stats = const CarFuelStats();
      // Dart 的 toStringAsFixed 对 6.25 舍入远离零，得 '6.3'
      expect(stats.formatValue(6.25), '6.3');
      expect(stats.formatValue(55.555), '55.6');
    });
  });
}
