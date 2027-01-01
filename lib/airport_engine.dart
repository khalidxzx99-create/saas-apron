import 'package:intl/intl.dart';

enum ServiceType { pax, crew }
enum FlightDirection { departure, arrival }
enum BusChecklistModel { ops01ApronBus, ops02BigBus }

/// محرك الوقت المزدوج: توقيت الطيران العالمي (Z Time) + التوقيت المحلي لتذييل الرسائل
class AirportTimeEngine {
  static String nowZulu() {
    final utc = DateTime.now().toUtc();
    return '${DateFormat('HH:mm').format(utc)} Z';
  }

  static String nowZuluFull() {
    final utc = DateTime.now().toUtc();
    return '${DateFormat('HH:mm:ss').format(utc)} Z • ${DateFormat('dd/MM/yyyy').format(utc)}';
  }

  /// تنسيق الوقت والتاريخ المحلي أسفل كل رسالة: أُرسلت: 02/01/2027 • 12:39 ص
  static String formatLocalMessageTimestamp(DateTime localTime, bool isArabic) {
    final datePart = DateFormat('dd/MM/yyyy').format(localTime);
    final timePart = DateFormat('hh:mm a', isArabic ? 'ar' : 'en').format(localTime);
    return isArabic ? 'أُرسلت: $datePart • $timePart' : 'Sent: $datePart • $timePart';
  }

  /// حساب التأخير بالدقائق بين الوقت المجدول والفعلي
  static int calculateDelayMinutes(String scheduledZulu, String actualZulu) {
    try {
      final sClean = scheduledZulu.replaceAll('Z', '').trim();
      final aClean = actualZulu.replaceAll('Z', '').trim();
      if (!sClean.contains(':') || !aClean.contains(':')) return 0;

      final sParts = sClean.split(':');
      final aParts = aClean.split(':');
      final sMin = int.parse(sParts[0]) * 60 + int.parse(sParts[1]);
      final aMin = int.parse(aParts[0]) * 60 + int.parse(aParts[1]);
      final diff = aMin - sMin;
      return diff > 0 ? diff : 0;
    } catch (_) {
      return 0;
    }
  }
}

/// بيانات السائق والمناوبة المعتمدة في الترويسة الرسمية لشركة SAAS
class DriverProfile {
  String driverName;
  String prn;
  String shift;
  int busNo;
  String? signatureBase64;

  DriverProfile({
    this.driverName = '',
    this.prn = '',
    this.shift = 'A',
    this.busNo = 53,
    this.signatureBase64,
  });

  Map<String, dynamic> toMap() => {
        'id': 1,
        'driverName': driverName,
        'prn': prn,
        'shift': shift,
        'busNo': busNo,
        'signatureBase64': signatureBase64,
      };

  factory DriverProfile.fromMap(Map<String, dynamic> map) => DriverProfile(
        driverName: map['driverName'] ?? '',
        prn: map['prn'] ?? '',
        shift: map['shift'] ?? 'A',
        busNo: map['busNo'] ?? 53,
        signatureBase64: map['signatureBase64'],
      );
}

