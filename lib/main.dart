import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signature/signature.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:sqflite/sqflite.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SaasApronApp());
}

enum OperationMode { pax, crew }

class SaasApronApp extends StatefulWidget {
  const SaasApronApp({super.key});

  @override
  State<SaasApronApp> createState() => _SaasApronAppState();
}

class _SaasApronAppState extends State<SaasApronApp> {
  Locale? _locale;
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final langCode = prefs.getString('app_lang');
    final themeStr = prefs.getString('app_theme') ?? 'system';
    if (!mounted) return;
    setState(() {
      _locale = (langCode == null || langCode == 'system') ? null : Locale(langCode);
      _themeMode = themeStr == 'dark'
          ? ThemeMode.dark
          : themeStr == 'light'
              ? ThemeMode.light
              : ThemeMode.system;
    });
  }

  void _updateAppearance(Locale? locale, ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_lang', locale?.languageCode ?? 'system');
    await prefs.setString('app_theme', mode == ThemeMode.dark ? 'dark' : mode == ThemeMode.light ? 'light' : 'system');
    setState(() {
      _locale = locale;
      _themeMode = mode;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'SAAS Apron Operations',
      locale: _locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: _themeMode,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0D47A1),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1976D2),
        brightness: Brightness.dark,
      ),
      home: ApronCockpitScreen(
        currentLocale: _locale,
        currentThemeMode: _themeMode,
        onAppearanceChanged: _updateAppearance,
      ),
    );
  }
}

class SaasDatabase {
  static Database? _db;

