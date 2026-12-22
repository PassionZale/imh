import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/car_fuel_record.dart';
import 'package:imh/repositories/car_fuel_record_repository.dart';

/// 走 sqflite_common_ffi（本地真 SQLite）测试 repository 的真实 SQL 逻辑。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = DatabaseHelper.instance;
  final repo = CarFuelRecordRepository();

  tearDown(() async {
    await (await db.db).delete('car_fuel_record');
  });

  CarFuelRecord record({
    int carId = 1,
    double liters = 40,
    double unitPrice = 7.5,
    double totalCost = 300,
    int mileage = 10000,
    String date = '2026-01-01',
  }) {
    return CarFuelRecord(
      carId: carId,
      liters: liters,
      unitPrice: unitPrice,
      totalCost: totalCost,
      mileage: mileage,
      date: date,
      createdAt: 1000,
    );
  }

  group('create 增量字段计算', () {
    test('首条记录：增量字段全部为 null', () async {
      final created = await repo.create(record());

      expect(created.id, isNotNull);
      expect(created.mileageDelta, isNull);
      expect(created.consumption, isNull);
      expect(created.costPerKm, isNull);
    });

    test('第二条记录（里程增加）：增量正确', () async {
      await repo.create(record());
      final second = await repo.create(
        record(liters: 30, totalCost: 225, mileage: 10500, date: '2026-01-10'),
      );

      expect(second.mileageDelta, 500);
      // 30 / 500 × 100 = 6.0
      expect(second.consumption, closeTo(6.0, 0.001));
      // 225 / 500 = 0.45
      expect(second.costPerKm, closeTo(0.45, 0.001));
    });

    test('里程未增加：增量字段为 null', () async {
      await repo.create(record());
      final second = await repo.create(
        record(mileage: 10000, date: '2026-01-10'),
      );

      expect(second.mileageDelta, isNull);
      expect(second.consumption, isNull);
      expect(second.costPerKm, isNull);
    });

    test('里程倒退：增量字段为 null', () async {
      await repo.create(record());
      final second = await repo.create(
        record(mileage: 9800, date: '2026-01-10'),
      );

      expect(second.mileageDelta, isNull);
      expect(second.consumption, isNull);
    });
  });

  group('查询排序与过滤', () {
    test('getByCar 按 date DESC、created_at DESC 排序', () async {
      await repo.create(record(date: '2026-01-01'));
      await repo.create(record(date: '2026-02-01', mileage: 10500));
      await repo.create(record(date: '2026-01-15', mileage: 10200));

      final list = await repo.getByCar(1);

      expect(list.map((r) => r.date).toList(), [
        '2026-02-01',
        '2026-01-15',
        '2026-01-01',
      ]);
    });

    test('车辆之间数据隔离', () async {
      await repo.create(record(carId: 1));
      await repo.create(record(carId: 2));

      expect((await repo.getByCar(1)).length, 1);
      expect((await repo.getByCar(2)).length, 1);
    });

    test('getByCarAndDate 只返回指定日期的记录', () async {
      await repo.create(record(date: '2026-01-01'));
      await repo.create(record(date: '2026-01-10', mileage: 10500));

      final list = await repo.getByCarAndDate(1, '2026-01-10');
      expect(list.length, 1);
      expect(list.first.date, '2026-01-10');
    });

    test('getByDate 跨车辆按日期过滤', () async {
      await repo.create(record(carId: 1, date: '2026-01-01'));
      await repo.create(record(carId: 2, date: '2026-01-01'));
      await repo.create(record(carId: 1, date: '2026-01-10', mileage: 10500));

      final list = await repo.getByDate('2026-01-01');
      expect(list.length, 2);
    });
  });

  group('update 只允许编辑最新记录', () {
    test('编辑最新记录成功，且增量字段按新值重算', () async {
      final first = await repo.create(record());
      final latest = await repo.create(
        record(liters: 30, totalCost: 225, mileage: 10500, date: '2026-01-10'),
      );

      final edited = CarFuelRecord(
        id: latest.id,
        carId: 1,
        liters: 20,
        unitPrice: 7.5,
        totalCost: 150,
        mileage: 10600,
        date: '2026-01-10',
        createdAt: latest.createdAt,
      );
      await repo.update(edited);

      final list = await repo.getByCar(1);
      final updated = list.firstWhere((r) => r.id == latest.id);
      // 里程差按"上一条"（首条 10000km）计算：10600 - 10000 = 600km
      // 20 / 600 × 100 ≈ 3.333
      expect(updated.mileageDelta, 600);
      expect(updated.consumption, closeTo(3.333, 0.01));
      expect(updated.costPerKm, closeTo(0.25, 0.001));
      expect(first.id, isNotNull); // 首条不受影响
    });

    test('编辑非最新记录抛 NotLatestRecordException', () async {
      await repo.create(record()); // 旧记录
      final latest = await repo.create(
        record(mileage: 10500, date: '2026-01-10'),
      );

      final old = (await repo.getByCar(1)).firstWhere((r) => r.id != latest.id);
      expect(
        () => repo.update(
          CarFuelRecord(
            id: old.id,
            carId: 1,
            liters: 99,
            unitPrice: 7.5,
            totalCost: 100,
            mileage: old.mileage,
            date: old.date,
            createdAt: old.createdAt,
          ),
        ),
        throwsA(isA<NotLatestRecordException>()),
      );
    });

    test('update 传入 id 为 null 抛 ArgumentError', () {
      expect(
        () => repo.update(record()),
        throwsArgumentError,
      );
    });
  });

  group('delete 只允许删除最新记录', () {
    test('删除最新记录成功', () async {
      await repo.create(record());
      final latest = await repo.create(
        record(mileage: 10500, date: '2026-01-10'),
      );

      await repo.delete(latest.id!);
      expect((await repo.getByCar(1)).length, 1);
    });

    test('删除非最新记录抛 NotLatestRecordException', () async {
      final first = await repo.create(record());
      await repo.create(record(mileage: 10500, date: '2026-01-10'));

      expect(
        () => repo.delete(first.id!),
        throwsA(isA<NotLatestRecordException>()),
      );
    });

    test('删除不存在的 id 静默返回', () async {
      await repo.delete(9999);
    });

    test('deleteByCar 清空该车辆全部记录', () async {
      await repo.create(record(carId: 1));
      await repo.create(record(carId: 1, mileage: 10500, date: '2026-01-10'));
      await repo.create(record(carId: 2));

      await repo.deleteByCar(1);

      expect((await repo.getByCar(1)), isEmpty);
      expect((await repo.getByCar(2)).length, 1);
    });
  });

  group('图表查询', () {
    test('getRecentRecords 按 date ASC 返回且有油耗，排除无油耗记录', () async {
      await repo.create(record(date: '2026-01-01'));
      await repo.create(record(mileage: 10500, date: '2026-01-10'));

      final list = await repo.getRecentRecords(1, 12);

      // 首条 consumption 为 null，被排除
      expect(list.length, 1);
      expect(list.first.date, '2026-01-10');
      expect(list.first.consumption, isNotNull);
    });

    test('getRecentRecords 排除窗口外的旧记录', () async {
      await repo.create(record(date: '2020-01-01'));
      await repo.create(record(mileage: 10500, date: '2026-01-10'));

      final list = await repo.getRecentRecords(1, 12);

      expect(list.map((r) => r.date), ['2026-01-10']);
    });

    test('getMonthlyCost 按月聚合油费', () async {
      await repo.create(record(date: '2026-01-05', totalCost: 300));
      await repo.create(
        record(date: '2026-01-20', mileage: 10500, totalCost: 225),
      );
      await repo.create(
        record(date: '2026-02-10', mileage: 11000, totalCost: 210),
      );

      final monthly = await repo.getMonthlyCost(1, 12);

      expect(monthly, hasLength(2));
      expect(monthly[0].month, '2026-01');
      expect(monthly[0].totalCost, closeTo(525, 0.001));
      expect(monthly[1].month, '2026-02');
      expect(monthly[1].totalCost, closeTo(210, 0.001));
    });

    test('getMonthlyCost 不串其他车辆的记录', () async {
      await repo.create(record(carId: 2, date: '2026-01-05', totalCost: 999));
      await repo.create(record(carId: 1, date: '2026-01-06', totalCost: 300));

      final monthly = await repo.getMonthlyCost(1, 12);

      expect(monthly, hasLength(1));
      expect(monthly.first.totalCost, closeTo(300, 0.001));
    });
  });
}
