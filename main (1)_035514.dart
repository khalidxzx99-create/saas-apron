import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' as intl;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signature/signature.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:sqflite/sqflite.dart';
import 'package:vibration/vibration.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SaasDb.instance.init();
  runApp(const SaasApronApp());
}

enum OpMode { pax, crew }

class DriverConfig {
  String busNumber;
  String driverName;
  OpMode mode;
  bool wakeDuringTask;
  String? signatureBase64;

  DriverConfig({
    this.busNumber = '55',
    this.driverName = 'عمر',
    this.mode = OpMode.pax,
    this.wakeDuringTask = true,
    this.signatureBase64,
  });
}

class LearnedLocation {
  final int? id;
  final String label;
  final double lat;
  final double lng;
  final int visits;

  LearnedLocation({
    this.id,
    required this.label,
    required this.lat,
    required this.lng,
    this.visits = 1,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'label': label,
        'lat': lat,
        'lng': lng,
        'visits': visits,
      };

  factory LearnedLocation.fromMap(Map<String, dynamic> m) => LearnedLocation(
        id: m['id'],
        label: m['label'] ?? '',
        lat: (m['lat'] as num).toDouble(),
        lng: (m['lng'] as num).toDouble(),
        visits: m['visits'] ?? 1,
      );
}

class MissionRecord {
  final int? id;
  final String mode;
  final String busNumber;
  final String flightNo;
  final String airline;
  final String locationTag;
  final String routeInfo;
  final String callLocal;
  final String callZulu;
  final String arrivalLocal;
  final String arrivalZulu;
  final String doorsOpenLocal;
  final String doorsCloseLocal;
  final int count;
  final double distanceKm;
  final String status;
  final String rawRadio;

  MissionRecord({
    this.id,
    required this.mode,
    required this.busNumber,
    required this.flightNo,
    required this.airline,
    required this.locationTag,
    required this.routeInfo,
    required this.callLocal,
    required this.callZulu,
    this.arrivalLocal = '--:--',
    this.arrivalZulu = '--:--',
    this.doorsOpenLocal = '--:--',
    this.doorsCloseLocal = '--:--',
    this.count = 0,
    this.distanceKm = 0.0,
    this.status = 'ACTIVE',
    this.rawRadio = '',
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'mode': mode,
        'busNumber': busNumber,
        'flightNo': flightNo,
        'airline': airline,
        'locationTag': locationTag,
        'routeInfo': routeInfo,
        'callLocal': callLocal,
        'callZulu': callZulu,
        'arrivalLocal': arrivalLocal,
        'arrivalZulu': arrivalZulu,
        'doorsOpenLocal': doorsOpenLocal,
        'doorsCloseLocal': doorsCloseLocal,
        'count': count,
        'distanceKm': distanceKm,
        'status': status,
        'rawRadio': rawRadio,
      };

  factory MissionRecord.fromMap(Map<String, dynamic> m) => MissionRecord(
        id: m['id'],
        mode: m['mode'] ?? 'pax',
        busNumber: m['busNumber'] ?? '',
        flightNo: m['flightNo'] ?? '',
        airline: m['airline'] ?? '',
        locationTag: m['locationTag'] ?? '',
        routeInfo: m['routeInfo'] ?? '',
        callLocal: m['callLocal'] ?? '',
        callZulu: m['callZulu'] ?? '',
        arrivalLocal: m['arrivalLocal'] ?? '--:--',
        arrivalZulu: m['arrivalZulu'] ?? '--:--',
        doorsOpenLocal: m['doorsOpenLocal'] ?? '--:--',
        doorsCloseLocal: m['doorsCloseLocal'] ?? '--:--',
        count: m['count'] ?? 0,
        distanceKm: (m['distanceKm'] as num?)?.toDouble() ?? 0.0,
        status: m['status'] ?? 'COMPLETED',
        rawRadio: m['rawRadio'] ?? '',
      );
}

class SaasDb {
  static final SaasDb instance = SaasDb._();
  SaasDb._();
  Database? _db;