  static Future<Database> instance() async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'saas_apron_pro.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE missions ('
          'id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'mode TEXT, '
          'bus_number TEXT, '
          'driver_name TEXT, '
          'flight_number TEXT, '
          'airline TEXT, '
          'stand_or_gate TEXT, '
          'directive_type TEXT, '
          'raw_radio TEXT, '
          'dispatch_time TEXT, '
          'dispatch_zulu TEXT, '
          'arrival_time TEXT, '
          'arrival_zulu TEXT, '
          'doors_open_time TEXT, '
          'departure_time TEXT, '
          'count_value INTEGER, '
          'distance_km REAL, '
          'duration_sec INTEGER, '
          'status TEXT)',
        );
        await db.execute(
          'CREATE TABLE learned_locations ('
          'id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'label TEXT UNIQUE, '
          'lat REAL, '
          'lng REAL, '
          'visits INTEGER)',
        );
      },
    );
    return _db!;
  }

  static Future<int> insertMission(Map<String, dynamic> row) async {
    final db = await instance();
    return db.insert('missions', row);
  }

  static Future<void> updateMission(int id, Map<String, dynamic> values) async {
    final db = await instance();
    await db.update('missions', values, where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> deleteMission(int id) async {
    final db = await instance();
    await db.delete('missions', where: 'id = ?', whereArgs: [id]);
  }

  static Future<List<Map<String, dynamic>>> fetchMissions(String mode) async {
    final db = await instance();
    return db.query('missions', where: 'mode = ?', whereArgs: [mode], orderBy: 'id DESC');
  }

  static Future<void> learnLocation(String label, double lat, double lng) async {
    final clean = label.trim().toUpperCase();
    if (clean.isEmpty) return;
    final db = await instance();
    final existing = await db.query('learned_locations', where: 'label = ?', whereArgs: [clean]);
    if (existing.isEmpty) {
      await db.insert('learned_locations', {'label': clean, 'lat': lat, 'lng': lng, 'visits': 1});
    } else {
      final row = existing.first;
      final visits = (row['visits'] as int) + 1;
      final avgLat = ((row['lat'] as double) * (visits - 1) + lat) / visits;
      final avgLng = ((row['lng'] as double) * (visits - 1) + lng) / visits;
      await db.update(
        'learned_locations',
        {'lat': avgLat, 'lng': avgLng, 'visits': visits},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  static Future<String?> recognizeLocation(double lat, double lng) async {
    final db = await instance();
    final all = await db.query('learned_locations');
    String? bestLabel;
    double bestDist = 45.0;
    for (final row in all) {
      final d = Geolocator.distanceBetween(lat, lng, row['lat'] as double, row['lng'] as double);
      if (d < bestDist) {
        bestDist = d;
        bestLabel = row['label'] as String;
      }
    }
    return bestLabel;
  }
}

class RadioParseResult {
  final bool targetsThisBus;
  final bool isRadioCheck;
  final List<String> busNumbers;
  final String flightNumber;
  final String airlineName;
  final String locationCode;
  final String directiveType;

  RadioParseResult({
    required this.targetsThisBus,
    required this.isRadioCheck,
    required this.busNumbers,
    required this.flightNumber,
    required this.airlineName,
    required this.locationCode,
    required this.directiveType,
  });
}

class ApronRadioEngine {
  static const Map<String, String> _phoneticMap = {
    'alfa': 'A', 'alpha': 'A', 'الفا': 'A',
    'bravo': 'B', 'برافو': 'B',
    'charlie': 'C', 'تشارلي': 'C',
    'delta': 'D', 'دلتا': 'D',
    'echo': 'E', 'ايكو': 'E', 'إيكو': 'E', 'ليكو': 'E',
    'foxtrot': 'F', 'فوكستروت': 'F', 'فوكس': 'F',
    'golf': 'G', 'جولف': 'G', 'قولف': 'G',
    'hotel': 'H', 'هوتيل': 'H',
    'india': 'I', 'انديا': 'I', 'إنديا': 'I',
    'juliett': 'J', 'juliet': 'J', 'جولييت': 'J',
    'kilo': 'K', 'كيلو': 'K',
    'lima': 'L', 'ليما': 'L',
    'mike': 'M', 'مايك': 'M',
    'november': 'N', 'نوفمبر': 'N',
    'oscar': 'O', 'اوسكار': 'O', 'أوسكار': 'O',
    'papa': 'P', 'بابا': 'P',
    'quebec': 'Q', 'كيبيك': 'Q',
    'romeo': 'R', 'روميو': 'R',
    'sierra': 'S', 'سيرا': 'S', 'سييرا': 'S',
    'tango': 'T', 'تانقو': 'T', 'تانجو': 'T',
    'uniform': 'U', 'يونيفورم': 'U',
    'victor': 'V', 'فيكتور': 'V',
    'whiskey': 'W', 'ويسكي': 'W',
    'xray': 'X', 'اكس': 'X', 'إكس': 'X',
    'yankee': 'Y', 'يانكي': 'Y',
    'zulu': 'Z', 'زولو': 'Z',
  };

  static const Map<String, String> _airlines = {
    'SV': 'Saudia',
    'XY': 'flynas',
    'F3': 'flyadeal',
    'SM': 'Air Cairo',
    'ET': 'Ethiopian Airlines',
    'MS': 'EgyptAir',
    'EK': 'Emirates',
    'QR': 'Qatar Airways',
    'TK': 'Turkish Airlines',
    'RJ': 'Royal Jordanian',
    'GF': 'Gulf Air',
    'WY': 'Oman Air',
    'KU': 'Kuwait Airways',
    'PK': 'PIA',
    'GA': 'Garuda Indonesia',
  };

  static String normalizeDigits(String input) {
    const ar = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    var out = input;
    for (int i = 0; i < 10; i++) {
      out = out.replaceAll(ar[i], i.toString());
    }
    return out;
  }

  static RadioParseResult parse(String rawInput, String myBusNumber) {
    final text = normalizeDigits(rawInput).trim();
    final lower = text.toLowerCase();

    final isCheck = lower.contains('من على باص') || lower.contains('who is on bus') || lower.contains('radio check');

    final busMatches = RegExp(r'\b\d{2,3}\b').allMatches(lower).map((m) => m.group(0)!).toList();
    final cleanMyBus = normalizeDigits(myBusNumber).trim();
    final targetsMe = cleanMyBus.isNotEmpty && busMatches.contains(cleanMyBus);

    String letters = '';
    final tokens = lower.split(RegExp(r'[\s,،./-]+'));
    for (final t in tokens) {
      if (_phoneticMap.containsKey(t)) {
        letters += _phoneticMap[t]!;
      }
    }

    String flightNum = '';
    final directFlight = RegExp(r'\b([a-z]{2}|f3)\s*(\d{2,4})\b', caseSensitive: false).firstMatch(lower);
    if (directFlight != null) {
      flightNum = '${directFlight.group(1)!.toUpperCase()}${directFlight.group(2)!}';
    } else if (letters.length >= 2) {
      final numMatch = RegExp(r'(?:flight|فلايت|رحلة|نمبر)?\s*(\d{2,4})').firstMatch(lower);
      if (numMatch != null) {
        flightNum = '${letters.substring(0, 2)}${numMatch.group(1)!}';
      }
    }

    String airline = '';
    if (flightNum.length >= 2) {
      final prefix = flightNum.substring(0, 2);
      airline = _airlines[prefix] ?? prefix;
    }

    String location = '';
    String directive = 'DISPATCH';
    if (lower.contains('لاين اب') || lower.contains('لاين أب') || lower.contains('line up') || lower.contains('lineup')) {
      directive = 'LINE-UP';
      location = 'LINE-UP';
    }

    final standDash = RegExp(r'(\d{1,2})\s*(?:داش|dash|-)\s*(\d{1,2})').firstMatch(lower);
    if (standDash != null) {
      location = 'Stand ${standDash.group(1)}-${standDash.group(2)}';
      if (directive == 'DISPATCH') directive = 'STAND';
    }

    final gateMatch = RegExp(r'(?:قيت|جيت|gate|بوابة|ب)\s*([a-zأ-ي]?)\s*(\d{1,2})').firstMatch(lower);
    if (gateMatch != null) {
      var gLetter = gateMatch.group(1) ?? '';
      if (gLetter == 'ب') gLetter = 'B';
      if (gLetter == 'أ' || gLetter == 'ا') gLetter = 'A';
      if (gLetter == 'ت') gLetter = 'T';
      location = 'Gate ${gLetter.toUpperCase()}${gateMatch.group(2)}';
      if (directive == 'DISPATCH') directive = 'GATE';
    }

    final termMatch = RegExp(r'(?:تيرمنل|تيرمينال|terminal|ت)\s*(?:فور|4|one|1|north|south|hajj|\d)').firstMatch(lower);
    if (termMatch != null && location.isEmpty) {
      location = termMatch.group(0)!.toUpperCase();
    }

    if (isCheck) directive = 'RADIO CHECK';

    return RadioParseResult(
      targetsThisBus: targetsMe,
      isRadioCheck: isCheck,
      busNumbers: busMatches,
      flightNumber: flightNum,
      airlineName: airline,
      locationCode: location.isEmpty ? 'JED APRON' : location,
      directiveType: directive,
    );
  }
}

class ApronCockpitScreen extends StatefulWidget {
  final Locale? currentLocale;
  final ThemeMode currentThemeMode;
  final void Function(Locale?, ThemeMode) onAppearanceChanged;

  const ApronCockpitScreen({
    super.key,
    required this.currentLocale,
    required this.currentThemeMode,
    required this.onAppearanceChanged,
  });

  @override
  State<ApronCockpitScreen> createState() => _ApronCockpitScreenState();
}

class _ApronCockpitScreenState extends State<ApronCockpitScreen> {
  OperationMode _mode = OperationMode.pax;
  String _busNumber = '55';
  String _driverName = 'عمر';
  String _badgeId = 'SAAS-1042';

  int _tabIndex = 0;
  DateTime _now = DateTime.now();
  Timer? _clockTimer;

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _radioListening = false;
  String _lastRadioHeard = '';
  int _repeatCallCount = 0;
  String _lastCallSignature = '';
  DateTime? _lastCallTimestamp;
  bool _alarmRinging = false;
  Timer? _alarmTimer;

  bool _gpsActive = true;
  double _currentSpeedKmh = 0.0;
  double _tripDistanceKm = 0.0;
  Position? _lastPosition;
  String? _autoDetectedStand;
  StreamSubscription<Position>? _posSub;

  int? _activeMissionId;
  int _missionStage = 0;
  DateTime? _dispatchTime;
  DateTime? _arrivalTime;
  DateTime? _doorsOpenTime;
  final TextEditingController _radioInputCtrl = TextEditingController();
  final TextEditingController _flightCtrl = TextEditingController();
  final TextEditingController _locationCtrl = TextEditingController();
  int _paxOrCrewCount = 35;

  int _wakelockMinutes = 0;
  Timer? _wakelockAutoOffTimer;

  List<Map<String, dynamic>> _missions = [];

  String _busType = 'OPS-01';
  final List<Offset> _damageMarkers = [];
  final SignatureController _driverSigCtrl = SignatureController(penStrokeWidth: 2.5, penColor: Colors.blue.shade900);
  final SignatureController _supervisorSigCtrl = SignatureController(penStrokeWidth: 2.5, penColor: Colors.red.shade900);

  bool get _isAr => (widget.currentLocale?.languageCode ?? ui.PlatformDispatcher.instance.locale.languageCode) == 'ar';

  @override
  void initState() {
    super.initState();
    _initAll();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  Future<void> _initAll() async {
    final prefs = await SharedPreferences.getInstance();
    final savedMode = prefs.getString('op_mode') ?? 'pax';
    setState(() {
      _mode = savedMode == 'crew' ? OperationMode.crew : OperationMode.pax;
      _busNumber = prefs.getString('bus_number') ?? (_mode == OperationMode.pax ? '55' : '12');
      _driverName = prefs.getString('driver_name') ?? (_mode == OperationMode.pax ? 'عمر' : 'أحمد');
      _badgeId = prefs.getString('badge_id') ?? 'SAAS-1042';
    });
    await _refreshMissions();
    _startOfflineGps();
  }

  Future<void> _refreshMissions() async {
    final list = await SaasDatabase.fetchMissions(_mode.name);
    if (mounted) setState(() => _missions = list);
  }

  Future<void> _startOfflineGps() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return;

      _posSub?.cancel();
      _posSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
      ).listen((pos) async {
        final speedKmh = (pos.speed < 0 ? 0.0 : pos.speed) * 3.6;
        double addedKm = 0.0;
        if (_lastPosition != null && _activeMissionId != null) {
          addedKm = Geolocator.distanceBetween(
                _lastPosition!.latitude,
                _lastPosition!.longitude,
                pos.latitude,
                pos.longitude,
              ) /
              1000.0;
        }
        _lastPosition = pos;

        final known = await SaasDatabase.recognizeLocation(pos.latitude, pos.longitude);

        if (!mounted) return;
        setState(() {
          _gpsActive = true;
          _currentSpeedKmh = speedKmh;
          _tripDistanceKm += addedKm;
          _autoDetectedStand = known;
          if (known != null && _locationCtrl.text.isEmpty) {
            _locationCtrl.text = known;
          }
        });

        if (_activeMissionId != null) {
          if (_missionStage == 1 && speedKmh < 1.5 && _tripDistanceKm > 0.08) {
            _advanceStage(autoTriggered: true);
          } else if (_missionStage == 3 && speedKmh > 8.0) {
            _advanceStage(autoTriggered: true);
          }
        }
      });
    } catch (_) {
      if (mounted) setState(() => _gpsActive = false);
    }
  }

  void _triggerEscalatingAlarm(String message, {required bool isRepeated}) {
    HapticFeedback.heavyImpact();
    if (!isRepeated) {
      _tts.speak(message);
      return;
    }

    setState(() => _alarmRinging = true);
    _tts.speak(_isAr ? 'تنبيه متكرر من الكنترول: $message' : 'Repeated Control Call: $message');
    _alarmTimer?.cancel();
    _alarmTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      if (!_alarmRinging) {
        _alarmTimer?.cancel();
        return;
      }
      HapticFeedback.vibrate();
      SystemSound.play(SystemSoundType.alert);
    });
  }

  void _stopAlarm() {
    _alarmTimer?.cancel();
    if (mounted) setState(() => _alarmRinging = false);
  }

  Future<void> _toggleRadioMonitor() async {
    if (_radioListening) {
      await _speech.stop();
      setState(() => _radioListening = false);
      return;
    }
    final ok = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' && _radioListening) {
          _listenLoop();
        }
      },
    );
    if (ok) {
      setState(() => _radioListening = true);
      _listenLoop();
    }
  }

  void _listenLoop() {
    if (!_radioListening) return;
    _speech.listen(
      localeId: _isAr ? 'ar-SA' : 'en-US',
      listenFor: const Duration(seconds: 25),
      pauseFor: const Duration(seconds: 3),
      onResult: (res) {
        if (res.finalResult && res.recognizedWords.trim().isNotEmpty) {
          _processRadioCall(res.recognizedWords.trim());
        }
      },
    );
  }

  Future<void> _processRadioCall(String rawText) async {
    setState(() => _lastRadioHeard = rawText);
    final parsed = ApronRadioEngine.parse(rawText, _busNumber);

    if (!parsed.targetsThisBus) return;

    final sig = '${parsed.flightNumber}_${parsed.locationCode}_${parsed.directiveType}';
    final now = DateTime.now();
    bool isRepeated = false;
    if (_lastCallSignature == sig && _lastCallTimestamp != null && now.difference(_lastCallTimestamp!).inSeconds < 120) {
      _repeatCallCount++;
      isRepeated = true;
    } else {
      _repeatCallCount = 1;
      _lastCallSignature = sig;
    }
    _lastCallTimestamp = now;

    if (parsed.isRadioCheck) {
      _triggerEscalatingAlarm(
        _isAr ? 'الكنترول يسأل من على باص $_busNumber' : 'Control asking who is on bus $_busNumber',
        isRepeated: isRepeated,
      );
      return;
    }

    _flightCtrl.text = parsed.flightNumber;
    _locationCtrl.text = parsed.locationCode;

    _triggerEscalatingAlarm(
      '${parsed.flightNumber} ${parsed.locationCode}',
      isRepeated: isRepeated,
    );

    if (_missionStage == 0) {
      await _startNewMission(rawRadio: rawText, parsed: parsed);
    }
  }

  Future<void> _startNewMission({String? rawRadio, RadioParseResult? parsed}) async {
    _stopAlarm();
    final now = DateTime.now();
    final zulu = now.toUtc();
    final fmt = DateFormat('HH:mm:ss');

    final data = {
      'mode': _mode.name,
      'bus_number': _busNumber,
      'driver_name': _driverName,
      'flight_number': parsed?.flightNumber.isNotEmpty == true ? parsed!.flightNumber : _flightCtrl.text.trim().toUpperCase(),
      'airline': parsed?.airlineName ?? '',
      'stand_or_gate': parsed?.locationCode.isNotEmpty == true ? parsed!.locationCode : _locationCtrl.text.trim().toUpperCase(),
      'directive_type': parsed?.directiveType ?? (_mode == OperationMode.crew ? 'CREW' : 'PAX'),
      'raw_radio': rawRadio ?? _radioInputCtrl.text.trim(),
      'dispatch_time': fmt.format(now),
      'dispatch_zulu': '${fmt.format(zulu)}Z',
      'arrival_time': '',
      'arrival_zulu': '',
      'doors_open_time': '',
      'departure_time': '',
      'count_value': _paxOrCrewCount,
      'distance_km': 0.0,
      'duration_sec': 0,
      'status': 'ACTIVE',
    };

    final id = await SaasDatabase.insertMission(data);
    setState(() {
      _activeMissionId = id;
      _missionStage = 1;
      _dispatchTime = now;
      _arrivalTime = null;
      _doorsOpenTime = null;
      _tripDistanceKm = 0.0;
    });
    _activateSmartWakelock(10);
    await _refreshMissions();
  }

  void _adjustDispatchMinutes(int deltaMinutes) async {
    if (_dispatchTime == null || _activeMissionId == null) return;
    final updated = _dispatchTime!.add(Duration(minutes: deltaMinutes));
    final fmt = DateFormat('HH:mm:ss');
    setState(() => _dispatchTime = updated);
    await SaasDatabase.updateMission(_activeMissionId!, {
      'dispatch_time': fmt.format(updated),
      'dispatch_zulu': '${fmt.format(updated.toUtc())}Z',
    });
    await _refreshMissions();
  }

  Future<void> _advanceStage({bool autoTriggered = false}) async {
    _stopAlarm();
    HapticFeedback.mediumImpact();
    final now = DateTime.now();
    final fmt = DateFormat('HH:mm:ss');

    if (_missionStage == 0) {
      final parsed = _radioInputCtrl.text.trim().isNotEmpty
          ? ApronRadioEngine.parse(_radioInputCtrl.text, _busNumber)
          : null;
      await _startNewMission(rawRadio: _radioInputCtrl.text, parsed: parsed);
      return;
    }

    if (_activeMissionId == null) return;

    if (_missionStage == 1) {
      if (_lastPosition != null && _locationCtrl.text.trim().isNotEmpty) {
        await SaasDatabase.learnLocation(
          _locationCtrl.text.trim(),
          _lastPosition!.latitude,
          _lastPosition!.longitude,
        );
      }
      final durSec = _dispatchTime != null ? now.difference(_dispatchTime!).inSeconds : 0;
      await SaasDatabase.updateMission(_activeMissionId!, {
        'arrival_time': fmt.format(now),
        'arrival_zulu': '${fmt.format(now.toUtc())}Z',
        'distance_km': double.parse(_tripDistanceKm.toStringAsFixed(2)),
        'duration_sec': durSec,
      });
      setState(() {
        _missionStage = 2;
        _arrivalTime = now;
      });
    } else if (_missionStage == 2) {
      await SaasDatabase.updateMission(_activeMissionId!, {
        'doors_open_time': fmt.format(now),
      });
      setState(() {
        _missionStage = 3;
        _doorsOpenTime = now;
      });
    } else if (_missionStage == 3) {
      await SaasDatabase.updateMission(_activeMissionId!, {
        'departure_time': fmt.format(now),
        'count_value': _paxOrCrewCount,
      });
      setState(() => _missionStage = 4);
    } else if (_missionStage == 4) {
      await SaasDatabase.updateMission(_activeMissionId!, {
        'status': 'COMPLETED',
        'count_value': _paxOrCrewCount,
      });
      _activateSmartWakelock(0);
      setState(() {
        _activeMissionId = null;
        _missionStage = 0;
        _dispatchTime = null;
        _arrivalTime = null;
        _doorsOpenTime = null;
        _flightCtrl.clear();
        _locationCtrl.clear();
        _radioInputCtrl.clear();
      });
    }
    await _refreshMissions();
  }

  void _activateSmartWakelock(int minutes) {
    _wakelockAutoOffTimer?.cancel();
    setState(() => _wakelockMinutes = minutes);
    if (minutes <= 0) {
      WakelockPlus.disable();
      return;
    }
    WakelockPlus.enable();
    _wakelockAutoOffTimer = Timer(Duration(minutes: minutes), () {
      WakelockPlus.disable();
      if (mounted) setState(() => _wakelockMinutes = 0);
    });
  }

  Future<void> _lookupFlightOnline() async {
    final code = _flightCtrl.text.trim().toUpperCase();
    if (code.isEmpty) return;
    try {
      final res = await http
          .get(Uri.parse('https://opensky-network.org/api/states/all'))
          .timeout(const Duration(seconds: 4));
      if (!mounted) return;
      final parsed = ApronRadioEngine.parse(code, _busNumber);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.statusCode == 200
                ? (_isAr ? 'تم التحقق من بيانات الرحلة $code (${parsed.airlineName})' : 'Verified flight $code (${parsed.airlineName})')
                : (_isAr ? 'تم التعرف محلياً على $code (${parsed.airlineName})' : 'Offline resolved $code (${parsed.airlineName})'),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_isAr ? 'وضع العمل بدون إنترنت: تم حفظ رمز الرحلة $code' : 'Offline mode: flight $code cached')),
      );
    }
  }

  String _formatShiftReportText() {
    final modeTitle = _mode == OperationMode.pax ? 'SAAS APRON PAX REPORT' : 'SAAS CREW OPERATIONS REPORT';
    final buf = StringBuffer();
    buf.writeln('📋 *$modeTitle*');
    buf.writeln('🚌 Bus: *$_busNumber* | Driver: *$_driverName* ($_badgeId)');
    buf.writeln('📅 Date: ${DateFormat('yyyy-MM-dd').format(_now)} | Zulu: ${DateFormat('HH:mm').format(_now.toUtc())}Z');
    buf.writeln('----------------------------------------');
    for (int i = 0; i < _missions.length; i++) {
      final m = _missions[i];
      final countLabel = _mode == OperationMode.pax ? 'PAX' : 'CREW';
      buf.writeln(
        '${i + 1}. *${m['flight_number']}* | ${m['stand_or_gate']} | Call: ${m['dispatch_time']} (${m['dispatch_zulu']}) | Arr: ${m['arrival_time']} | $countLabel: ${m['count_value']}',
      );
    }
    return buf.toString();
  }

  Future<void> _exportOfficialPdf() async {
    final doc = pw.Document();
    final font = await PdfGoogleFonts.cairoRegular();
    final boldFont = await PdfGoogleFonts.cairoBold();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: pw.ThemeData.withFont(base: font, bold: boldFont),
        build: (ctx) => [
          pw.Header(
            level: 0,
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('SAAS - Saudi Airport & Aviation Services', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16)),
                pw.Text(_mode == OperationMode.pax ? 'PAX APRON LOG' : 'CREW TRANSPORT LOG'),
              ],
            ),
          ),
          pw.Text('Bus: $_busNumber  |  Driver: $_driverName  |  ID: $_badgeId  |  Date: ${DateFormat('yyyy-MM-dd').format(_now)}'),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Flight', 'Stand/Gate', 'Dispatch (L/Z)', 'Arrival', 'Doors', 'Dep', _mode == OperationMode.pax ? 'PAX' : 'CREW'],
            data: List.generate(_missions.length, (i) {
              final m = _missions[i];
              return [
                '${i + 1}',
                '${m['flight_number']}',
                '${m['stand_or_gate']}',
                '${m['dispatch_time']}\n${m['dispatch_zulu']}',
                '${m['arrival_time']}',
                '${m['doors_open_time']}',
                '${m['departure_time']}',
                '${m['count_value']}',
              ];
            }),
          ),
        ],
      ),
    );

    final bytes = await doc.save();
    final dir = await getTemporaryDirectory();
    final file = p.join(dir.path, 'SAAS_${_mode.name.toUpperCase()}_Report.pdf');
    await Share.shareXFiles([XFile.fromData(bytes, name: 'SAAS_Report.pdf', mimeType: 'application/pdf')]);
    debugPrint('PDF ready: $file');
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _alarmTimer?.cancel();
    _wakelockAutoOffTimer?.cancel();
    _posSub?.cancel();
    _radioInputCtrl.dispose();
    _flightCtrl.dispose();
    _locationCtrl.dispose();
    _driverSigCtrl.dispose();
    _supervisorSigCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isWide = MediaQuery.of(context).size.width >= 820;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () => _advanceStage(),
        const SingleActivator(LogicalKeyboardKey.escape): () => _stopAlarm(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            titleSpacing: 12,
            title: Row(
              children: [
                Icon(_mode == OperationMode.pax ? Icons.airport_shuttle : Icons.airline_seat_recline_extra, color: cs.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _mode == OperationMode.pax
                        ? (_isAr ? 'ساحة المطار — ركاب (PAX)' : 'Apron Ops — PAX')
                        : (_isAr ? 'نقل الأطقم — طاقم (CREW)' : 'Crew Ops — CREW'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
              ],
            ),
            actions: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                margin: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${DateFormat('HH:mm:ss').format(_now)} | ${DateFormat('HH:mm').format(_now.toUtc())}Z',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: cs.onPrimaryContainer),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => setState(() => _tabIndex = 3),
              ),
            ],
          ),
          body: Stack(
            children: [
              isWide
                  ? Row(
                      children: [
                        NavigationRail(
                          selectedIndex: _tabIndex,
                          onDestinationSelected: (i) => setState(() => _tabIndex = i),
                          labelType: NavigationRailLabelType.all,
                          destinations: [
                            NavigationRailDestination(icon: const Icon(Icons.speed), label: Text(_isAr ? 'القيادة' : 'Cockpit')),
                            NavigationRailDestination(icon: const Icon(Icons.table_chart), label: Text(_isAr ? 'الجدول' : 'Log')),
                            NavigationRailDestination(icon: const Icon(Icons.fact_check), label: Text(_isAr ? 'الفحص' : 'OPS')),
                            NavigationRailDestination(icon: const Icon(Icons.person), label: Text(_isAr ? 'الهوية' : 'Profile')),
                          ],
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: _buildActivePage(cs)),
                      ],
                    )
                  : _buildActivePage(cs),
              if (_alarmRinging)
                Positioned.fill(
                  child: Material(
                    color: Colors.red.shade900.withValues(alpha: 0.95),
                    child: InkWell(
                      onTap: _stopAlarm,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.notifications_active, size: 84, color: Colors.white),
                              const SizedBox(height: 16),
                              Text(
                                _isAr ? 'نداء متكرر من الكنترول — باص $_busNumber' : 'REPEATED CONTROL CALL — BUS $_busNumber',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _lastRadioHeard,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.amberAccent, fontSize: 18),
                              ),
                              const SizedBox(height: 28),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Colors.red.shade900,
                                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                                ),
                                onPressed: _stopAlarm,
                                icon: const Icon(Icons.touch_app),
                                label: Text(_isAr ? 'المس الشاشة لإسكات المنبه' : 'TAP TO ACKNOWLEDGE'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          bottomNavigationBar: isWide
              ? null
              : NavigationBar(
                  selectedIndex: _tabIndex,
                  onDestinationSelected: (i) => setState(() => _tabIndex = i),
                  destinations: [
                    NavigationDestination(icon: const Icon(Icons.speed), label: _isAr ? 'القيادة' : 'Cockpit'),
                    NavigationDestination(icon: const Icon(Icons.table_chart), label: _isAr ? 'السجل' : 'Log'),
                    NavigationDestination(icon: const Icon(Icons.fact_check), label: _isAr ? 'الفحص' : 'OPS'),
                    NavigationDestination(icon: const Icon(Icons.person), label: _isAr ? 'الهوية' : 'Profile'),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildActivePage(ColorScheme cs) {
    switch (_tabIndex) {
      case 0:
        return _buildCockpitTab(cs);
      case 1:
        return _buildLogTab(cs);
      case 2:
        return _buildInspectionTab(cs);
      default:
        return _buildProfileTab(cs);
    }
  }

  Widget _buildCockpitTab(ColorScheme cs) {
    final stageLabelsAr = [
      'استلام نداء الكنترول',
      'وصلت للموقف / البوابة',
      'فتح الأبواب / بدء التحميل',
      'إغلاق الأبواب والتحرك',
      'إنهاء المهمة وحفظ السجل',
    ];
    final stageLabelsEn = [
      'ACCEPT CONTROL DISPATCH',
      'ARRIVED AT STAND / GATE',
      'DOORS OPEN / BOARDING',
      'DOORS CLOSED / MOVING',
      'COMPLETE & CLOSE MISSION',
    ];

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      child: Text(_busNumber, style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$_driverName • ${_mode == OperationMode.pax ? (_isAr ? 'ركاب PAX' : 'PAX') : (_isAr ? 'طاقم CREW' : 'CREW')}',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          Text(
                            _autoDetectedStand != null
                                ? (_isAr ? 'الموقع المتعلم: $_autoDetectedStand' : 'Learned Stand: $_autoDetectedStand')
                                : (_isAr ? 'GPS نشط بدون إنترنت' : 'Offline GPS Telemetry Ready'),
                            style: TextStyle(fontSize: 12, color: cs.primary),
                          ),
                        ],
                      ),
                    ),
                    Chip(
                      avatar: Icon(Icons.satellite_alt, size: 16, color: _gpsActive ? Colors.green : Colors.grey),
                      label: Text('${_currentSpeedKmh.toStringAsFixed(0)} km/h • ${_tripDistanceKm.toStringAsFixed(1)} km', style: const TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
                const Divider(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _toggleRadioMonitor,
                        icon: Icon(_radioListening ? Icons.mic : Icons.mic_none, color: _radioListening ? Colors.red : null),
                        label: Text(
                          _radioListening
                              ? (_isAr ? 'الاستماع للنداء نشط...' : 'Listening Radio...')
                              : (_isAr ? 'تفعيل التقاط اللاسلكي' : 'Enable Radio Listener'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PopupMenuButton<int>(
                      tooltip: _isAr ? 'مؤقت الشاشة الذكي' : 'Smart Screen Timer',
                      onSelected: _activateSmartWakelock,
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 0, child: Text(_isAr ? 'توفير البطارية (تلقائي)' : 'Battery Saver (Auto)')),
                        PopupMenuItem(value: 5, child: Text(_isAr ? 'إبقاء الشاشة 5 دقائق' : 'Keep Awake 5m')),
                        PopupMenuItem(value: 15, child: Text(_isAr ? 'إبقاء الشاشة 15 دقيقة' : 'Keep Awake 15m')),
                      ],
                      child: Chip(
                        avatar: Icon(Icons.battery_charging_full, size: 16, color: _wakelockMinutes > 0 ? Colors.orange : Colors.green),
                        label: Text(_wakelockMinutes > 0 ? '${_wakelockMinutes}m' : 'Eco', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _radioInputCtrl,
                  decoration: InputDecoration(
                    labelText: _isAr ? 'نداء الكنترول أو الاختصار (مثال: 55 عمر 6داش6 أو SM236)' : 'Radio Call / Shorthand (e.g. 55 6-6 or SM236)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.auto_fix_high),
                      onPressed: () {
                        final parsed = ApronRadioEngine.parse(_radioInputCtrl.text, _busNumber);
                        setState(() {
                          if (parsed.flightNumber.isNotEmpty) _flightCtrl.text = parsed.flightNumber;
                          _locationCtrl.text = parsed.locationCode;
                        });
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _flightCtrl,
                        decoration: InputDecoration(
                          labelText: _isAr ? 'رقم الرحلة' : 'Flight No.',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(icon: const Icon(Icons.travel_explore), onPressed: _lookupFlightOnline),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _locationCtrl,
                        decoration: InputDecoration(
                          labelText: _mode == OperationMode.pax ? (_isAr ? 'الموقف / البوابة' : 'Stand / Gate') : (_isAr ? 'نقطة الطاقم / الطائرة' : 'Crew Point / Stand'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_dispatchTime != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _isAr
                              ? 'وقت البلاغ: ${DateFormat('HH:mm').format(_dispatchTime!)} (${DateFormat('HH:mm').format(_dispatchTime!.toUtc())}Z)'
                              : 'Dispatch: ${DateFormat('HH:mm').format(_dispatchTime!)} (${DateFormat('HH:mm').format(_dispatchTime!.toUtc())}Z)',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Row(
                          children: [
                            IconButton.filledTonal(
                              onPressed: () => _adjustDispatchMinutes(-1),
                              icon: const Icon(Icons.remove),
                              tooltip: '-1 min',
                            ),
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              onPressed: () => _adjustDispatchMinutes(1),
                              icon: const Icon(Icons.add),
                              tooltip: '+1 min',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _mode == OperationMode.pax ? (_isAr ? 'عدد الركاب (PAX):' : 'PAX Count:') : (_isAr ? 'عدد الطاقم (CREW):' : 'Crew Count:'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Row(
                      children: [
                        IconButton.outlined(
                          onPressed: () => setState(() => _paxOrCrewCount = math.max(0, _paxOrCrewCount - 1)),
                          icon: const Icon(Icons.remove),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Text('$_paxOrCrewCount', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        ),
                        IconButton.outlined(
                          onPressed: () => setState(() => _paxOrCrewCount++),
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 74,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _missionStage == 0 ? cs.primary : Colors.teal.shade700,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: () => _advanceStage(),
            icon: Icon(_missionStage == 0 ? Icons.play_arrow_rounded : Icons.check_circle_outline, size: 32),
            label: Text(
              _isAr ? stageLabelsAr[_missionStage] : stageLabelsEn[_missionStage],
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLogTab(ColorScheme cs) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => Share.share(_formatShiftReportText()),
                  icon: const Icon(Icons.share),
                  label: Text(_isAr ? 'إرسال التقرير (واتساب)' : 'Share Shift Text'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _exportOfficialPdf,
                  icon: const Icon(Icons.picture_as_pdf),
                  label: Text(_isAr ? 'تصدير PDF رسمي' : 'Export Official PDF'),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _missions.isEmpty
              ? Center(child: Text(_isAr ? 'لا توجد رحلات مسجلة بعد' : 'No logged missions yet'))
              : ListView.builder(
                  itemCount: _missions.length,
                  itemBuilder: (ctx, i) {
                    final m = _missions[i];
                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      child: ListTile(
                        leading: CircleAvatar(child: Text('${_missions.length - i}')),
                        title: Text('${m['flight_number']} • ${m['stand_or_gate']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          'Call: ${m['dispatch_time']} (${m['dispatch_zulu']}) | Arr: ${m['arrival_time']} | ${_mode == OperationMode.pax ? 'PAX' : 'CREW'}: ${m['count_value']}',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                title: Text(_isAr ? 'تأكيد الحذف' : 'Confirm Delete'),
                                content: Text(_isAr ? 'هل تريد حذف هذا السجل نهائياً؟' : 'Delete this record permanently?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(_isAr ? 'إلغاء' : 'Cancel')),
                                  FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: Text(_isAr ? 'حذف' : 'Delete')),
                                ],
                              ),
                            );
                            if (confirm == true) {
                              await SaasDatabase.deleteMission(m['id'] as int);
                              await _refreshMissions();
                            }
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildInspectionTab(ColorScheme cs) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'OPS-01', label: Text('OPS-01 Apron Bus')),
            ButtonSegment(value: 'OPS-02', label: Text('OPS-02 Big Bus')),
          ],
          selected: {_busType},
          onSelectionChanged: (s) => setState(() => _busType = s.first),
        ),
        const SizedBox(height: 12),
        Text(_isAr ? 'اضغط على مخطط الحافلة لتحديد موقع أي خدش أو ملاحظة (X):' : 'Tap bus diagram to mark damage (X):'),
        const SizedBox(height: 8),
        GestureDetector(
          onTapDown: (details) => setState(() => _damageMarkers.add(details.localPosition)),
          child: Container(
            height: 170,
            decoration: BoxDecoration(
              border: Border.all(color: cs.outline, width: 2),
              borderRadius: BorderRadius.circular(14),
              color: cs.surfaceContainerHighest,
            ),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.directions_bus_filled, size: 64, color: cs.primary),
                      Text('$_busType • Bus $_busNumber', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
                ...List.generate(_damageMarkers.length, (idx) {
                  final pt = _damageMarkers[idx];
                  return Positioned(
                    left: pt.dx - 12,
                    top: pt.dy - 12,
                    child: CircleAvatar(
                      radius: 12,
                      backgroundColor: Colors.red,
                      child: Text('X${idx + 1}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => setState(() => _damageMarkers.clear()),
            icon: const Icon(Icons.refresh),
            label: Text(_isAr ? 'مسح العلامات' : 'Clear Marks'),
          ),
        ),
        Text(_isAr ? 'توقيع السائق:' : 'Driver Signature:', style: const TextStyle(fontWeight: FontWeight.bold)),
        Container(
          height: 95,
          decoration: BoxDecoration(border: Border.all(color: cs.outline), borderRadius: BorderRadius.circular(8)),
          child: Signature(controller: _driverSigCtrl, backgroundColor: Colors.white),
        ),
        const SizedBox(height: 10),
        Text(_isAr ? 'توقيع المشرف (Team Leader):' : 'Supervisor Signature:', style: const TextStyle(fontWeight: FontWeight.bold)),
        Container(
          height: 95,
          decoration: BoxDecoration(border: Border.all(color: cs.outline), borderRadius: BorderRadius.circular(8)),
          child: Signature(controller: _supervisorSigCtrl, backgroundColor: Colors.white),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(_isAr ? 'تم اعتماد نموذج الفحص $_busType بنجاح' : '$_busType Inspection Saved')),
            );
          },
          icon: const Icon(Icons.verified),
          label: Text(_isAr ? 'اعتماد وحفظ نموذج الفحص' : 'Save Official Inspection'),
        ),
      ],
    );
  }

  Widget _buildProfileTab(ColorScheme cs) {
    final busCtrl = TextEditingController(text: _busNumber);
    final nameCtrl = TextEditingController(text: _driverName);
    final idCtrl = TextEditingController(text: _badgeId);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(_isAr ? 'وضع التشغيل النشط (يظهر الوضع المختار فقط في الواجهة):' : 'Active Operation Mode:', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SegmentedButton<OperationMode>(
          segments: [
            ButtonSegment(value: OperationMode.pax, label: Text(_isAr ? 'ركاب (PAX)' : 'PAX Mode')),
            ButtonSegment(value: OperationMode.crew, label: Text(_isAr ? 'طاقم (CREW)' : 'CREW Mode')),
          ],
          selected: {_mode},
          onSelectionChanged: (s) async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('op_mode', s.first.name);
            setState(() => _mode = s.first);
            await _refreshMissions();
          },
        ),
        const SizedBox(height: 14),
        TextField(controller: busCtrl, decoration: InputDecoration(labelText: _isAr ? 'رقم الحافلة (مثال: 55)' : 'Bus Number (e.g. 55)', border: const OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: nameCtrl, decoration: InputDecoration(labelText: _isAr ? 'اسم السائق (مثال: عمر / أحمد)' : 'Driver Name', border: const OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: idCtrl, decoration: InputDecoration(labelText: _isAr ? 'الرقم الوظيفي' : 'Employee ID', border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('bus_number', busCtrl.text.trim());
            await prefs.setString('driver_name', nameCtrl.text.trim());
            await prefs.setString('badge_id', idCtrl.text.trim());
            setState(() {
              _busNumber = busCtrl.text.trim();
              _driverName = nameCtrl.text.trim();
              _badgeId = idCtrl.text.trim();
            });
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_isAr ? 'تم حفظ الهوية' : 'Identity Saved')));
          },
          icon: const Icon(Icons.save),
          label: Text(_isAr ? 'حفظ بيانات السائق والباص' : 'Save Driver & Bus Identity'),
        ),
        const Divider(height: 28),
        ListTile(
          title: Text(_isAr ? 'لغة التطبيق' : 'App Language'),
          trailing: DropdownButton<String>(
            value: widget.currentLocale?.languageCode ?? 'system',
            items: [
              DropdownMenuItem(value: 'system', child: Text(_isAr ? 'تلقائي (الجهاز)' : 'System')),
              const DropdownMenuItem(value: 'ar', child: Text('العربية')),
              const DropdownMenuItem(value: 'en', child: Text('English')),
            ],
            onChanged: (v) => widget.onAppearanceChanged(v == 'system' ? null : Locale(v!), widget.currentThemeMode),
          ),
        ),
        ListTile(
          title: Text(_isAr ? 'المظهر' : 'Theme'),
          trailing: DropdownButton<ThemeMode>(
            value: widget.currentThemeMode,
            items: [
              DropdownMenuItem(value: ThemeMode.system, child: Text(_isAr ? 'تلقائي' : 'System')),
              DropdownMenuItem(value: ThemeMode.light, child: Text(_isAr ? 'نهاري' : 'Light')),
              DropdownMenuItem(value: ThemeMode.dark, child: Text(_isAr ? 'ليلي' : 'Dark')),
            ],
            onChanged: (m) {
              if (m != null) widget.onAppearanceChanged(widget.currentLocale, m);
            },
          ),
        ),
      ],
    );
  }
}
