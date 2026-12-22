import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:imh/database/database_helper.dart';
import 'package:imh/database/models/car.dart';
import 'package:imh/repositories/car_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 独立数据库，避免与其他测试文件并发共享 imh.db 时互相清表/锁库
    DatabaseHelper.databaseName = 'imh-test-car.db';
  });

  final db = DatabaseHelper.instance;
  final repo = CarRepository();

  tearDown(() async {
    final d = await db.db;
    await d.delete('car_fuel_record');
    await d.delete('car');
  });

  Car car({String brand = '比亚迪', String plate = '京A12345'}) {
    return Car(
      brand: brand,
      model: '汉EV',
      plateNumber: plate,
      color: '黑色',
      year: 2023,
      createdAt: 1000,
      updatedAt: 1000,
    );
  }

  group('CarRepository CRUD', () {
    test('create 返回带 id 的记录并落库', () async {
      final created = await repo.create(car());

      expect(created.id, isNotNull);
      final fetched = await repo.getById(created.id!);
      expect(fetched, isNotNull);
      expect(fetched!.brand, '比亚迪');
      expect(fetched.plateNumber, '京A12345');
      expect(fetched.year, 2023);
    });

    test('getById 查询不存在的 id 返回 null', () async {
      expect(await repo.getById(9999), isNull);
    });

    test('getAll 按 id DESC 排序', () async {
      final a = await repo.create(car(brand: 'A'));
      final b = await repo.create(car(brand: 'B'));

      final list = await repo.getAll();

      expect(list.map((c) => c.id), [b.id, a.id]);
    });

    test('update 更新字段并把 updated_at 刷新为当前时间', () async {
      final created = await repo.create(car());
      final updated = created.copyWith(brand: '特斯拉', color: null, year: null);

      await repo.update(updated);

      final fetched = await repo.getById(created.id!);
      expect(fetched!.brand, '特斯拉');
      // updated_at 被刷新，远大于构造时传入的 1000
      expect(fetched.updatedAt, greaterThan(1000));
    });

    test('update 传入 id 为 null 抛 ArgumentError', () {
      expect(() => repo.update(car()), throwsArgumentError);
    });
  });

  group('CarRepository.delete 级联删除', () {
    test('删除车辆时同时清除其加油记录', () async {
      final created = await repo.create(car());
      final d = await db.db;

      // 直接插入两条该车辆的加油记录
      await d.insert('car_fuel_record', {
        'car_id': created.id,
        'liters': 40.0,
        'unit_price': 7.5,
        'total_cost': 300.0,
        'mileage': 10000,
        'date': '2026-01-01',
        'created_at': 1000,
      });
      await d.insert('car_fuel_record', {
        'car_id': created.id,
        'liters': 30.0,
        'unit_price': 7.5,
        'total_cost': 225.0,
        'mileage': 10500,
        'date': '2026-01-10',
        'created_at': 2000,
      });

      await repo.delete(created.id!);

      expect(await repo.getById(created.id!), isNull);
      expect(
        await d.query(
          'car_fuel_record',
          where: 'car_id = ?',
          whereArgs: [created.id],
        ),
        isEmpty,
      );
    });

    test('删除某车辆不影响其他车辆的加油记录', () async {
      final carA = await repo.create(car());
      final carB = await repo.create(car(brand: 'B'));
      final d = await db.db;

      await d.insert('car_fuel_record', {
        'car_id': carB.id,
        'liters': 40.0,
        'unit_price': 7.5,
        'total_cost': 300.0,
        'mileage': 10000,
        'date': '2026-01-01',
        'created_at': 1000,
      });

      await repo.delete(carA.id!);

      expect(
        await d.query(
          'car_fuel_record',
          where: 'car_id = ?',
          whereArgs: [carB.id],
        ),
        hasLength(1),
      );
    });
  });
}
