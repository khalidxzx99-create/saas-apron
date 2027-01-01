import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'airport_engine.dart';

class SaasLocalDatabase {
  static final SaasLocalDatabase instance = SaasLocalDatabase._init();
  static Database? _database;

  SaasLocalDatabase._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('saas_apron_ops_v1.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    // 1. جدول سجل الرحلات الرسمي (الركاب والطاقم)
    await db.execute('''
      CREATE TABLE trips (
        id TEXT PRIMARY KEY,
        rowNumber INTEGER NOT NULL,
        serviceType INTEGER NOT NULL,
        direction INTEGER NOT NULL,
        flightNo TEXT NOT NULL,
        acCode TEXT,
        destOrOrigin TEXT,
        acParking TEXT,
        gateNo TEXT,
        scheduledTimeZ TEXT,
        actualTimeZ TEXT,
        busNo INTEGER,
        arrdToLineZ TEXT,
        arrdToGateZ TEXT,
        startLoadingPaxZ TEXT,
        rlsdFromTerminalZ TEXT,
        arrToAcZ TEXT,
        startOffloadPaxZ TEXT,
        backToParkingZ TEXT,
        tocPrnAndSig TEXT,
        categoryDomOrInt TEXT,
        paxCount INTEGER,
        remarks TEXT,
        isCompleted INTEGER NOT NULL,
        messageSentLocal TEXT NOT NULL
      )
    ''');

    // 2. جدول بيانات السائق والتوقيع الإلكتروني الدائم
    await db.execute('''
      CREATE TABLE driver_profile (
        id INTEGER PRIMARY KEY,
        driverName TEXT,
        prn TEXT,
        shift TEXT,
        busNo INTEGER,
        signatureBase64 TEXT
      )
    ''');

    // إدراج بيانات افتراضية أولية للسائق
    await db.insert('driver_profile', DriverProfile().toMap());
  }

  // --- عمليات الرحلات ---
  Future<void> upsertTrip(TripRecord trip) async {
    final db = await instance.database;
    await db.insert(
      'trips',
      trip.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<TripRecord>> getAllTrips() async {
    final db = await instance.database;
    final maps = await db.query('trips', orderBy: 'rowNumber ASC');
    return maps.map((m) => TripRecord.fromMap(m)).toList();
  }

  Future<void> deleteTrip(String id) async {
    final db = await instance.database;
    await db.delete('trips', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearAllTrips() async {
    final db = await instance.database;
    await db.delete('trips');
  }

  // --- عمليات ملف السائق والتوقيع ---
  Future<DriverProfile> getDriverProfile() async {
    final db = await instance.database;
    final maps = await db.query('driver_profile', where: 'id = ?', whereArgs: [1]);
    if (maps.isNotEmpty) {
      return DriverProfile.fromMap(maps.first);
    }
    return DriverProfile();
  }

  Future<void> saveDriverProfile(DriverProfile profile) async {
    final db = await instance.database;
    await db.insert(
      'driver_profile',
      profile.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
