import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:signature/signature.dart';
import 'airport_engine.dart';
import 'saas_local_db.dart';
import 'saas_pdf_exporter.dart';
import 'vehicle_checklist_view.dart';

class ApronOperationsScreen extends StatefulWidget {
  const ApronOperationsScreen({super.key});

  @override
  State<ApronOperationsScreen> createState() => _ApronOperationsScreenState();
}

class _ApronOperationsScreenState extends State<ApronOperationsScreen> {
  // تكامل الجهاز: اللغة، الشاشة، التبويبات، وبيانات السائق
  Locale? _manualLocale;
  int _screenWakeMinutes = 0; // 0 = مواكب للجهاز، >0 = وقت مخصص يحدده السائق، -1 = دائم
  Timer? _wakeTimer;
  Timer? _clockTimer;
  String _zuluClock = AirportTimeEngine.nowZuluFull();
  int _selectedTabIndex = 0;

  ServiceType _activeServiceFilter = ServiceType.pax;
  FlightDirection _activeDirectionFilter = FlightDirection.departure;

  DriverProfile _driver = DriverProfile();
  List<TripRecord> _trips = [];
  bool _isLoading = true;

  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  // وحدات تحكم تبويب ملف المشغل
  final TextEditingController _driverNameCtrl = TextEditingController();
  final TextEditingController _prnCtrl = TextEditingController();
  final TextEditingController _shiftCtrl = TextEditingController();
  final TextEditingController _busNoCtrl = TextEditingController();
  final SignatureController _driverSigController = SignatureController(
    penStrokeWidth: 2.5,
    penColor: Colors.black,
    exportBackgroundColor: Colors.white,
  );

  @override
  void initState() {
    super.initState();
    _loadPersistentData();
    _startClock();
    _bindHardwareVolumeButton();
  }

  Future<void> _loadPersistentData() async {
    final profile = await SaasLocalDatabase.instance.getDriverProfile();
    final savedTrips = await SaasLocalDatabase.instance.getAllTrips();

    if (!mounted) return;
    setState(() {
      _driver = profile;
      _driverNameCtrl.text = profile.driverName;
      _prnCtrl.text = profile.prn;
      _shiftCtrl.text = profile.shift;
      _busNoCtrl.text = profile.busNo.toString();
      _trips = savedTrips;
      _isLoading = false;
    });
  }

