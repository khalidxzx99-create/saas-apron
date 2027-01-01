import 'package:intl/intl.dart';

enum ServiceType { pax, crew }
enum FlightDirection { departure, arrival }
enum BusChecklistType { apronBusOps01, bigBusOps02 }

class AirportTimeEngine {
  static String nowZulu() {
    final utc = DateTime.now().toUtc();
    return '${DateFormat('HH:mm').format(utc)} Z';
  }

  static String nowZuluFull() {
    final utc = DateTime.now().toUtc();
    return '${DateFormat('HH:mm:ss').format(utc)} Z • ${DateFormat('dd/MM/yyyy').format(utc)}';
  }

  static String formatLocalMessageTimestamp(DateTime localTime, bool isArabic) {
    final datePart = DateFormat('dd/MM/yyyy').format(localTime);
    final timePart = DateFormat('hh:mm a', isArabic ? 'ar' : 'en').format(localTime);
    return isArabic ? 'أُرسلت: $datePart • $timePart' : 'Sent: $datePart • $timePart';
  }

  static int calculateDelayMinutes(String scheduledZulu, String actualZulu) {
    try {
      final sParts = scheduledZulu.replaceAll('Z', '').trim().split(':');
      final aParts = actualZulu.replaceAll('Z', '').trim().split(':');
      final sMin = int.parse(sParts[0]) * 60 + int.parse(sParts[1]);
      final aMin = int.parse(aParts[0]) * 60 + int.parse(aParts[1]);
      final diff = aMin - sMin;
      return diff > 0 ? diff : 0;
    } catch (_) {
      return 0;
    }
  }
}

class DamageMarker {
  final double relX;
  final double relY;
  final String note;

  DamageMarker({required this.relX, required this.relY, required this.note});

  Map<String, dynamic> toJson() => {'relX': relX, 'relY': relY, 'note': note};

  factory DamageMarker.fromJson(Map<String, dynamic> j) => DamageMarker(
        relX: (j['relX'] as num).toDouble(),
        relY: (j['relY'] as num).toDouble(),
        note: (j['note'] as String?) ?? 'X',
      );
}

class TripRecord {
  final String id;
  int rowNumber;
  ServiceType serviceType;
  FlightDirection direction;
  String flightNo;
  String acCode;
  String destOrOrigin;
  String acParking;
  String gateNo;
  String scheduledTimeZ;
  String actualTimeZ;
  int busNo;

  String? arrdToLineZ;
  String? arrdToGateZ;
  String? startLoadingPaxZ;
  String? rlsdFromTerminalZ;
  String? arrToAcZ;
  String? startOffloadPaxZ;
  String? backToParkingZ;
  String? tocPrnAndSig;
  String categoryDomOrInt;
  int? paxCount;
  String remarks;
  bool isCompleted;
  DateTime messageSentLocal;

  TripRecord({
    required this.id,
    required this.rowNumber,
    required this.serviceType,
    required this.direction,
    required this.flightNo,
    this.acCode = 'SM',
    this.destOrOrigin = 'RUH',
    this.acParking = '5/5',
    this.gateNo = 'B2',
    this.scheduledTimeZ = '13:45 Z',
    this.actualTimeZ = '14:03 Z',
    this.busNo = 53,
    this.arrdToLineZ,
    this.arrdToGateZ,
    this.startLoadingPaxZ,
    this.rlsdFromTerminalZ,
    this.arrToAcZ,
    this.startOffloadPaxZ,
    this.backToParkingZ,
    this.tocPrnAndSig,
    this.categoryDomOrInt = 'INT',
    this.paxCount,
    this.remarks = '',
    this.isCompleted = false,
    DateTime? messageSentLocal,
  }) : messageSentLocal = messageSentLocal ?? DateTime.now();

  int get recordedFieldsCount {
    int count = 6;
    if (arrdToLineZ != null) count++;
    if (arrdToGateZ != null) count++;
    if (startLoadingPaxZ != null) count++;
    if (rlsdFromTerminalZ != null) count++;
    if (arrToAcZ != null) count++;
    if (startOffloadPaxZ != null) count++;
    if (backToParkingZ != null) count++;
    if (tocPrnAndSig != null && tocPrnAndSig!.isNotEmpty) count++;
    return count;
  }

