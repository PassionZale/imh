import 'package:flutter_test/flutter_test.dart';
import 'package:imh/database/models/car.dart';
import 'package:imh/database/models/car_fuel_record.dart';
import 'package:imh/database/models/check_in_record.dart';
import 'package:imh/database/models/check_in_task.dart';
import 'package:imh/database/models/user.dart';

void main() {
  group('Car 序列化', () {
    test('toMap 使用 snake_case 键名', () {
      final car = Car(
        id: 1,
        brand: '比亚迪',
        model: '汉EV',
        plateNumber: '京A12345',
        color: '黑色',
        year: 2023,
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(car.toMap(), {
        'id': 1,
        'brand': '比亚迪',
        'model': '汉EV',
        'plate_number': '京A12345',
        'color': '黑色',
        'year': 2023,
        'created_at': 1000,
        'updated_at': 2000,
      });
    });

    test('fromMap(toMap) 完整往返', () {
      final car = Car(
        id: 1,
        brand: '特斯拉',
        model: 'Model 3',
        plateNumber: '沪B88888',
        color: '白色',
        year: 2024,
        createdAt: 1000,
        updatedAt: 2000,
      );

      final restored = Car.fromMap(car.toMap());
      expect(restored.id, car.id);
      expect(restored.brand, car.brand);
      expect(restored.model, car.model);
      expect(restored.plateNumber, car.plateNumber);
      expect(restored.color, car.color);
      expect(restored.year, car.year);
      expect(restored.createdAt, car.createdAt);
      expect(restored.updatedAt, car.updatedAt);
    });

    test('可空字段为 null 时往返不丢信息', () {
      final car = Car(
        id: 2,
        brand: '蔚来',
        model: 'ET5',
        plateNumber: '粤C66666',
        createdAt: 1000,
        updatedAt: 2000,
      );

      final restored = Car.fromMap(car.toMap());
      expect(restored.color, isNull);
      expect(restored.year, isNull);
    });
  });

  group('CarFuelRecord 序列化', () {
    test('fromMap(toMap) 完整往返（含增量字段）', () {
      final record = CarFuelRecord(
        id: 1,
        carId: 1,
        liters: 30.5,
        unitPrice: 7.6,
        totalCost: 231.8,
        mileage: 10500,
        mileageDelta: 500,
        consumption: 6.1,
        costPerKm: 0.46,
        date: '2026-01-10',
        createdAt: 1000,
      );

      final restored = CarFuelRecord.fromMap(record.toMap());
      expect(restored.id, record.id);
      expect(restored.carId, record.carId);
      expect(restored.liters, record.liters);
      expect(restored.unitPrice, record.unitPrice);
      expect(restored.totalCost, record.totalCost);
      expect(restored.mileage, record.mileage);
      expect(restored.mileageDelta, record.mileageDelta);
      expect(restored.consumption, record.consumption);
      expect(restored.costPerKm, record.costPerKm);
      expect(restored.date, record.date);
      expect(restored.createdAt, record.createdAt);
    });

    test('增量字段为 null 时往返保持 null', () {
      final record = CarFuelRecord(
        carId: 1,
        liters: 40,
        unitPrice: 7.5,
        totalCost: 300,
        mileage: 10000,
        date: '2026-01-01',
        createdAt: 1000,
      );

      final restored = CarFuelRecord.fromMap(record.toMap());
      expect(restored.mileageDelta, isNull);
      expect(restored.consumption, isNull);
      expect(restored.costPerKm, isNull);
    });

    test('fromMap 兼容整数值的 REAL 字段', () {
      // SQLite REAL 列可能返回 int（如 40.0 存成 40），fromMap 用 as num 容忍
      final restored = CarFuelRecord.fromMap({
        'id': 1,
        'car_id': 1,
        'liters': 40,
        'unit_price': 8,
        'total_cost': 320,
        'mileage': 10000,
        'mileage_delta': null,
        'consumption': null,
        'cost_per_km': null,
        'date': '2026-01-01',
        'created_at': 1000,
      });

      expect(restored.liters, isA<double>());
      expect(restored.liters, 40.0);
      expect(restored.unitPrice, 8.0);
      expect(restored.totalCost, 320.0);
    });
  });

  group('CheckInTask 序列化', () {
    test('isEnabled 以 0/1 存储并正确读回', () {
      final enabled = CheckInTask(
        id: 1,
        title: '晨跑',
        isEnabled: true,
        frequency: 2,
        createdAt: 1000,
        updatedAt: 2000,
      );
      final disabled = CheckInTask(
        id: 2,
        title: '读书',
        isEnabled: false,
        frequency: 1,
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(enabled.toMap()['is_enabled'], 1);
      expect(disabled.toMap()['is_enabled'], 0);
      expect(CheckInTask.fromMap(enabled.toMap()).isEnabled, isTrue);
      expect(CheckInTask.fromMap(disabled.toMap()).isEnabled, isFalse);
    });

    test('makeup_days 缺失时默认为 3', () {
      final task = CheckInTask.fromMap({
        'id': 1,
        'title': '晨跑',
        'is_enabled': 1,
        'frequency': 1,
        'created_at': 1000,
        'updated_at': 2000,
        'opens_at': null,
        'description': null,
        // 无 makeup_days 键，模拟 v5 升级前的旧行
      });

      expect(task.makeupDays, 3);
    });

    test('makeup_days 有值时读回原值', () {
      final task = CheckInTask(
        id: 1,
        title: '晨跑',
        makeupDays: 7,
        createdAt: 1000,
        updatedAt: 2000,
      );

      expect(CheckInTask.fromMap(task.toMap()).makeupDays, 7);
    });

    test('copyWith 清空 opensAt/description 需显式 clear 标志', () {
      final task = CheckInTask(
        id: 1,
        title: '晨跑',
        opensAt: '06:00',
        description: '每天 5 公里',
        createdAt: 1000,
        updatedAt: 2000,
      );

      // 不传标志：字段保持
      final kept = task.copyWith(title: '夜跑');
      expect(kept.opensAt, '06:00');
      expect(kept.description, '每天 5 公里');

      // 传 clear 标志：字段清空
      final cleared = task.copyWith(clearOpensAt: true, clearDescription: true);
      expect(cleared.opensAt, isNull);
      expect(cleared.description, isNull);
    });

    test('完整字段往返', () {
      final task = CheckInTask(
        id: 1,
        title: '冥想',
        isEnabled: true,
        frequency: 3,
        opensAt: '08:30',
        description: '10 分钟',
        makeupDays: 5,
        createdAt: 1000,
        updatedAt: 2000,
      );

      final restored = CheckInTask.fromMap(task.toMap());
      expect(restored.id, task.id);
      expect(restored.title, task.title);
      expect(restored.isEnabled, task.isEnabled);
      expect(restored.frequency, task.frequency);
      expect(restored.opensAt, task.opensAt);
      expect(restored.description, task.description);
      expect(restored.makeupDays, task.makeupDays);
    });
  });

  group('CheckInRecord 序列化', () {
    test('fromMap(toMap) 往返', () {
      final record = CheckInRecord(
        id: 1,
        taskId: 2,
        date: '2026-12-22',
        createdAt: 1000,
      );

      final restored = CheckInRecord.fromMap(record.toMap());
      expect(restored.id, record.id);
      expect(restored.taskId, record.taskId);
      expect(restored.date, record.date);
      expect(restored.createdAt, record.createdAt);
    });
  });

  group('User 序列化', () {
    test('fromJson(toJson) 往返', () {
      final user = User(nickname: 'Lei', avatar: 'https://example.com/a.png');

      final restored = User.fromJson(user.toJson());
      expect(restored.nickname, user.nickname);
      expect(restored.avatar, user.avatar);
    });

    test('avatar 为 null 时往返', () {
      final user = User(nickname: 'Lei');

      final restored = User.fromJson(user.toJson());
      expect(restored.avatar, isNull);
      expect(restored.nickname, user.nickname);
    });
  });
}