  void _startClock() {
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _zuluClock = AirportTimeEngine.nowZuluFull());
      }
    });
  }

  /// ربط زر رفع الصوت في الجهاز لتسجيل الخطوة التالية دون النظر للشاشة
  void _bindHardwareVolumeButton() {
    try {
      FlutterVolumeController.addListener((volume) {
        if (_selectedTabIndex == 0 && _trips.isNotEmpty) {
          HapticFeedback.heavyImpact();
          _executeNextStepOnActiveTrip();
        }
      });
    } catch (_) {}
  }

  /// إبقاء الشاشة نشطة بمدة يحددها السائق بنفسه أو مواكبة إعدادات الجهاز
  Future<void> _setWakeLockPolicy(int minutes) async {
    _wakeTimer?.cancel();
    setState(() => _screenWakeMinutes = minutes);

    if (minutes == 0) {
      await WakelockPlus.disable();
    } else if (minutes == -1) {
      await WakelockPlus.enable();
    } else {
      await WakelockPlus.enable();
      _wakeTimer = Timer(Duration(minutes: minutes), () async {
        await WakelockPlus.disable();
        if (mounted) setState(() => _screenWakeMinutes = 0);
      });
    }
  }

  void _promptCustomWakeMinutes(bool isArabic) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(isArabic ? 'تحديد مدة بقاء الشاشة نشطة' : 'Set Screen Keep-On Duration'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: InputDecoration(
            labelText: isArabic ? 'أدخل عدد الدقائق (مثلاً: 45)' : 'Enter minutes (e.g. 45)',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(isArabic ? 'إلغاء' : 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final mins = int.tryParse(ctrl.text.trim());
              if (mins != null && mins > 0) {
                _setWakeLockPolicy(mins);
              }
              Navigator.pop(context);
            },
            child: Text(isArabic ? 'تفعيل' : 'Apply'),
          ),
        ],
      ),
    );
  }

  Future<void> _executeNextStepOnActiveTrip() async {
    final activeIndex = _trips.lastIndexWhere((t) => !t.isCompleted);
    if (activeIndex == -1) return;

    final trip = _trips[activeIndex];
    setState(() {
      trip.recordNextStep();
    });
    await SaasLocalDatabase.instance.upsertTrip(trip);
    HapticFeedback.mediumImpact();

    if (trip.rlsdFromTerminalZ != null && trip.arrToAcZ == null) {
      _showSnack('تنبيه سلامة (FOD): تأكد من خلو المقصورة وإغلاق الأبواب بإحكام.');
    }
  }

  Future<void> _sendControlMessage(String text) async {
    if (text.trim().isEmpty) return;
    final newTrip = TripRecord.parseControlMessage(
      text,
      _trips.length + 1,
      _driver.busNo,
      defaultService: _activeServiceFilter,
      defaultDirection: _activeDirectionFilter,
    );

    setState(() {
      _trips.add(newTrip);
      _msgController.clear();
    });
    await SaasLocalDatabase.instance.upsertTrip(newTrip);

    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _wakeTimer?.cancel();
    FlutterVolumeController.removeListener();
    WakelockPlus.disable();
    _msgController.dispose();
    _scrollController.dispose();
    _driverNameCtrl.dispose();
    _prnCtrl.dispose();
    _shiftCtrl.dispose();
    _busNoCtrl.dispose();
    _driverSigController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final systemLocale = Localizations.localeOf(context);
    final activeLocale = _manualLocale ?? systemLocale;
    final isArabic = activeLocale.languageCode == 'ar';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final activeTrip = _trips.isNotEmpty
        ? _trips.lastWhere((t) => !t.isCompleted, orElse: () => _trips.last)
        : null;

    return PopScope(
      canPop: _selectedTabIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedTabIndex != 0) {
          setState(() => _selectedTabIndex = 0);
        }
      },
      child: Directionality(
        textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          backgroundColor: isDark ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2),
          body: SafeArea(
            child: Column(
              children: [
                _buildTopHeader(isArabic),
                _buildNavigationTabs(isArabic, isDark),
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _buildTabBody(isArabic, isDark),
                ),
                if (_selectedTabIndex == 0)
                  _buildBottomActionArea(isArabic, isDark, activeTrip),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabBody(bool isArabic, bool isDark) {
    switch (_selectedTabIndex) {
      case 0:
        return _buildLiveChatWithWallpaper(isArabic, isDark);
      case 1:
        return _buildOfficialRecordsTab(isArabic, isDark);
      case 2:
        return VehicleChecklistView(driver: _driver, isArabic: isArabic);
      case 3:
      default:
        return _buildOperatorProfileTab(isArabic);
    }
  }

  /// الشريط العلوي المطابق تماماً لصورتك المعتمدة
  Widget _buildTopHeader(bool isArabic) {
    return Container(
      color: const Color(0xFF1F2C34),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.directions_bus, color: Colors.white, size: 24),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SAAS Apron | باص ${_driver.busNo}',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
                Text(
                  _zuluClock,
                  style: const TextStyle(color: Color(0xFF8696A0), fontSize: 10.5),
                ),
              ],
            ),
          ),
          // أزرار تبديل نوع الخدمة (ركاب / طاقم) والاتجاه (مغادرة / وصول)
          Column(
            children: [
              InkWell(
                onTap: () => setState(() {
                  _activeServiceFilter = _activeServiceFilter == ServiceType.pax
                      ? ServiceType.crew
                      : ServiceType.pax;
                }),
                child: _headerBadge(
                  _activeServiceFilter == ServiceType.pax ? 'ركاب ⇄' : 'طاقم ⇄',
                  const Color(0xFF005C4B),
                ),
              ),
              const SizedBox(height: 4),
              InkWell(
                onTap: () => setState(() {
                  _activeDirectionFilter =
                      _activeDirectionFilter == FlightDirection.departure
                          ? FlightDirection.arrival
                          : FlightDirection.departure;
                }),
                child: _headerBadge(
                  _activeDirectionFilter == FlightDirection.departure
                      ? 'مغادرة ⇄'
                      : 'وصول ⇄',
                  const Color(0xFF2A3942),
                ),
              ),
            ],
          ),
          const SizedBox(width: 6),
          // زر إبقاء الشاشة نشطة (مواكب للجهاز أو مدة يحددها السائق)
          PopupMenuButton<int>(
            onSelected: (val) {
              if (val == 999) {
                _promptCustomWakeMinutes(isArabic);
              } else {
                _setWakeLockPolicy(val);
              }
            },
            color: const Color(0xFF233138),
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: 0,
                  child: Text('الشاشة: تلقائي (حسب الجهاز)',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
              const PopupMenuItem(
                  value: 999,
                  child: Text('تحديد مدة بالدقائق يدوياً...',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
              const PopupMenuItem(
                  value: -1,
                  child: Text('إبقاء الشاشة: شغالة دائماً',
                      style: TextStyle(color: Colors.white, fontSize: 12))),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: _screenWakeMinutes == 0
                    ? const Color(0xFF2A3942)
                    : const Color(0xFF00A884),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _screenWakeMinutes == 0
                    ? 'الشاشة: تلقائي'
                    : (_screenWakeMinutes == -1
                        ? 'الشاشة: دائم'
                        : 'الشاشة: $_screenWakeMinutesد'),
                style: const TextStyle(color: Colors.white, fontSize: 10.5),
              ),
            ),
          ),
          const SizedBox(width: 5),
          // زر تبديل اللغة
          InkWell(
            onTap: () {
              setState(() {
                _manualLocale = isArabic ? const Locale('en') : const Locale('ar');
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF2A3942),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                isArabic ? 'عربي 🌐' : 'EN 🌐',
                style: const TextStyle(color: Colors.white, fontSize: 10.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerBadge(String label, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(label,
          style: const TextStyle(
              color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
    );
  }

  Widget _buildNavigationTabs(bool isArabic, bool isDark) {
    final tabs = isArabic
        ? ['العمليات الحية', 'السجلات الرسمية', 'فحص المركبة', 'ملف المشغل']
        : ['Live Ops', 'Official Records', 'Checklist', 'Operator'];

    return Container(
      color: isDark ? const Color(0xFF1F2C34) : Colors.white,
      child: Row(
        children: List.generate(tabs.length, (index) {
          final isSelected = _selectedTabIndex == index;
          return Expanded(
            child: InkWell(
              onTap: () => setState(() => _selectedTabIndex = index),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isSelected ? const Color(0xFF008069) : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
                child: Text(
                  tabs[index],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected
                        ? const Color(0xFF008069)
                        : (isDark ? Colors.white70 : Colors.black87),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  /// شاشة المحادثة الحية مع نقش خلفية الواتساب/المطار المطابق لصورتك تماماً
  Widget _buildLiveChatWithWallpaper(bool isArabic, bool isDark) {
    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _WhatsAppApronWallpaperPainter(isDark: isDark),
          ),
        ),
        if (_trips.isEmpty)
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1F2C34) : Colors.white.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                isArabic
                    ? 'اكتب رقم الرحلة أو رسالة الكنترول في الأسفل للبدء'
                    : 'Enter Flight Number or Control Dispatch below to start',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          )
        else
          ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(12),
            itemCount: _trips.length,
            itemBuilder: (context, index) {
              final trip = _trips[index];
              // حماية صارمة ضد الحذف أو التعديل العرضي: السحب يفتح حوار التأكيد فقط ولا يحذف مباشرة
              return Dismissible(
                key: Key(trip.id),
                direction: DismissDirection.startToEnd,
                confirmDismiss: (_) async {
                  _openProtectedEditDialog(trip, isArabic);
                  return false;
                },
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  color: const Color(0xFF008069),
                  child: const Icon(Icons.edit_note, color: Colors.white, size: 28),
                ),
                child: InkWell(
                  onLongPress: () => _openProtectedEditDialog(trip, isArabic),
                  child: trip.isCompleted
                      ? _buildCompletedSummaryCard(trip, isArabic, isDark)
                      : _buildActiveDispatchCard(trip, isArabic, isDark),
                ),
              );
            },
          ),
      ],
    );
  }

  /// البطاقة الختامية: تظهر بعد اكتمال الجدول فقط، مع التحذير في الأسفل فقط
  Widget _buildCompletedSummaryCard(TripRecord trip, bool isArabic, bool isDark) {
    final missingToc = trip.tocPrnAndSig == null || trip.tocPrnAndSig!.isEmpty;
    final localStamp = AirportTimeEngine.formatLocalMessageTimestamp(trip.messageSentLocal, isArabic);

    return Card(
      color: isDark ? const Color(0xFF1F2C34) : Colors.white,
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'اعتماد وإغلاق سجل الرحلة (الصف ${trip.rowNumber}) • ${trip.recordedFieldsCount} من 14 مسجلة',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
            ),
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton.icon(
                onPressed: () async {
                  setState(() => trip.isCompleted = false);
                  await SaasLocalDatabase.instance.upsertTrip(trip);
                },
                icon: const Icon(Icons.lock_open, size: 15),
                label: const Text('إعادة فتح السجل (Re-open Record)', style: TextStyle(fontSize: 11.5)),
              ),
            ),
            const Divider(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _checkRow('رقم الرحلة: ${trip.flightNo}', true),
                      _checkRow('موقف الطائرة: ${trip.acParking}', true),
                      _checkRow('الوصول للاصطفاف (ARRD LINE): ${trip.arrdToLineZ ?? "-"}', true),
                      _checkRow('وصول للبوابة (ARRD GATE): ${trip.arrdToGateZ ?? "-"}', true),
                      _checkRow('إغلاق الأبواب وتحرك الباص: ${trip.rlsdFromTerminalZ ?? "-"}', true),
                      _checkRow('بدء تنزيل الركاب: ${trip.startOffloadPaxZ ?? "-"}', true),
                      _checkRow(
                        missingToc
                            ? 'توقيع موظف T.O.C: [غير مسجل ⚠]'
                            : 'توقيع موظف T.O.C: ${trip.tocPrnAndSig}',
                        !missingToc,
                      ),
                      _checkRow('الملاحظات: ${trip.remarks.isEmpty ? "لا يوجد" : trip.remarks}', true),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _checkRow('كود الطائرة: ${trip.acCode}', true),
                      _checkRow('رقم البوابة: ${trip.gateNo}', true),
                      _checkRow('بدء تحميل الركاب (START LOAD): ${trip.startLoadingPaxZ ?? "-"}', true),
                      _checkRow('إغلاق الأبواب وتحرك الباص: ${trip.rlsdFromTerminalZ ?? "-"}', true),
                      _checkRow('بدء تنزيل الركاب: ${trip.startOffloadPaxZ ?? "-"}', true),
                      _checkRow('إغلاق الأبواب (BACK PARK): ${trip.backToParkingZ ?? "-"}', true),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(localStamp, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                const SizedBox(width: 4),
                const Icon(Icons.done_all, size: 15, color: Color(0xFF53BDEB)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkRow(String text, bool isOk) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isOk ? Icons.check : Icons.close,
            size: 14,
            color: isOk ? const Color(0xFF008069) : Colors.red.shade700,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                color: isOk ? null : Colors.red.shade700,
                fontWeight: isOk ? FontWeight.normal : FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveDispatchCard(TripRecord trip, bool isArabic, bool isDark) {
    final delayMin = AirportTimeEngine.calculateDelayMinutes(trip.scheduledTimeZ, trip.actualTimeZ);
    final localStamp = AirportTimeEngine.formatLocalMessageTimestamp(trip.messageSentLocal, isArabic);

    return Card(
      color: isDark ? const Color(0xFF1F2C34) : Colors.white,
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.flight_takeoff, color: Color(0xFF008069), size: 20),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'رحلة: ${trip.flightNo} (${trip.direction == FlightDirection.departure ? "مغادرة - DEPARTURE" : "وصول - ARRIVAL"})',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
              ],
            ),
            if (delayMin > 0) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.red.shade700,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '⚠ تأخير: $delayMin دقيقة • DELAY: $delayMin MIN',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text('المجدول: ${trip.scheduledTimeZ} • الفعلي: ${trip.actualTimeZ}',
                style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 4),
            Text(
              'بوابة: ${trip.gateNo} • موقف: ${trip.acParking} • الوجهة: ${trip.destOrOrigin} • الباص: ${trip.busNo}',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 6),
            const Text(
              '↔ اسحب لليمين أو اضغط مطولاً للتعديل المحمي (Swipe / Long Press to Edit)',
              style: TextStyle(fontSize: 10.5, color: Colors.grey),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(localStamp, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                const SizedBox(width: 4),
                const Icon(Icons.done_all, size: 15, color: Color(0xFF53BDEB)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActionArea(bool isArabic, bool isDark, TripRecord? activeTrip) {
    final nextStep = activeTrip != null
        ? activeTrip.getNextStepInfo(isArabic)
        : {
            'ar': 'أرسل رقم الرحلة في الأسفل لبدء التسجيل',
            'en': 'SEND FLIGHT NUMBER BELOW TO START',
          };

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      color: isDark ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: activeTrip != null ? _executeNextStepOnActiveTrip : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B5D38),
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.grey.shade600,
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.touch_app, size: 18),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          nextStep['ar']!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    nextStep['en']!,
                    style: const TextStyle(fontSize: 10, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              CircleAvatar(
                backgroundColor: const Color(0xFF008069),
                child: IconButton(
                  icon: const Icon(Icons.mic, color: Colors.white, size: 20),
                  onPressed: () => _showSnack('الإدخال الصوتي السريع جاهز عبر لوحة المفاتيح'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF2A3942) : Colors.white,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _msgController,
                          onSubmitted: _sendControlMessage,
                          decoration: const InputDecoration(
                            hintText: 'إدخال رقم الرحلة أو رسالة الكنترول... Enter Flight No',
                            border: InputBorder.none,
                            hintStyle: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.send, color: Color(0xFF008069), size: 20),
                        onPressed: () => _sendControlMessage(_msgController.text),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// نافذة تعديل محمية بالكامل لكل خانات الجدول مع تأكيد الحفظ والحذف
  void _openProtectedEditDialog(TripRecord trip, bool isArabic) {
    final flightCtrl = TextEditingController(text: trip.flightNo);
    final gateCtrl = TextEditingController(text: trip.gateNo);
    final parkCtrl = TextEditingController(text: trip.acParking);
    final destCtrl = TextEditingController(text: trip.destOrOrigin);
    final lineCtrl = TextEditingController(text: trip.arrdToLineZ ?? '');
    final arrGateCtrl = TextEditingController(text: trip.arrdToGateZ ?? '');
    final loadCtrl = TextEditingController(text: trip.startLoadingPaxZ ?? '');
    final rlsdCtrl = TextEditingController(text: trip.rlsdFromTerminalZ ?? '');
    final arrAcCtrl = TextEditingController(text: trip.arrToAcZ ?? '');
    final offloadCtrl = TextEditingController(text: trip.startOffloadPaxZ ?? '');
    final parkBackCtrl = TextEditingController(text: trip.backToParkingZ ?? '');
    final tocCtrl = TextEditingController(text: trip.tocPrnAndSig ?? '');
    final remCtrl = TextEditingController(text: trip.remarks);

    showDialog(
      context: context,
      barrierDismissible: false, // يمنع الإغلاق العرضي باللمس خارج النافذة
      builder: (_) => AlertDialog(
        title: Text(isArabic ? 'تعديل سجل الرحلة (${trip.flightNo})' : 'Edit Flight Record (${trip.flightNo})'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: flightCtrl, decoration: const InputDecoration(labelText: 'FLIGHT NO.')),
              TextField(controller: gateCtrl, decoration: const InputDecoration(labelText: 'GATE #')),
              TextField(controller: parkCtrl, decoration: const InputDecoration(labelText: 'A/C PARKING')),
              TextField(controller: destCtrl, decoration: const InputDecoration(labelText: 'DEST / ORIGIN')),
              TextField(controller: lineCtrl, decoration: const InputDecoration(labelText: 'ARRD TO LINE (Z)')),
              TextField(controller: arrGateCtrl, decoration: const InputDecoration(labelText: 'ARRD TO GATE (Z)')),
              TextField(controller: loadCtrl, decoration: const InputDecoration(labelText: 'START LOADING (Z)')),
              TextField(controller: rlsdCtrl, decoration: const InputDecoration(labelText: 'RLSD FROM TERMINAL (Z)')),
              TextField(controller: arrAcCtrl, decoration: const InputDecoration(labelText: 'ARR TO A/C (Z)')),
              TextField(controller: offloadCtrl, decoration: const InputDecoration(labelText: 'START OFFLOAD (Z)')),
              TextField(controller: parkBackCtrl, decoration: const InputDecoration(labelText: 'BACK TO PARKING (Z)')),
              TextField(controller: tocCtrl, decoration: const InputDecoration(labelText: 'T.O.C PRN & SIGNATURE')),
              TextField(controller: remCtrl, decoration: const InputDecoration(labelText: 'REMARKS')),
            ],
          ),
        ),
        actions: [
          // زر حذف مزدوج التأكيد لمنع الحذف العرضي نهائياً
          TextButton(
            onPressed: () {
              showDialog(
                context: context,
                builder: (confirmCtx) => AlertDialog(
                  title: Text(isArabic ? 'تأكيد الحذف النهائي' : 'Confirm Permanent Delete'),
                  content: Text(isArabic
                      ? 'هل أنت متأكد من حذف هذا السجل؟ لا يمكن التراجع بعد الحذف.'
                      : 'Are you sure you want to delete this record?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(confirmCtx),
                      child: Text(isArabic ? 'تراجع' : 'Cancel'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                      onPressed: () async {
                        await SaasLocalDatabase.instance.deleteTrip(trip.id);
                        setState(() => _trips.removeWhere((t) => t.id == trip.id));
                        if (confirmCtx.mounted) Navigator.pop(confirmCtx);
                        if (mounted) Navigator.pop(context);
                      },
                      child: Text(isArabic ? 'نعم، احذف' : 'Yes, Delete'),
                    ),
                  ],
                ),
              );
            },
            child: Text(isArabic ? 'حذف السجل' : 'Delete', style: const TextStyle(color: Colors.red)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(isArabic ? 'إلغاء' : 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              setState(() {
                trip.flightNo = flightCtrl.text.trim();
                trip.gateNo = gateCtrl.text.trim();
                trip.acParking = parkCtrl.text.trim();
                trip.destOrOrigin = destCtrl.text.trim();
                trip.arrdToLineZ = lineCtrl.text.trim().isEmpty ? null : lineCtrl.text.trim();
                trip.arrdToGateZ = arrGateCtrl.text.trim().isEmpty ? null : arrGateCtrl.text.trim();
                trip.startLoadingPaxZ = loadCtrl.text.trim().isEmpty ? null : loadCtrl.text.trim();
                trip.rlsdFromTerminalZ = rlsdCtrl.text.trim().isEmpty ? null : rlsdCtrl.text.trim();
                trip.arrToAcZ = arrAcCtrl.text.trim().isEmpty ? null : arrAcCtrl.text.trim();
                trip.startOffloadPaxZ = offloadCtrl.text.trim().isEmpty ? null : offloadCtrl.text.trim();
                trip.backToParkingZ = parkBackCtrl.text.trim().isEmpty ? null : parkBackCtrl.text.trim();
                trip.tocPrnAndSig = tocCtrl.text.trim().isEmpty ? null : tocCtrl.text.trim();
                trip.remarks = remCtrl.text.trim();
              });
              await SaasLocalDatabase.instance.upsertTrip(trip);
              if (mounted) Navigator.pop(context);
            },
            child: Text(isArabic ? 'حفظ التعديلات' : 'Save'),
          ),
        ],
      ),
    );
  }

  /// تبويب السجلات الرسمية المطابق لجدول شركة SAAS مع أزرار التصدير والمشاركة PDF
  Widget _buildOfficialRecordsTab(bool isArabic, bool isDark) {
    final filtered = _trips.where((t) => t.serviceType == _activeServiceFilter).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: filtered.isEmpty
                      ? null
                      : () => SaasPdfExporter.exportAndShareTripTicketPdf(
                            trips: _trips,
                            driver: _driver,
                            filterType: _activeServiceFilter,
                            shareExternally: true,
                          ),
                  icon: const Icon(Icons.share, size: 18),
                  label: Text(isArabic ? 'مشاركة الجدول PDF (واتساب)' : 'Share PDF (WhatsApp)',
                      style: const TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008069),
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: filtered.isEmpty
                      ? null
                      : () => SaasPdfExporter.exportAndShareTripTicketPdf(
                            trips: _trips,
                            driver: _driver,
                            filterType: _activeServiceFilter,
                            shareExternally: false,
                          ),
                  icon: const Icon(Icons.picture_as_pdf, size: 18),
                  label: Text(isArabic ? 'معاينة / حفظ في الأرشيف' : 'Save / Archive PDF',
                      style: const TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SingleChildScrollView(
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(const Color(0xFF1F2C34)),
                headingTextStyle: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                columns: const [
                  DataColumn(label: Text('No.')),
                  DataColumn(label: Text('DIR')),
                  DataColumn(label: Text('FLIGHT NO.')),
                  DataColumn(label: Text('A/C PARKING')),
                  DataColumn(label: Text('GATE #')),
                  DataColumn(label: Text('ARRD LINE')),
                  DataColumn(label: Text('ARRD GATE')),
                  DataColumn(label: Text('START LOAD')),
                  DataColumn(label: Text('RLSD')),
                  DataColumn(label: Text('ARR A/C')),
                  DataColumn(label: Text('OFFLOAD')),
                  DataColumn(label: Text('BACK PARK')),
                  DataColumn(label: Text('T.O.C PRN')),
                  DataColumn(label: Text('REMARKS')),
                ],
                rows: filtered.map((t) {
                  return DataRow(
                    onLongPress: () => _openProtectedEditDialog(t, isArabic),
                    cells: [
                      DataCell(Text('${t.rowNumber}')),
                      DataCell(Text(t.direction == FlightDirection.departure ? 'DEP' : 'ARR')),
                      DataCell(Text(t.flightNo)),
                      DataCell(Text(t.acParking)),
                      DataCell(Text(t.gateNo)),
                      DataCell(Text(t.arrdToLineZ ?? '-')),
                      DataCell(Text(t.arrdToGateZ ?? '-')),
                      DataCell(Text(t.startLoadingPaxZ ?? '-')),
                      DataCell(Text(t.rlsdFromTerminalZ ?? '-')),
                      DataCell(Text(t.arrToAcZ ?? '-')),
                      DataCell(Text(t.startOffloadPaxZ ?? '-')),
                      DataCell(Text(t.backToParkingZ ?? '-')),
                      DataCell(Text(t.tocPrnAndSig ?? 'ناقص',
                          style: TextStyle(
                              color: t.tocPrnAndSig == null ? Colors.red : null))),
                      DataCell(Text(t.remarks)),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// تبويب ملف المشغل والتوقيع الإلكتروني الدائم للسائق
  Widget _buildOperatorProfileTab(bool isArabic) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isArabic ? 'بيانات المشغل والتوقيع المعتمد (SAAS)' : 'Operator Profile & Official Signature',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _driverNameCtrl,
                  decoration: InputDecoration(
                    labelText: isArabic ? 'اسم السائق (Driver Name)' : 'Driver Name',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _prnCtrl,
                        decoration: const InputDecoration(
                          labelText: 'الرقم الوظيفي (PRN)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _busNoCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'رقم الباص (Bus No.)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _shiftCtrl,
                        decoration: const InputDecoration(
                          labelText: 'المناوبة (Shift)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isArabic ? 'التوقيع الإلكتروني الدائم للسائق:' : 'Driver Saved Signature:',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    TextButton(
                      onPressed: () => _driverSigController.clear(),
                      child: Text(isArabic ? 'مسح' : 'Clear'),
                    ),
                  ],
                ),
                Container(
                  height: 120,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Signature(
                      controller: _driverSigController,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: () async {
                    String? sigB64 = _driver.signatureBase64;
                    if (_driverSigController.isNotEmpty) {
                      final png = await _driverSigController.toPngBytes();
                      if (png != null) {
                        sigB64 = base64Encode(png);
                      }
                    }

                    final updated = DriverProfile(
                      driverName: _driverNameCtrl.text.trim(),
                      prn: _prnCtrl.text.trim(),
                      shift: _shiftCtrl.text.trim().isEmpty ? 'A' : _shiftCtrl.text.trim(),
                      busNo: int.tryParse(_busNoCtrl.text.trim()) ?? 53,
                      signatureBase64: sigB64,
                    );

                    await SaasLocalDatabase.instance.saveDriverProfile(updated);
                    setState(() => _driver = updated);
                    _showSnack(isArabic
                        ? 'تم حفظ بيانات المشغل والتوقيع بنجاح'
                        : 'Operator profile & signature saved');
                  },
                  icon: const Icon(Icons.save),
                  label: Text(isArabic ? 'حفظ البيانات والتوقيع' : 'Save Profile & Signature'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008069),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// رسام نقش خلفية الواتساب/المطار المطابق لصورتك المعتمدة تماماً
class _WhatsAppApronWallpaperPainter extends CustomPainter {
  final bool isDark;
  _WhatsAppApronWallpaperPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = isDark ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    final patternPaint = Paint()
      ..color = isDark
          ? Colors.white.withValues(alpha: 0.03)
          : const Color(0xFF8696A0).withValues(alpha: 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    const double step = 64.0;
    for (double y = 20; y < size.height; y += step) {
      for (double x = 20; x < size.width; x += step) {
        final index = ((x / step).round() + (y / step).round()) % 4;
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(-math.pi / 8);

        if (index == 0) {
          // أيقونة طائرة مبسطة
          canvas.drawLine(const Offset(-10, 0), const Offset(10, 0), patternPaint);
          canvas.drawLine(const Offset(0, -8), const Offset(-3, 8), patternPaint);
        } else if (index == 1) {
          // أيقونة حافلة مبسطة
          canvas.drawRRect(
            RRect.fromRectAndRadius(
                const Rect.fromLTWH(-9, -5, 18, 10), const Radius.circular(2)),
            patternPaint,
          );
        } else if (index == 2) {
          // أيقونة محادثة/رسالة
          canvas.drawRRect(
            RRect.fromRectAndRadius(
                const Rect.fromLTWH(-8, -6, 16, 11), const Radius.circular(3)),
            patternPaint,
          );
        } else {
          // أيقونة ساعة Z Time
          canvas.drawCircle(Offset.zero, 7, patternPaint);
          canvas.drawLine(Offset.zero, const Offset(0, -4), patternPaint);
          canvas.drawLine(Offset.zero, const Offset(3, 0), patternPaint);
        }
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WhatsAppApronWallpaperPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