  Map<String, String> getNextStepInfo(bool isArabic) {
    if (arrdToLineZ == null) {
      return {'key': 'line', 'ar': 'التالي: الوصول للاصطفاف (ARRD LINE) — اضغط للتسجيل', 'en': 'NEXT: ARRD TO LINE — TAP TO RECORD'};
    }
    if (arrdToGateZ == null) {
      return {'key': 'gate', 'ar': 'التالي: الوصول للبوابة (ARRD GATE) — اضغط للتسجيل', 'en': 'NEXT: ARRD TO GATE — TAP TO RECORD'};
    }
    if (startLoadingPaxZ == null) {
      return {'key': 'load', 'ar': 'التالي: بدء تحميل الركاب (START LOAD) — اضغط للتسجيل', 'en': 'NEXT: START LOADING PAX — TAP TO RECORD'};
    }
    if (rlsdFromTerminalZ == null) {
      return {'key': 'rlsd', 'ar': 'التالي: إغلاق الأبواب وتحرك الباص (RLSD) — اضغط للتسجيل', 'en': 'NEXT: RLSD FROM TERMINAL — TAP TO RECORD'};
    }
    if (arrToAcZ == null) {
      return {'key': 'ac', 'ar': 'التالي: الوصول للطائرة (ARR TO A/C) — اضغط للتسجيل', 'en': 'NEXT: ARR TO A/C — TAP TO RECORD'};
    }
    if (startOffloadPaxZ == null) {
      return {'key': 'offload', 'ar': 'التالي: بدء تنزيل الركاب (OFFLOAD) — اضغط للتسجيل', 'en': 'NEXT: START OFFLOAD PAX — TAP TO RECORD'};
    }
    if (backToParkingZ == null) {
      return {'key': 'park', 'ar': 'التالي: العودة للموقف وإغلاق السجل (BACK PARK)', 'en': 'NEXT: BACK TO PARKING & CLOSE RECORD'};
    }
    return {'key': 'done', 'ar': 'تم إغلاق سجل الرحلة • أرسل رسالة جديدة من الكنترول', 'en': 'RECORD CLOSED • SEND NEW DISPATCH'};
  }

  void recordNextStep() {
    final z = AirportTimeEngine.nowZulu();
    if (arrdToLineZ == null) {
      arrdToLineZ = z;
    } else if (arrdToGateZ == null) {
      arrdToGateZ = z;
    } else if (startLoadingPaxZ == null) {
      startLoadingPaxZ = z;
    } else if (rlsdFromTerminalZ == null) {
      rlsdFromTerminalZ = z;
    } else if (arrToAcZ == null) {
      arrToAcZ = z;
    } else if (startOffloadPaxZ == null) {
      startOffloadPaxZ = z;
    } else if (backToParkingZ == null) {
      backToParkingZ = z;
      isCompleted = true;
    }
  }

  static TripRecord parseControlMessage(String rawText, int nextRow, int busNo) {
    final upper = rawText.toUpperCase();
    final flightMatch = RegExp(r'\b([A-Z]{2}\s?\d{2,4}|\d{3,4})\b').firstMatch(upper);
    final gateMatch = RegExp(r'(?:GATE|بوابة|G)\s*[:\-]?\s*([A-Z]?\d{1,3})').firstMatch(upper);
    final standMatch = RegExp(r'(?:STAND|PARK|موقف|S)\s*[:\-]?\s*(\d{1,3}(?:/\d{1,2})?)').firstMatch(upper);
    final isArrival = upper.contains('ARR') || rawText.contains('وصول');
    final isCrew = upper.contains('CREW') || rawText.contains('طاقم');

    return TripRecord(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      rowNumber: nextRow,
      serviceType: isCrew ? ServiceType.crew : ServiceType.pax,
      direction: isArrival ? FlightDirection.arrival : FlightDirection.departure,
      flightNo: flightMatch?.group(1) ?? rawText.trim(),
      gateNo: gateMatch?.group(1) ?? 'A12',
      acParking: standMatch?.group(1) ?? '405',
      scheduledTimeZ: '13:45 Z',
      actualTimeZ: AirportTimeEngine.nowZulu(),
      busNo: busNo,
      messageSentLocal: DateTime.now(),
    );
  }
}

class ChecklistItemModel {
  final int sn;
  final String enTitle;
  final String arTitle;
  bool isYes;
  String bracketDetail;

  ChecklistItemModel({
    required this.sn,
    required this.enTitle,
    required this.arTitle,
    this.isYes = true,
    this.bracketDetail = '',
  });

  Map<String, dynamic> toJson() => {'sn': sn, 'isYes': isYes, 'bracketDetail': bracketDetail};
}