/// سجل الرحلة الرسمي المطابق لنموذج SAAS OPS 101/19 (الركاب) و CREW BUS (الطاقم)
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

  // خطوات التشغيل بتوقيت Z
  String? arrdToLineZ;       // الوصول للاصطفاف
  String? arrdToGateZ;       // وصول للبوابة
  String? startLoadingPaxZ;  // بدء تحميل الركاب / الطاقم
  String? rlsdFromTerminalZ; // إغلاق الأبواب وتحرك الباص
  String? arrToAcZ;          // الوصول للطائرة
  String? startOffloadPaxZ;  // بدء تنزيل الركاب / الطاقم
  String? backToParkingZ;    // إغلاق الأبواب والعودة للموقف
  String? tocPrnAndSig;      // توقيع ورقم موظف T.O.C
  String categoryDomOrInt;   // DOM / INT
  int? paxCount;             // عدد الركاب
  String remarks;            // الملاحظات
  bool isCompleted;          // هل تم إغلاق السجل؟
  DateTime messageSentLocal; // وقت إرسال رسالة الكنترول بالتوقيت المحلي

  TripRecord({
    required this.id,
    required this.rowNumber,
    required this.serviceType,
    required this.direction,
    required this.flightNo,
    this.acCode = 'SM',
    this.destOrOrigin = 'RUH',
    this.acParking = '405',
    this.gateNo = 'A12',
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

  /// حساب البنود المسجلة من أصل 14 بنداً في صف الجدول الرسمي
  int get recordedFieldsCount {
    int count = 6;
    if (arrdToLineZ != null && arrdToLineZ!.isNotEmpty) count++;
    if (arrdToGateZ != null && arrdToGateZ!.isNotEmpty) count++;
    if (startLoadingPaxZ != null && startLoadingPaxZ!.isNotEmpty) count++;
    if (rlsdFromTerminalZ != null && rlsdFromTerminalZ!.isNotEmpty) count++;
    if (arrToAcZ != null && arrToAcZ!.isNotEmpty) count++;
    if (startOffloadPaxZ != null && startOffloadPaxZ!.isNotEmpty) count++;
    if (backToParkingZ != null && backToParkingZ!.isNotEmpty) count++;
    if (tocPrnAndSig != null && tocPrnAndSig!.isNotEmpty) count++;
    return count;
  }

  /// تحديد الخطوة التالية تلقائياً (Zero-Input Automation)
  Map<String, String> getNextStepInfo(bool isArabic) {
    if (arrdToLineZ == null || arrdToLineZ!.isEmpty) {
      return {
        'key': 'line',
        'ar': 'التالي: الوصول للاصطفاف (ARRD LINE) — اضغط للتسجيل',
        'en': 'NEXT: ARRD TO LINE — TAP TO RECORD'
      };
    }
    if (arrdToGateZ == null || arrdToGateZ!.isEmpty) {
      return {
        'key': 'gate',
        'ar': 'التالي: الوصول للبوابة (ARRD GATE) — اضغط للتسجيل',
        'en': 'NEXT: ARRD TO GATE — TAP TO RECORD'
      };
    }
    if (startLoadingPaxZ == null || startLoadingPaxZ!.isEmpty) {
      return {
        'key': 'load',
        'ar': 'التالي: بدء التحميل (START LOAD) — اضغط للتسجيل',
        'en': 'NEXT: START LOADING — TAP TO RECORD'
      };
    }
    if (rlsdFromTerminalZ == null || rlsdFromTerminalZ!.isEmpty) {
      return {
        'key': 'rlsd',
        'ar': 'التالي: إغلاق الأبواب والتحرك (RLSD) — اضغط للتسجيل',
        'en': 'NEXT: RLSD FROM TERMINAL — TAP TO RECORD'
      };
    }
    if (arrToAcZ == null || arrToAcZ!.isEmpty) {
      return {
        'key': 'ac',
        'ar': 'التالي: الوصول للطائرة (ARR TO A/C) — اضغط للتسجيل',
        'en': 'NEXT: ARR TO A/C — TAP TO RECORD'
      };
    }
    if (startOffloadPaxZ == null || startOffloadPaxZ!.isEmpty) {
      return {
        'key': 'offload',
        'ar': 'التالي: بدء التنزيل (OFFLOAD) — اضغط للتسجيل',
        'en': 'NEXT: START OFFLOAD — TAP TO RECORD'
      };
    }
    if (backToParkingZ == null || backToParkingZ!.isEmpty) {
      return {
        'key': 'park',
        'ar': 'التالي: العودة للموقف وإغلاق السجل (BACK PARK)',
        'en': 'NEXT: BACK TO PARKING & CLOSE RECORD'
      };
    }
    return {
      'key': 'done',
      'ar': 'تم إغلاق سجل الرحلة • أرسل رسالة جديدة لبدء رحلة',
      'en': 'RECORD CLOSED • SEND NEW DISPATCH'
    };
  }

  /// تنفيذ الخطوة التالية وتسجيل توقيت Z فوراً
  void recordNextStep() {
    final z = AirportTimeEngine.nowZulu();
    if (arrdToLineZ == null || arrdToLineZ!.isEmpty) {
      arrdToLineZ = z;
    } else if (arrdToGateZ == null || arrdToGateZ!.isEmpty) {
      arrdToGateZ = z;
    } else if (startLoadingPaxZ == null || startLoadingPaxZ!.isEmpty) {
      startLoadingPaxZ = z;
    } else if (rlsdFromTerminalZ == null || rlsdFromTerminalZ!.isEmpty) {
      rlsdFromTerminalZ = z;
    } else if (arrToAcZ == null || arrToAcZ!.isEmpty) {
      arrToAcZ = z;
    } else if (startOffloadPaxZ == null || startOffloadPaxZ!.isEmpty) {
      startOffloadPaxZ = z;
    } else if (backToParkingZ == null || backToParkingZ!.isEmpty) {
      backToParkingZ = z;
      isCompleted = true; // تفعيل بطاقة الاعتماد الختامية بعد اكتمال الجدول فقط
    }
  }

  /// تحليل رسالة الكنترول تلقائياً (مثلاً: "SV 252 DEP GATE A12 STAND 405 RUH")
  static TripRecord parseControlMessage(
    String rawText,
    int nextRow,
    int busNo, {
    ServiceType defaultService = ServiceType.pax,
    FlightDirection defaultDirection = FlightDirection.departure,
  }) {
    final upper = rawText.toUpperCase();
    final flightMatch = RegExp(r'([A-Z]{2}\s?\d{2,4}|\d{3,4})').firstMatch(upper);
    final gateMatch = RegExp(r'(?:GATE|بوابة|G)\s*[:\-]?\s*([A-Z]?\d{1,3})').firstMatch(upper);
    final standMatch = RegExp(r'(?:STAND|PARK|موقف|S)\s*[:\-]?\s*(\d{1,3}(?:/\d{1,2})?)').firstMatch(upper);
    final destMatch = RegExp(r'(RUH|DMM|MED|AHB|TIF|GIZ|ELQ|TUU|DXB|CAI|IST|LHR)').firstMatch(upper);

    final isArrival = upper.contains('ARR') || rawText.contains('وصول');
    final isDeparture = upper.contains('DEP') || rawText.contains('مغادرة');
    final isCrew = upper.contains('CREW') || rawText.contains('طاقم');

    return TripRecord(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      rowNumber: nextRow,
      serviceType: isCrew ? ServiceType.crew : defaultService,
      direction: isArrival
          ? FlightDirection.arrival
          : (isDeparture ? FlightDirection.departure : defaultDirection),
      flightNo: flightMatch?.group(1) ?? rawText.trim(),
      gateNo: gateMatch?.group(1) ?? 'A12',
      acParking: standMatch?.group(1) ?? '405',
      destOrOrigin: destMatch?.group(1) ?? 'RUH',
      scheduledTimeZ: AirportTimeEngine.nowZulu(),
      actualTimeZ: AirportTimeEngine.nowZulu(),
      busNo: busNo,
      messageSentLocal: DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'rowNumber': rowNumber,
        'serviceType': serviceType.index,
        'direction': direction.index,
        'flightNo': flightNo,
        'acCode': acCode,
        'destOrOrigin': destOrOrigin,
        'acParking': acParking,
        'gateNo': gateNo,
        'scheduledTimeZ': scheduledTimeZ,
        'actualTimeZ': actualTimeZ,
        'busNo': busNo,
        'arrdToLineZ': arrdToLineZ,
        'arrdToGateZ': arrdToGateZ,
        'startLoadingPaxZ': startLoadingPaxZ,
        'rlsdFromTerminalZ': rlsdFromTerminalZ,
        'arrToAcZ': arrToAcZ,
        'startOffloadPaxZ': startOffloadPaxZ,
        'backToParkingZ': backToParkingZ,
        'tocPrnAndSig': tocPrnAndSig,
        'categoryDomOrInt': categoryDomOrInt,
        'paxCount': paxCount,
        'remarks': remarks,
        'isCompleted': isCompleted ? 1 : 0,
        'messageSentLocal': messageSentLocal.toIso8601String(),
      };

  factory TripRecord.fromMap(Map<String, dynamic> map) => TripRecord(
        id: map['id'],
        rowNumber: map['rowNumber'] ?? 1,
        serviceType: ServiceType.values[map['serviceType'] ?? 0],
        direction: FlightDirection.values[map['direction'] ?? 0],
        flightNo: map['flightNo'] ?? '',
        acCode: map['acCode'] ?? 'SM',
        destOrOrigin: map['destOrOrigin'] ?? 'RUH',
        acParking: map['acParking'] ?? '405',
        gateNo: map['gateNo'] ?? 'A12',
        scheduledTimeZ: map['scheduledTimeZ'] ?? '13:45 Z',
        actualTimeZ: map['actualTimeZ'] ?? '14:03 Z',
        busNo: map['busNo'] ?? 53,
        arrdToLineZ: map['arrdToLineZ'],
        arrdToGateZ: map['arrdToGateZ'],
        startLoadingPaxZ: map['startLoadingPaxZ'],
        rlsdFromTerminalZ: map['rlsdFromTerminalZ'],
        arrToAcZ: map['arrToAcZ'],
        startOffloadPaxZ: map['startOffloadPaxZ'],
        backToParkingZ: map['backToParkingZ'],
        tocPrnAndSig: map['tocPrnAndSig'],
        categoryDomOrInt: map['categoryDomOrInt'] ?? 'INT',
        paxCount: map['paxCount'],
        remarks: map['remarks'] ?? '',
        isCompleted: (map['isCompleted'] ?? 0) == 1,
        messageSentLocal: map['messageSentLocal'] != null
            ? DateTime.parse(map['messageSentLocal'])
            : DateTime.now(),
      );
}

/// بند فحص واحد في قائمة فحص المركبات (OPS-01 / OPS-02)
class ChecklistItem {
  final int number;
  final String titleEn;
  final String titleAr;
  bool isYes;
  String failureDetail;

  ChecklistItem({
    required this.number,
    required this.titleEn,
    required this.titleAr,
    this.isYes = true,
    this.failureDetail = '',
  });
}

/// علامة خدش أو ضرر على هيكل الحافلة
class BusDamageMarker {
  final double dx; // إحداثي نسبي 0.0 -> 1.0
  final double dy; // إحداثي نسبي 0.0 -> 1.0
  final String note;

  BusDamageMarker({
    required this.dx,
    required this.dy,
    required this.note,
  });

  Map<String, dynamic> toJson() => {'dx': dx, 'dy': dy, 'note': note};

  factory BusDamageMarker.fromJson(Map<String, dynamic> json) => BusDamageMarker(
        dx: (json['dx'] as num).toDouble(),
        dy: (json['dy'] as num).toDouble(),
        note: json['note'] ?? '',
      );
}

/// بيانات قوائم الفحص الرسمية لشركة SAAS (OPS-01 و OPS-02)
class SaasChecklistTemplates {
  static List<ChecklistItem> getOps01ApronBusItems() => [
        ChecklistItem(number: 1, titleEn: 'Engine Oil / Transmission / Coolant Level (OK)', titleAr: 'مستوى زيت المحرك / القير / التبريد'),
        ChecklistItem(number: 2, titleEn: 'Driver Seat & Seat Belt (OK)', titleAr: 'مقعد السائق وحزام الأمان'),
        ChecklistItem(number: 3, titleEn: 'Horn & Reverse Alarm (OK)', titleAr: 'البوري ومنبه الرجوع للخلف'),
        ChecklistItem(number: 4, titleEn: 'Parking Brake / Foot Brake (OK)', titleAr: 'فرامل اليد والقدم'),
        ChecklistItem(number: 5, titleEn: 'Windshield & Wiper Blades (OK)', titleAr: 'الزجاج الأمامي والمساحات'),
        ChecklistItem(number: 6, titleEn: 'Interior & Exterior Mirrors (OK)', titleAr: 'المرايا الداخلية والخارجية'),
        ChecklistItem(number: 7, titleEn: 'Headlights / Tail / Brake / Signal Lights (OK)', titleAr: 'الأنوار الأمامية والخلفية والفرامل والإشارات'),
        ChecklistItem(number: 8, titleEn: 'Amber Beacon / Rotating Light (OK)', titleAr: 'الفلشر العلوي التحذيري'),
        ChecklistItem(number: 9, titleEn: 'Air Conditioning System (OK)', titleAr: 'نظام التكييف'),
        ChecklistItem(number: 10, titleEn: 'Passenger Doors & Emergency Exit (Front / Rear / Left / Right)', titleAr: 'أبواب الركاب ومخارج الطوارئ'),
        ChecklistItem(number: 11, titleEn: 'Wheel Chocks Available (OK)', titleAr: 'توفر مصدات العجلات (Chocks)'),
        ChecklistItem(number: 12, titleEn: 'Fire Extinguisher Valid & Pressurized (OK)', titleAr: 'طفاية الحريق صالحة ومضغوطة'),
        ChecklistItem(number: 13, titleEn: 'First Aid Kit Available (OK)', titleAr: 'توفر حقيبة الإسعافات الأولية'),
        ChecklistItem(number: 14, titleEn: 'Tires Condition & Air Pressure (OK)', titleAr: 'حالة الإطارات وضغط الهواء'),
        ChecklistItem(number: 15, titleEn: 'No Oil / Fuel / Air Leaks (OK)', titleAr: 'عدم وجود تسريب زيت أو وقود أو هواء'),
        ChecklistItem(number: 16, titleEn: 'Interior & Exterior Cleanliness (FOD Free)', titleAr: 'نظافة الحافلة من الداخل والخارج وخلوها من FOD'),
        ChecklistItem(number: 17, titleEn: 'Radio / Communication Device (OK)', titleAr: 'جهاز اللاسلكي والاتصال'),
        ChecklistItem(number: 18, titleEn: 'Body Condition Matches Diagram Below (OK)', titleAr: 'مطابقة هيكل الحافلة للمخطط أدناه'),
      ];

  static List<ChecklistItem> getOps02BigBusItems() => [
        ChecklistItem(number: 1, titleEn: 'Engine Oil Change Reading (KM) & Levels (OK)', titleAr: 'قراءة تغيير زيت المحرك (كم) والمستويات'),
        ChecklistItem(number: 2, titleEn: 'Driver Seat & Seat Belt (OK)', titleAr: 'مقعد السائق وحزام الأمان'),
        ChecklistItem(number: 3, titleEn: 'Horn & Reverse Alarm (OK)', titleAr: 'البوري ومنبه الرجوع للخلف'),
        ChecklistItem(number: 4, titleEn: 'Air Brakes & Parking Brake (OK)', titleAr: 'فرامل الهواء وفرامل اليد'),
        ChecklistItem(number: 5, titleEn: 'Windshield & Wiper Blades (OK)', titleAr: 'الزجاج الأمامي والمساحات'),
        ChecklistItem(number: 6, titleEn: 'Side & Rear Mirrors (OK)', titleAr: 'المرايا الجانبية والخلفية'),
        ChecklistItem(number: 7, titleEn: 'All Exterior & Interior Lights (OK)', titleAr: 'جميع الأنوار الخارجية والداخلية'),
        ChecklistItem(number: 8, titleEn: 'Amber Beacon Light (OK)', titleAr: 'الفلشر العلوي التحذيري'),
        ChecklistItem(number: 9, titleEn: 'Air Conditioning & Ventilation (OK)', titleAr: 'التكييف والتهوية'),
        ChecklistItem(number: 10, titleEn: 'Passenger & Luggage Compartment Doors (OK)', titleAr: 'أبواب الركاب ومستودع الأمتعة'),
        ChecklistItem(number: 11, titleEn: 'Wheel Chocks & Safety Triangle (OK)', titleAr: 'مصدات العجلات ومثلث السلامة'),
        ChecklistItem(number: 12, titleEn: 'Fire Extinguishers & First Aid Kit (OK)', titleAr: 'طفايات الحريق وحقيبة الإسعافات'),
        ChecklistItem(number: 13, titleEn: 'Tires & Wheel Nuts (OK)', titleAr: 'الإطارات وصواميل العجلات'),
        ChecklistItem(number: 14, titleEn: 'No Fluid or Air Leaks (OK)', titleAr: 'عدم وجود أي تسريبات'),
        ChecklistItem(number: 15, titleEn: 'Cabin & Exterior Cleanliness (OK)', titleAr: 'نظافة المقصورة والهيكل الخارجي'),
        ChecklistItem(number: 16, titleEn: 'Body Condition Matches Diagram Below (OK)', titleAr: 'مطابقة هيكل الحافلة للمخطط أدناه'),
      ];
}