  Future<void> init() async {
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, 'saas_apron_v2.db');
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE missions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            mode TEXT,
            busNumber TEXT,
            flightNo TEXT,
            airline TEXT,
            locationTag TEXT,
            routeInfo TEXT,
            callLocal TEXT,
            callZulu TEXT,
            arrivalLocal TEXT,
            arrivalZulu TEXT,
            doorsOpenLocal TEXT,
            doorsCloseLocal TEXT,
            count INTEGER,
            distanceKm REAL,
            status TEXT,
            rawRadio TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE locations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            label TEXT,
            lat REAL,
            lng REAL,
            visits INTEGER
          )
        ''');
      },
    );
  }

  Future<int> insertMission(MissionRecord r) async =>
      await _db!.insert('missions', r.toMap());

  Future<int> updateMission(MissionRecord r) async => await _db!
      .update('missions', r.toMap(), where: 'id = ?', whereArgs: [r.id]);

  Future<int> deleteMission(int id) async =>
      await _db!.delete('missions', where: 'id = ?', whereArgs: [id]);

  Future<List<MissionRecord>> getMissions(String mode) async {
    final res = await _db!.query('missions',
        where: 'mode = ?', whereArgs: [mode], orderBy: 'id DESC');
    return res.map((e) => MissionRecord.fromMap(e)).toList();
  }

  Future<List<LearnedLocation>> getLocations() async {
    final res = await _db!.query('locations');
    return res.map((e) => LearnedLocation.fromMap(e)).toList();
  }

  Future<void> learnLocation(String label, double lat, double lng) async {
    if (label.trim().isEmpty) return;
    final all = await getLocations();
    for (final loc in all) {
      final dist = Geolocator.distanceBetween(loc.lat, loc.lng, lat, lng);
      if (dist <= 40.0 || loc.label.toLowerCase() == label.toLowerCase()) {
        final newVisits = loc.visits + 1;
        final avgLat = ((loc.lat * loc.visits) + lat) / newVisits;
        final avgLng = ((loc.lng * loc.visits) + lng) / newVisits;
        await _db!.update(
          'locations',
          {'label': label, 'lat': avgLat, 'lng': avgLng, 'visits': newVisits},
          where: 'id = ?',
          whereArgs: [loc.id],
        );
        return;
      }
    }
    await _db!.insert('locations',
        LearnedLocation(label: label, lat: lat, lng: lng).toMap());
  }

  Future<String?> recognizeLocation(double lat, double lng) async {
    final all = await getLocations();
    LearnedLocation? best;
    double minDist = 45.0;
    for (final loc in all) {
      final d = Geolocator.distanceBetween(loc.lat, loc.lng, lat, lng);
      if (d <= minDist) {
        minDist = d;
        best = loc;
      }
    }
    return best?.label;
  }
}

class RadioCallParser {
  static final Map<String, String> phoneticAirlines = {
    'سيرا مايك': 'SM',
    'سييرا مايك': 'SM',
    'sierra mike': 'SM',
    'سيرا فيكتور': 'SV',
    'سعوديا': 'SV',
    'sierra victor': 'SV',
    'ايكو تانقو': 'ET',
    'ليكو تانقو': 'ET',
    'echo tango': 'ET',
    'اكس واي': 'XY',
    'ناس': 'XY',
    'فوكس ثري': 'F3',
    'اديل': 'F3',
    'قطرية': 'QR',
    'اماراتية': 'EK',
    'تركية': 'TK',
  };

  static String normalizeArabicDigits(String input) {
    const ar = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    String out = input;
    for (int i = 0; i < 10; i++) {
      out = out.replaceAll(ar[i], i.toString());
    }
    return out;
  }

  static ParsedRadioResult parse(String raw, String myBus) {
    String text = normalizeArabicDigits(raw).toLowerCase().trim();
    final isQuery = text.contains('من على باص') || text.contains('who is on');
    final busNumbers = RegExp(r'\d{2,3}')
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toList();
    final targetsMe = busNumbers.contains(myBus) || text.contains(myBus);

    String airlineCode = '';
    phoneticAirlines.forEach((k, v) {
      if (text.contains(k)) airlineCode = v;
    });

    final flightMatch =
        RegExp(r'(?:فلايت نمبر|flight|رحلة)?\s*([a-z]{2})?\s*(\d{2,4})')
            .firstMatch(text);
    String flightNo = '';
    if (airlineCode.isNotEmpty) {
      final numPart = RegExp(r'\d{3,4}').firstMatch(text)?.group(0) ?? '';
      flightNo = '$airlineCode$numPart';
    } else if (flightMatch != null && flightMatch.group(1) != null) {
      flightNo = '${flightMatch.group(1)!.toUpperCase()}${flightMatch.group(2)}';
    }

    String standOrGate = '';
    final dashMatch = RegExp(r'(\d+)\s*(?:داش|-|/)\s*(\d+)').firstMatch(text);
    final gateMatch =
        RegExp(r'(?:قيت|بوابة|gate|ب)\s*([a-zA-Z]?\d+)').firstMatch(text);
    if (dashMatch != null) {
      standOrGate = 'Stand ${dashMatch.group(1)}-${dashMatch.group(2)}';
    } else if (gateMatch != null) {
      standOrGate = 'Gate ${gateMatch.group(1)!.toUpperCase()}';
    } else if (text.contains('لاين اب') || text.contains('line up')) {
      standOrGate = 'Line-Up';
    }

    final sharedWith = busNumbers.where((b) => b != myBus).toList();
    return ParsedRadioResult(
      targetsMyBus: targetsMe,
      isRadioQuery: isQuery,
      flightNo: flightNo.isEmpty ? 'OPS-TASK' : flightNo,
      airline: airlineCode,
      locationTag: standOrGate.isEmpty ? 'Apron' : standOrGate,
      sharedBuses: sharedWith,
      rawText: raw,
    );
  }
}

class ParsedRadioResult {
  final bool targetsMyBus;
  final bool isRadioQuery;
  final String flightNo;
  final String airline;
  final String locationTag;
  final List<String> sharedBuses;
  final String rawText;

  ParsedRadioResult({
    required this.targetsMyBus,
    required this.isRadioQuery,
    required this.flightNo,
    required this.airline,
    required this.locationTag,
    required this.sharedBuses,
    required this.rawText,
  });
}

class SaasApronApp extends StatefulWidget {
  const SaasApronApp({super.key});
  @override
  State<SaasApronApp> createState() => _SaasApronAppState();
}

class _SaasApronAppState extends State<SaasApronApp> {
  Locale? _locale;

  void _toggleLocale() {
    setState(() {
      if (_locale?.languageCode == 'en') {
        _locale = const Locale('ar');
      } else {
        _locale = const Locale('en');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'SAAS Apron Ops',
      locale: _locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: ThemeMode.system,
      theme: ThemeData(
        brightness: Brightness.light,
        colorSchemeSeed: const Color(0xFF006C5B),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF00B894),
        scaffoldBackgroundColor: const Color(0xFF0B141A),
        useMaterial3: true,
      ),
      home: CockpitHomeScreen(onToggleLocale: _toggleLocale),
    );
  }
}

class CockpitHomeScreen extends StatefulWidget {
  final VoidCallback onToggleLocale;
  const CockpitHomeScreen({super.key, required this.onToggleLocale});

  @override
  State<CockpitHomeScreen> createState() => _CockpitHomeScreenState();
}

class _CockpitHomeScreenState extends State<CockpitHomeScreen> {
  int _tabIndex = 0;
  DriverConfig _config = DriverConfig();
  List<MissionRecord> _missions = [];
  MissionRecord? _activeMission;
  DateTime _now = DateTime.now();
  Timer? _clockTimer;

  // Telemetry & GPS
  Position? _lastPos;
  double _currentSpeedKmh = 0.0;
  double _tripDistanceMeters = 0.0;
  String? _recognizedStandName;
  StreamSubscription<Position>? _posSub;

  // Radio Listener & Escalation Alarm
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _radioActive = false;
  int _callRepeatCount = 0;
  DateTime? _lastCallHitTime;
  bool _escalatedAlarmActive = false;
  Timer? _alarmLoopTimer;

  // Call Time Adjustment Offset (+/- minutes)
  int _callOffsetMinutes = 0;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndData();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _initOfflineGps();
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _posSub?.cancel();
    _alarmLoopTimer?.cancel();
    WakelockPlus.disable();
    super.dispose();
  }

  Future<void> _loadPrefsAndData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _config = DriverConfig(
        busNumber: prefs.getString('busNumber') ?? '55',
        driverName: prefs.getString('driverName') ?? 'عمر',
        mode: (prefs.getString('opMode') ?? 'pax') == 'crew'
            ? OpMode.crew
            : OpMode.pax,
        wakeDuringTask: prefs.getBool('wakeDuringTask') ?? true,
        signatureBase64: prefs.getString('signatureBase64'),
      );
    });
    await _refreshMissions();
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('busNumber', _config.busNumber);
    await prefs.setString('driverName', _config.driverName);
    await prefs.setString(
        'opMode', _config.mode == OpMode.crew ? 'crew' : 'pax');
    await prefs.setBool('wakeDuringTask', _config.wakeDuringTask);
    if (_config.signatureBase64 != null) {
      await prefs.setString('signatureBase64', _config.signatureBase64!);
    }
  }

  Future<void> _refreshMissions() async {
    final list = await SaasDb.instance
        .getMissions(_config.mode == OpMode.crew ? 'crew' : 'pax');
    setState(() {
      _missions = list;
      _activeMission =
          list.where((m) => m.status != 'COMPLETED').firstOrNull;
    });
    if (_activeMission != null && _config.wakeDuringTask) {
      WakelockPlus.enable();
    } else {
      WakelockPlus.disable();
    }
  }

  Future<void> _initOfflineGps() async {
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.deniedForever) return;

      _posSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 5,
        ),
      ).listen((pos) async {
        double delta = 0;
        if (_lastPos != null) {
          delta = Geolocator.distanceBetween(
              _lastPos!.latitude, _lastPos!.longitude, pos.latitude, pos.longitude);
        }
        final speedKmh = (pos.speed * 3.6).clamp(0.0, 140.0);
        final learned =
            await SaasDb.instance.recognizeLocation(pos.latitude, pos.longitude);

        setState(() {
          _lastPos = pos;
          _currentSpeedKmh = speedKmh;
          if (_activeMission != null) {
            _tripDistanceMeters += delta;
          }
          _recognizedStandName = learned;
        });

        // Auto-detect arrival when stopped after moving
        if (_activeMission != null &&
            _activeMission!.status == 'EN_ROUTE' &&
            _tripDistanceMeters > 120 &&
            speedKmh < 1.5) {
          _logArrival();
        }
      });
    } catch (_) {}
  }

  Future<void> _toggleRadioListener() async {
    if (_radioActive) {
      await _speech.stop();
      setState(() => _radioActive = false);
      return;
    }
    final avail = await _speech.initialize(
      onStatus: (s) {
        if (s == 'done' && _radioActive) {
          _startListeningLoop();
        }
      },
      onError: (_) {
        if (_radioActive) _startListeningLoop();
      },
    );
    if (avail) {
      setState(() => _radioActive = true);
      _startListeningLoop();
    }
  }

  void _startListeningLoop() {
    if (!_radioActive) return;
    _speech.listen(
      localeId: 'ar_SA',
      listenMode: stt.ListenMode.dictation,
      onResult: (res) {
        if (res.finalResult && res.recognizedWords.trim().isNotEmpty) {
          _handleRadioTranscript(res.recognizedWords);
        }
      },
    );
  }

  void _handleRadioTranscript(String transcript) {
    final parsed = RadioCallParser.parse(transcript, _config.busNumber);
    if (!parsed.targetsMyBus) return;

    final now = DateTime.now();
    if (_lastCallHitTime != null &&
        now.difference(_lastCallHitTime!).inSeconds <= 90) {
      _callRepeatCount++;
    } else {
      _callRepeatCount = 1;
    }
    _lastCallHitTime = now;

    if (_callRepeatCount >= 2) {
      _triggerEscalatedAlarm();
    } else {
      Vibration.vibrate(duration: 400);
    }

    if (parsed.isRadioQuery) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('استعلام لاسلكي: ${parsed.rawText}'),
          backgroundColor: Colors.amber.shade800,
        ),
      );
      return;
    }

    if (_activeMission == null) {
      _createMissionFromDispatch(parsed);
    }
  }

  void _triggerEscalatedAlarm() {
    setState(() => _escalatedAlarmActive = true);
    _alarmLoopTimer?.cancel();
    _alarmLoopTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      Vibration.vibrate(pattern: [0, 600, 200, 600]);
      SystemSound.play(SystemSoundType.alert);
    });
  }

  void _dismissAlarm() {
    _alarmLoopTimer?.cancel();
    setState(() {
      _escalatedAlarmActive = false;
      _callRepeatCount = 0;
    });
  }

  String _fmtLocal(DateTime dt) => intl.DateFormat('HH:mm').format(dt);
  String _fmtZulu(DateTime dt) =>
      '${intl.DateFormat('HH:mm').format(dt.toUtc())}Z';

  Future<void> _createMissionFromDispatch(ParsedRadioResult parsed) async {
    final callDt = _now.add(Duration(minutes: _callOffsetMinutes));
    String routeText = parsed.locationTag;
    if (parsed.sharedBuses.isNotEmpty) {
      routeText += ' (مشترك: ${parsed.sharedBuses.join(",")})';
    }
    final rec = MissionRecord(
      mode: _config.mode == OpMode.crew ? 'crew' : 'pax',
      busNumber: _config.busNumber,
      flightNo: parsed.flightNo,
      airline: parsed.airline,
      locationTag: _recognizedStandName ?? parsed.locationTag,
      routeInfo: routeText,
      callLocal: _fmtLocal(callDt),
      callZulu: _fmtZulu(callDt),
      status: 'EN_ROUTE',
      rawRadio: parsed.rawText,
    );
    await SaasDb.instance.insertMission(rec);
    setState(() {
      _tripDistanceMeters = 0.0;
      _callOffsetMinutes = 0;
    });
    await _refreshMissions();
  }

  Future<void> _logArrival() async {
    if (_activeMission == null) return;
    _dismissAlarm();
    if (_lastPos != null && _activeMission!.locationTag.isNotEmpty) {
      await SaasDb.instance.learnLocation(
        _activeMission!.locationTag,
        _lastPos!.latitude,
        _lastPos!.longitude,
      );
    }
    final updated = MissionRecord(
      id: _activeMission!.id,
      mode: _activeMission!.mode,
      busNumber: _activeMission!.busNumber,
      flightNo: _activeMission!.flightNo,
      airline: _activeMission!.airline,
      locationTag: _recognizedStandName ?? _activeMission!.locationTag,
      routeInfo: _activeMission!.routeInfo,
      callLocal: _activeMission!.callLocal,
      callZulu: _activeMission!.callZulu,
      arrivalLocal: _fmtLocal(_now),
      arrivalZulu: _fmtZulu(_now),
      doorsOpenLocal: _fmtLocal(_now),
      doorsCloseLocal: _activeMission!.doorsCloseLocal,
      count: _activeMission!.count,
      distanceKm: double.parse((_tripDistanceMeters / 1000).toStringAsFixed(2)),
      status: 'AT_STAND',
      rawRadio: _activeMission!.rawRadio,
    );
    await SaasDb.instance.updateMission(updated);
    await _refreshMissions();
  }

  Future<void> _completeMission(int count) async {
    if (_activeMission == null) return;
    final updated = MissionRecord(
      id: _activeMission!.id,
      mode: _activeMission!.mode,
      busNumber: _activeMission!.busNumber,
      flightNo: _activeMission!.flightNo,
      airline: _activeMission!.airline,
      locationTag: _activeMission!.locationTag,
      routeInfo: _activeMission!.routeInfo,
      callLocal: _activeMission!.callLocal,
      callZulu: _activeMission!.callZulu,
      arrivalLocal: _activeMission!.arrivalLocal,
      arrivalZulu: _activeMission!.arrivalZulu,
      doorsOpenLocal: _activeMission!.doorsOpenLocal,
      doorsCloseLocal: _fmtLocal(_now),
      count: count,
      distanceKm: _activeMission!.distanceKm,
      status: 'COMPLETED',
      rawRadio: _activeMission!.rawRadio,
    );
    await SaasDb.instance.updateMission(updated);
    await _refreshMissions();
  }

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final isCrew = _config.mode == OpMode.crew;
    final accent = isCrew ? const Color(0xFF00ACC1) : const Color(0xFF00B894);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isCrew
                  ? (isAr ? 'SAAS نقل الأطقم • JED' : 'SAAS CREW OPS • JED')
                  : (isAr ? 'SAAS عمليات الساحة • JED' : 'SAAS APRON OPS • JED'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            Text(
              '${_fmtLocal(_now)} L  |  ${_fmtZulu(_now)}',
              style: TextStyle(
                  fontSize: 12, color: accent, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Language',
            icon: const Icon(Icons.language),
            onPressed: widget.onToggleLocale,
          ),
          IconButton(
            tooltip: isAr ? 'إعدادات السائق والوضع' : 'Driver & Mode Setup',
            icon: const Icon(Icons.tune),
            onPressed: _showSetupDialog,
          ),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildCockpitTab(isAr, isCrew, accent),
          _buildInspectionTab(isAr, isCrew, accent),
          _buildReportsTab(isAr, isCrew, accent),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.speed),
            label: isAr ? 'قمرة القيادة' : 'Cockpit',
          ),
          NavigationDestination(
            icon: const Icon(Icons.directions_bus),
            label: isCrew ? 'OPS-02' : 'OPS-01',
          ),
          NavigationDestination(
            icon: const Icon(Icons.picture_as_pdf),
            label: isAr ? 'التقارير و PDF' : 'Reports',
          ),
        ],
      ),
    );
  }

  Widget _buildCockpitTab(bool isAr, bool isCrew, Color accent) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // Active Driver & Telemetry Card (Shows ONLY active mode)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: accent.withOpacity(0.2),
                  child: Icon(isCrew ? Icons.airline_seat_recline_normal : Icons.groups,
                      color: accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${isAr ? "حافلة" : "BUS"} ${_config.busNumber} • ${_config.driverName} (${isCrew ? "CREW" : "PAX"})',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'GPS: ${_currentSpeedKmh.toStringAsFixed(0)} km/h • ${(_tripDistanceMeters / 1000).toStringAsFixed(2)} km'
                        '${_recognizedStandName != null ? " • 📍 $_recognizedStandName" : ""}',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _toggleRadioListener,
                  icon: Icon(_radioActive ? Icons.mic : Icons.mic_off,
                      color: _radioActive ? Colors.greenAccent : null),
                  label: Text(_radioActive
                      ? (isAr ? 'الراديو نشط' : 'Listening')
                      : (isAr ? 'تشغيل الراديو' : 'Radio Off')),
                ),
              ],
            ),
          ),
        ),

        // Escalated Alarm Banner
        if (_escalatedAlarmActive)
          Card(
            color: Colors.red.shade900,
            child: ListTile(
              leading: const Icon(Icons.warning_amber_rounded,
                  color: Colors.white, size: 32),
              title: Text(
                isAr
                    ? 'تنبيه عاجل: الكنترول يكرر النداء على باص ${_config.busNumber}!'
                    : 'URGENT: Repeated Dispatch Call for Bus ${_config.busNumber}!',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
              trailing: ElevatedButton(
                onPressed: _dismissAlarm,
                child: Text(isAr ? 'إسكات' : 'ACK'),
              ),
            ),
          ),

        const SizedBox(height: 8),

        // One-Tap Primary Action Cockpit
        if (_activeMission == null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(isAr ? 'تعديل وقت البلاغ:' : 'Call Time Offset:'),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        onPressed: () => setState(() => _callOffsetMinutes--),
                        icon: const Icon(Icons.remove),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          '${_callOffsetMinutes >= 0 ? "+$_callOffsetMinutes" : _callOffsetMinutes} ${isAr ? "د" : "m"}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                      ),
                      IconButton.outlined(
                        onPressed: () => setState(() => _callOffsetMinutes++),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 64,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: accent),
                      onPressed: _showQuickDispatchDialog,
                      icon: const Icon(Icons.cell_tower, size: 28),
                      label: Text(
                        isAr
                            ? 'استلام مهمة جديدة من الكنترول'
                            : 'RECEIVE NEW DISPATCH',
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ] else ...[
          Card(
            color: accent.withOpacity(0.12),
            shape: RoundedRectangleBorder(
              side: BorderSide(color: accent, width: 1.5),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_activeMission!.flightNo}  •  ${_activeMission!.locationTag}',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: accent),
                  ),
                  Text(
                    '${isAr ? "وقت النداء:" : "Call:"} ${_activeMission!.callLocal} (${_activeMission!.callZulu})  |  ${_activeMission!.routeInfo}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  if (_activeMission!.status == 'EN_ROUTE')
                    SizedBox(
                      width: double.infinity,
                      height: 60,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: accent),
                        onPressed: _logArrival,
                        icon: const Icon(Icons.location_on, size: 26),
                        label: Text(
                          isAr
                              ? 'وصلت إلى ${_activeMission!.locationTag}'
                              : 'ARRIVED AT ${_activeMission!.locationTag}',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      height: 60,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: Colors.green.shade700),
                        onPressed: () => _showCountAndFinishDialog(isAr, isCrew),
                        icon: const Icon(Icons.check_circle, size: 26),
                        label: Text(
                          isCrew
                              ? (isAr
                                  ? 'تأكيد عدد الطاقم وإنهاء المهمة'
                                  : 'LOG CREW COUNT & COMPLETE')
                              : (isAr
                                  ? 'إغلاق الأبواب وإنهاء المهمة'
                                  : 'CLOSE DOORS & COMPLETE'),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 12),

        // Auto-Formatted Live Log Table
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columnSpacing: 16,
            columns: [
              DataColumn(label: Text(isAr ? 'الرحلة' : 'Flight')),
              DataColumn(label: Text(isAr ? 'الموقع' : 'Stand/Gate')),
              DataColumn(label: Text(isAr ? 'النداء (Z)' : 'Call (Z)')),
              DataColumn(label: Text(isAr ? 'الوصول (Z)' : 'Arr (Z)')),
              DataColumn(
                  label: Text(isCrew
                      ? (isAr ? 'الطاقم' : 'Crew')
                      : (isAr ? 'الركاب' : 'Pax'))),
              DataColumn(label: Text(isAr ? 'حذف' : 'Del')),
            ],
            rows: _missions.map((m) {
              return DataRow(cells: [
                DataCell(Text(m.flightNo,
                    style: const TextStyle(fontWeight: FontWeight.bold))),
                DataCell(Text(m.locationTag)),
                DataCell(Text(m.callZulu)),
                DataCell(Text(m.arrivalZulu)),
                DataCell(Text('${m.count}')),
                DataCell(IconButton(
                  icon: const Icon(Icons.delete_outline,
                      size: 18, color: Colors.redAccent),
                  onPressed: () async {
                    if (m.id != null) {
                      await SaasDb.instance.deleteMission(m.id!);
                      await _refreshMissions();
                    }
                  },
                )),
              ]);
            }).toList(),
          ),
        ),
      ],
    );
  }

  void _showQuickDispatchDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('استلام نداء / اختصار الكنترول'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'مثال: 55 عمر سيرا مايك 236 6داش7',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              final raw = ctrl.text.trim().isEmpty
                  ? '${_config.busNumber} ${_recognizedStandName ?? "Apron"}'
                  : ctrl.text.trim();
              final parsed = RadioCallParser.parse(raw, _config.busNumber);
              Navigator.pop(ctx);
              _createMissionFromDispatch(parsed);
            },
            child: const Text('بدء المهمة'),
          ),
        ],
      ),
    );
  }

  void _showCountAndFinishDialog(bool isAr, bool isCrew) {
    int count = isCrew ? 6 : 35;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(isCrew
              ? (isAr ? 'عدد أفراد الطاقم' : 'Crew Count')
              : (isAr ? 'عدد الركاب' : 'Passengers Count')),
          content: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton.filledTonal(
                onPressed: () => setSt(() => count = max(0, count - 1)),
                icon: const Icon(Icons.remove),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text('$count',
                    style: const TextStyle(
                        fontSize: 28, fontWeight: FontWeight.bold)),
              ),
              IconButton.filledTonal(
                onPressed: () => setSt(() => count++),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                _completeMission(count);
              },
              child: Text(isAr ? 'حفظ وإنهاء' : 'Save & Complete'),
            ),
          ],
        ),
      ),
    );
  }

  void _showSetupDialog() {
    final busCtrl = TextEditingController(text: _config.busNumber);
    final nameCtrl = TextEditingController(text: _config.driverName);
    OpMode tempMode = _config.mode;
    bool tempWake = _config.wakeDuringTask;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('إعدادات السائق ونوع التشغيل'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: busCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'رقم الحافلة (مثال: 55)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'اسم السائق'),
                ),
                const SizedBox(height: 12),
                SegmentedButton<OpMode>(
                  segments: const [
                    ButtonSegment(value: OpMode.pax, label: Text('ركاب PAX')),
                    ButtonSegment(value: OpMode.crew, label: Text('طاقم CREW')),
                  ],
                  selected: {tempMode},
                  onSelectionChanged: (s) => setSt(() => tempMode = s.first),
                ),
                SwitchListTile(
                  title: const Text('إبقاء الشاشة نشطة أثناء المهمة فقط'),
                  value: tempWake,
                  onChanged: (v) => setSt(() => tempWake = v),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () async {
                setState(() {
                  _config.busNumber = busCtrl.text.trim();
                  _config.driverName = nameCtrl.text.trim();
                  _config.mode = tempMode;
                  _config.wakeDuringTask = tempWake;
                });
                await _savePrefs();
                await _refreshMissions();
                if (mounted) Navigator.pop(ctx);
              },
              child: const Text('حفظ الإعدادات'),
            ),
          ],
        ),
      ),
    );
  }

  // Checklist OPS-01 / OPS-02
  final Map<String, bool> _checks = {
    'Engine Oil & Coolant': true,
    'Brakes & Air Pressure': true,
    'Tires & Wheel Nuts': true,
    'AC & Cabin Lighting': true,
    'Beacon & Headlights': true,
    'Doors & Emergency Exits': true,
    'Fire Extinguisher & First Aid': true,
    'Cleanliness & Body Condition': true,
  };
  final SignatureController _sigCtrl =
      SignatureController(penStrokeWidth: 2.5, penColor: Colors.blueAccent);

  Widget _buildInspectionTab(bool isAr, bool isCrew, Color accent) {
    final formCode = isCrew ? 'OPS-02 (Big/Crew Bus)' : 'OPS-01 (Apron Bus)';
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '${isAr ? "نموذج الفحص الفني اليومي:" : "Daily Inspection:"} $formCode',
              style: TextStyle(fontWeight: FontWeight.bold, color: accent),
            ),
          ),
        ),
        ..._checks.keys.map((k) => SwitchListTile(
              title: Text(k),
              value: _checks[k]!,
              onChanged: (v) => setState(() => _checks[k] = v),
            )),
        const SizedBox(height: 8),
        Text(isAr ? 'توقيع السائق / المشرف:' : 'Driver / Supervisor Signature:'),
        const SizedBox(height: 6),
        Container(
          height: 120,
          decoration: BoxDecoration(
            border: Border.all(color: Colors.grey),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Signature(controller: _sigCtrl, backgroundColor: Colors.white10),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => _sigCtrl.clear(),
              child: Text(isAr ? 'مسح التوقيع' : 'Clear'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildReportsTab(bool isAr, bool isCrew, Color accent) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: accent, padding: const EdgeInsets.all(16)),
            onPressed: _shareWhatsAppSummary,
            icon: const Icon(Icons.share),
            label: Text(isAr
                ? 'مشاركة التقرير النصي للكنترول (واتساب)'
                : 'Share Text Report (WhatsApp)'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(16)),
            onPressed: _exportAndSharePdf,
            icon: const Icon(Icons.picture_as_pdf),
            label: Text(isAr
                ? 'تصدير ومشاركة تقرير PDF الرسمي'
                : 'Export & Share Official PDF'),
          ),
        ],
      ),
    );
  }

  Future<void> _shareWhatsAppSummary() async {
    final buf = StringBuffer();
    buf.writeln(
        'SAAS OPS (${_config.mode == OpMode.crew ? "CREW" : "PAX"}) - BUS ${_config.busNumber} (${_config.driverName})');
    buf.writeln('Date: ${intl.DateFormat('yyyy-MM-dd').format(_now)}');
    buf.writeln('--------------------------------');
    for (final m in _missions) {
      buf.writeln(
          '${m.flightNo} | ${m.locationTag} | Call:${m.callZulu} | Arr:${m.arrivalZulu} | Cnt:${m.count}');
    }
    await Share.share(buf.toString());
  }

  Future<void> _exportAndSharePdf() async {
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'SAAS AIRPORT APRON OPERATIONS REPORT (JED / OEJN)',
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'Bus: ${_config.busNumber} | Driver: ${_config.driverName} | Mode: ${_config.mode.name.toUpperCase()}',
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: ['Flight', 'Stand/Gate', 'Call (Z)', 'Arrival (Z)', 'Count', 'Dist (km)'],
              data: _missions
                  .map((m) => [
                        m.flightNo,
                        m.locationTag,
                        m.callZulu,
                        m.arrivalZulu,
                        '${m.count}',
                        '${m.distanceKm}',
                      ])
                  .toList(),
            ),
          ],
        ),
      ),
    );
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, 'SAAS_Report_Bus_${_config.busNumber}.pdf'));
    await file.writeAsBytes(await doc.save());
    await Share.shareXFiles([XFile(file.path)], text: 'SAAS Operations Report');
  }
}