class ChecklistStore {
  static List<ChecklistItemModel> getApronBusOps01() => [
        ChecklistItemModel(sn: 1, enTitle: 'Scratches or damage to the glass Body', arTitle: 'خدوش أو ضرر في الهيكل'),
        ChecklistItemModel(sn: 2, enTitle: 'Scratches or damage to the glass (front / rear / side)', arTitle: 'خدوش أو ضرر في الزجاج (الأمامي / الخلفي / الجانبي)'),
        ChecklistItemModel(sn: 3, enTitle: 'Malfunction in cabin doors (passenger cabin / driver cabin)', arTitle: 'خلل في أبواب الكابينة (الركاب / كابينة السائق)'),
        ChecklistItemModel(sn: 4, enTitle: 'Malfunction in side mirrors', arTitle: 'خلل في المرايا الجانبية'),
        ChecklistItemModel(sn: 5, enTitle: 'Malfunction in safety lights', arTitle: 'خلل في إضاءة السلامة'),
        ChecklistItemModel(sn: 6, enTitle: 'Malfunction in lights (front / rear / side)', arTitle: 'خلل في الأنوار (أمامية / خلفية / جانبية)'),
        ChecklistItemModel(sn: 7, enTitle: 'Malfunction in cabin lighting (passenger / driver)', arTitle: 'خلل في إنارة كابينة (الركاب / السائق)'),
        ChecklistItemModel(sn: 8, enTitle: 'Availability of two fire extinguishers (usable / recently manufactured)', arTitle: 'توفر عدد ٢ مطفأة حريق (صالحة الاستخدام / حديثة الإنتاج)'),
        ChecklistItemModel(sn: 9, enTitle: 'Availability of a first aid kit', arTitle: 'توفر مجموعة الإسعافات الأولية'),
        ChecklistItemModel(sn: 10, enTitle: 'Availability of glass hammers for emergencies', arTitle: 'توفر مطارق الزجاج في حالات الطوارئ'),
        ChecklistItemModel(sn: 11, enTitle: 'Availability of the passenger cabin handle', arTitle: 'توفر مقابض كابينة الركاب'),
        ChecklistItemModel(sn: 12, enTitle: 'Malfunction in tires', arTitle: 'خلل في الإطارات'),
        ChecklistItemModel(sn: 13, enTitle: 'Malfunction in air conditioning (driver cabin / passenger cabin)', arTitle: 'خلل في تكييف كابينة (السائق / الركاب)'),
        ChecklistItemModel(sn: 14, enTitle: 'Malfunction in seats and floor (driver / passenger)', arTitle: 'خلل في مقاعد أو أرضية (السائق / الركاب)'),
        ChecklistItemModel(sn: 15, enTitle: 'Malfunction in (engine / gearbox)', arTitle: 'خلل في (المحرك / ناقل الحركة)'),
        ChecklistItemModel(sn: 16, enTitle: 'Malfunction in bus brakes', arTitle: 'خلل في مكابح الحافلة'),
        ChecklistItemModel(sn: 17, enTitle: 'Bus Cleanliness (interior / exterior)', arTitle: 'نظافة الحافلة (داخلية / خارجية)'),
        ChecklistItemModel(sn: 18, enTitle: 'Ramp of wheelchairs Availability integrated or external (work properly)', arTitle: 'توفر منحدر كراسي متحركة مدمج أو خارجي (يعمل بشكل صحيح)'),
      ];

  static List<ChecklistItemModel> getBigBusOps02() => [
        ChecklistItemModel(sn: 1, enTitle: 'Scratches or damage to the glass Body', arTitle: 'خدوش أو ضرر في الهيكل'),
        ChecklistItemModel(sn: 2, enTitle: 'Scratches or damage to the glass (front / rear / side)', arTitle: 'خدوش أو ضرر في الزجاج (الأمامي / الخلفي / الجانبي)'),
        ChecklistItemModel(sn: 3, enTitle: 'Malfunction in doors (driver / passenger)', arTitle: 'خلل في أبواب (السائق / الركاب)'),
        ChecklistItemModel(sn: 4, enTitle: 'Malfunction in side mirrors', arTitle: 'خلل في المرايا الجانبية'),
        ChecklistItemModel(sn: 5, enTitle: 'Malfunction in safety lights', arTitle: 'خلل في إضاءة السلامة'),
        ChecklistItemModel(sn: 6, enTitle: 'Malfunction in lights (front / rear / side)', arTitle: 'خلل في الأنوار (أمامية / خلفية / جانبية)'),
        ChecklistItemModel(sn: 7, enTitle: 'Malfunction in cabin lighting', arTitle: 'خلل في الإنارة الداخلية للمركبة'),
        ChecklistItemModel(sn: 8, enTitle: 'Fire extinguisher available (valid / recent production)', arTitle: 'توفر مطفأة حريق (صالحة الاستخدام / حديثة الإنتاج)'),
        ChecklistItemModel(sn: 9, enTitle: 'Availability of a first aid kit', arTitle: 'توفر مجموعة الإسعافات الأولية'),
        ChecklistItemModel(sn: 10, enTitle: 'Malfunction in tires', arTitle: 'خلل في الإطارات'),
        ChecklistItemModel(sn: 11, enTitle: 'Malfunction in air conditioning', arTitle: 'خلل في تكييف المركبة'),
        ChecklistItemModel(sn: 12, enTitle: 'Malfunction in seats (driver / passenger)', arTitle: 'خلل في مقاعد (السائق / الركاب)'),
        ChecklistItemModel(sn: 13, enTitle: 'Malfunction in (engine / gearbox)', arTitle: 'خلل في (المحرك / ناقل الحركة)'),
        ChecklistItemModel(sn: 14, enTitle: 'Malfunction in vehicle brakes', arTitle: 'خلل في مكابح المركبة'),
        ChecklistItemModel(sn: 15, enTitle: 'Vehicle cleanliness', arTitle: 'نظافة المركبة'),
        ChecklistItemModel(sn: 16, enTitle: 'Engine Oil (km)', arTitle: 'زيت المحرك (كم)'),
      ];
}
