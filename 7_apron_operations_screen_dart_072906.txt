// ============================================================================
// FILE: lib/apron_operations_screen.dart
// DESCRIPTION: الشاشة الرئيسية للتطبيق مطابقة للصورة المعتمدة مع نقش الخلفية
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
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
  Locale? _manualLocale;
  int _customWakeMinutes = 0;
  Timer? _wakeTimer;
  Timer? _clockTimer;
  String _zuluClock = AirportTimeEngine.nowZuluFull();
  int _selectedTabIndex = 0;

  String _driverName = 'Khalid Alghamdi';
  String _driverPrn = '2322';
  String _shift = 'Shift A';
  int _busNo = 53;
  Uint8List? _driverSigBytes;

  final List<TripRecord> _trips = [];
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final SignatureController _driverSigCtrl = SignatureController(penStrokeWidth: 2.5, penColor: Colors.black);

  @override
  void initState() {
    super.initState();
    _loadPersistedState();
    _startClock();
    _bindHardwareVolumeButton();
  }

  Future<void> _loadPersistedState() async {
    final profile = await SaasLocalDatabase.loadOperatorProfile();
    if (profile != null) {
      _driverName = (profile['driverName'] as String?) ?? _driverName;
      _driverPrn = (profile['driverPrn'] as String?) ?? _driverPrn;
      _shift = (profile['shift'] as String?) ?? _shift;
      _busNo = (profile['busNo'] as int?) ?? _busNo;
      final sigB64 = profile['signatureBase64'] as String?;
      if (sigB64 != null && sigB64.isNotEmpty) {
        _driverSigBytes = base64Decode(sigB64);
      }
    }

    final savedTrips = await SaasLocalDatabase.loadAllTrips();
    if (savedTrips.isNotEmpty) {
      setState(() => _trips.addAll(savedTrips));
    } else {
      _initDefaultDemoRows();
    }
  }

  void _initDefaultDemoRows() {
    final t1 = TripRecord(
      id: '1',
      rowNumber: 1,
      serviceType: ServiceType.pax,
      direction: FlightDirection.departure,
      flightNo: 'SV 252',
      acCode: 'SM',
      acParking: '5/5',
      gateNo: 'B2',
      arrdToLineZ: '00:02 Z',
      arrdToGateZ: '00:02 Z',
      startLoadingPaxZ: '00:02 Z',
      rlsdFromTerminalZ: '00:04 Z',
      arrToAcZ: '00:07 Z',
      startOffloadPaxZ: '00:09 Z',
      backToParkingZ: '00:15 Z',
      tocPrnAndSig: null,
      isCompleted: true,
      messageSentLocal: DateTime(2027, 1, 1, 17, 15),
    );
    final t2 = TripRecord(
      id: '2',
      rowNumber: 2,
      serviceType: ServiceType.pax,
      direction: FlightDirection.departure,
      flightNo: 'SV 252',
      acCode: 'SM',
      acParking: '405',
      gateNo: 'A12',
      destOrOrigin: 'RUH',
      scheduledTimeZ: '13:45 Z',
      actualTimeZ: '14:03 Z',
      isCompleted: false,
      messageSentLocal: DateTime(2027, 1, 1, 17, 17),
    );
    setState(() => _trips.addAll([t1, t2]));
    SaasLocalDatabase.upsertTrip(t1);
    SaasLocalDatabase.upsertTrip(t2);
  }

  void _startClock() {
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _zuluClock = AirportTimeEngine.nowZuluFull());
    });
  }

  void _bindHardwareVolumeButton() {
    FlutterVolumeController.addListener((volume) {
      HapticFeedback.heavyImpact();
      _executeNextStepOnActiveTrip();
    });
  }

  Future<void> _applyCustomWakeLock(int minutes) async {
    _wakeTimer?.cancel();
    setState(() => _customWakeMinutes = minutes);

    if (minutes <= 0) {
      await WakelockPlus.disable();
    } else {
      await WakelockPlus.enable();
      _wakeTimer = Timer(Duration(minutes: minutes), () async {
        await WakelockPlus.disable();
        if (mounted) setState(() => _customWakeMinutes = 0);
      });
    }
  }

  Future<void> _promptCustomScreenTimeout() async {
    final ctrl = TextEditingController(text: _customWakeMinutes > 0 ? '$_customWakeMinutes' : '30');
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('إعدادات انطفاء الشاشة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('الوضع الافتراضي مواكب لإعدادات الجهاز تلقائياً. يمكنك تحديد مدة استثنائية بالدقائق لإبقاء الشاشة نشطة:'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'المدة بالدقائق (0 = مواكبة الجهاز)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _applyCustomWakeLock(0);
              Navigator.pop(context);
            },
            child: const Text('مواكبة الجهاز (تلقائي)'),
          ),
          ElevatedButton(
            onPressed: () {
              final mins = int.tryParse(ctrl.text.trim()) ?? 0;
              _applyCustomWakeLock(mins);
              Navigator.pop(context);
            },
            child: const Text('تطبيق المدة'),
          ),
        ],
      ),
    );
  }

  void _executeNextStepOnActiveTrip() {
    final activeIndex = _trips.lastIndexWhere((t) => !t.isCompleted);
    if (activeIndex == -1) return;

    setState(() {
      _trips[activeIndex].recordNextStep();
    });
    SaasLocalDatabase.upsertTrip(_trips[activeIndex]);
    HapticFeedback.mediumImpact();

    if (_trips[activeIndex].rlsdFromTerminalZ != null && _trips[activeIndex].arrToAcZ == null) {
      _showSnack('تنبيه سلامة (FOD): تأكد من خلو المقصورة وإغلاق الأبواب قبل التحرك.');
    }
  }

  void _sendControlMessage(String text) {
    if (text.trim().isEmpty) return;
    final newTrip = TripRecord.parseControlMessage(text, _trips.length + 1, _busNo);
    setState(() {
      _trips.add(newTrip);
      _msgController.clear();
    });
    SaasLocalDatabase.upsertTrip(newTrip);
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

  Future<void> _confirmDeleteTrip(TripRecord trip) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('تأكيد الحذف (حماية السجلات)'),
        content: Text('هل أنت متأكد من حذف سجل الرحلة ${trip.flightNo} (الصف ${trip.rowNumber})؟ لا يمكن التراجع عن هذا الإجراء.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('نعم، احذف السجل'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await SaasLocalDatabase.deleteTripById(trip.id);
      setState(() {
        _trips.removeWhere((t) => t.id == trip.id);
        for (int i = 0; i < _trips.length; i++) {
          _trips[i].rowNumber = i + 1;
          SaasLocalDatabase.upsertTrip(_trips[i]);
        }
      });
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _wakeTimer?.cancel();
    FlutterVolumeController.removeListener();
    WakelockPlus.disable();
    _driverSigCtrl.dispose();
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
        : TripRecord(id: '0', rowNumber: 1, serviceType: ServiceType.pax, direction: FlightDirection.departure, flightNo: '---');

    final nextStep = activeTrip.getNextStepInfo(isArabic);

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
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _WhatsAppApronWallpaperPainter(isDark: isDark),
                  ),
                ),
                Column(
                  children: [
                    _buildTopHeader(isArabic, activeTrip),
                    _buildNavigationTabs(isArabic, isDark),
                    Expanded(
                      child: IndexedStack(
                        index: _selectedTabIndex,
                        children: [
                          _buildLiveChatList(isArabic, isDark),
                          _buildOfficialRecordsTab(isArabic, isDark),
                          VehicleChecklistView(
                            driverName: _driverName,
                            driverPrn: _driverPrn,
                            busNo: _busNo,
                            savedDriverSignature: _driverSigBytes,
                          ),
                          _buildOperatorTab(isArabic, isDark),
                        ],
                      ),
                    ),
                    if (_selectedTabIndex == 0) _buildBottomActionArea(isArabic, isDark, nextStep),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader(bool isArabic, TripRecord activeTrip) {
    return Container(
      color: const Color(0xFF1F2C34),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.directions_bus, color: Colors.white, size: 26),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SAAS Apron | باص $_busNo',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                ),
                Text(
                  _zuluClock,
                  style: const TextStyle(color: Color(0xFF8696A0), fontSize: 11),
                ),
              ],
            ),
          ),
          Column(
            children: [
              _headerBadge(activeTrip.serviceType == ServiceType.pax ? 'ركاب ⇄' : 'طاقم ⇄', const Color(0xFF005C4B)),
              const SizedBox(height: 4),
              _headerBadge(activeTrip.direction == FlightDirection.departure ? 'مغادرة ⇄' : 'وصول ⇄', const Color(0xFF2A3942)),
            ],
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: _promptCustomScreenTimeout,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: _customWakeMinutes == 0 ? const Color(0xFF2A3942) : const Color(0xFF00A884),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                _customWakeMinutes == 0 ? 'الشاشة: تلقائي' : 'الشاشة: $_customWakeMinutesد',
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: () => setState(() => _manualLocale = isArabic ? const Locale('en') : const Locale('ar')),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(color: const Color(0xFF2A3942), borderRadius: BorderRadius.circular(16)),
              child: Text(isArabic ? 'عربي 🌐' : 'EN 🌐', style: const TextStyle(color: Colors.white, fontSize: 11)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerBadge(String label, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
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
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: isSelected ? const Color(0xFF008069) : Colors.transparent, width: 3),
                  ),
                ),
                child: Text(
                  tabs[index],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected ? const Color(0xFF008069) : (isDark ? Colors.white70 : Colors.black87),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildLiveChatList(bool isArabic, bool isDark) {
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(12),
      itemCount: _trips.length,
      itemBuilder: (context, index) {
        final trip = _trips[index];
        return GestureDetector(
          onLongPress: () => _showMessageOptionsSheet(trip),
          child: trip.isCompleted
              ? _buildCompletedSummaryCard(trip, isArabic, isDark)
              : _buildActiveDispatchCard(trip, isArabic, isDark),
        );
      },
    );
  }

  void _showMessageOptionsSheet(TripRecord trip) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, color: Color(0xFF008069)),
              title: const Text('تعديل بيانات الرحلة أو الأوقات'),
              onTap: () {
                Navigator.pop(context);
                _openEditDialog(trip);
              },
            ),
            ListTile(
              leading: const Icon(Icons.share, color: Colors.blue),
              title: const Text('مشاركة / إرسال الجدول الرسمي PDF (واتساب / قروب / أرشيف)'),
              onTap: () {
                Navigator.pop(context);
                SaasPdfExporter.exportAndShareTripSheet(
                  trips: _trips,
                  driverName: _driverName,
                  driverPrn: _driverPrn,
                  shift: _shift,
                  busNo: _busNo,
                  driverSignatureBytes: _driverSigBytes,
                  shareDirectly: true,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('حذف السجل (يتطلب تأكيد)'),
              onTap: () {
                Navigator.pop(context);
                _confirmDeleteTrip(trip);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompletedSummaryCard(TripRecord trip, bool isArabic, bool isDark) {
    final missingToc = trip.tocPrnAndSig == null || trip.tocPrnAndSig!.isEmpty;
    final localStamp = AirportTimeEngine.formatLocalMessageTimestamp(trip.messageSentLocal, isArabic);

    return Card(
      color: isDark ? const Color(0xFF1F2C34) : Colors.white,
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
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton.icon(
                onPressed: () {
                  setState(() => trip.isCompleted = false);
                  SaasLocalDatabase.upsertTrip(trip);
                },
                icon: const Icon(Icons.lock_open, size: 16),
                label: const Text('إعادة فتح السجل (Re-open Record)', style: TextStyle(fontSize: 12)),
              ),
            ),
            const Divider(height: 18),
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
                        missingToc ? 'توقيع موظف T.O.C: [غير مسجل ⚠]' : 'توقيع موظف T.O.C: ${trip.tocPrnAndSig}',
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
          Icon(isOk ? Icons.check : Icons.close, size: 14, color: isOk ? const Color(0xFF008069) : Colors.red.shade700),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11.5, color: isOk ? null : Colors.red.shade700, fontWeight: isOk ? FontWeight.normal : FontWeight.bold),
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
                Text(
                  'رحلة: ${trip.flightNo} (${trip.direction == FlightDirection.departure ? "مغادرة - DEPARTURE" : "وصول - ARRIVAL"})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
              ],
            ),
            if (delayMin > 0) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: Colors.red.shade700, borderRadius: BorderRadius.circular(4)),
                child: Text(
                  '⚠ تأخير: $delayMin دقيقة • DELAY: $delayMin MIN',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text('المجدول: ${trip.scheduledTimeZ} • الفعلي: ${trip.actualTimeZ}', style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 4),
            Text(
              'بوابة: ${trip.gateNo} • موقف: ${trip.acParking} • الوجهة: ${trip.destOrOrigin} • الباص: ${trip.busNo}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 6),
            const Text('اضغط مطولاً على الرسالة للتعديل أو المشاركة أو الحذف الآمن', style: TextStyle(fontSize: 11, color: Colors.grey)),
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

  Widget _buildBottomActionArea(bool isArabic, bool isDark, Map<String, String> nextStep) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      color: Colors.transparent,
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _executeNextStepOnActiveTrip,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B5D38),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.touch_app, size: 18),
                      const SizedBox(width: 6),
                      Text(nextStep['ar']!, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    ],
                  ),
                  Text(nextStep['en']!, style: const TextStyle(fontSize: 10.5, color: Colors.white70)),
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
                  icon: const Icon(Icons.share, color: Colors.white, size: 20),
                  tooltip: 'مشاركة الجدول PDF',
                  onPressed: () => SaasPdfExporter.exportAndShareTripSheet(
                    trips: _trips,
                    driverName: _driverName,
                    driverPrn: _driverPrn,
                    shift: _shift,
                    busNo: _busNo,
                    driverSignatureBytes: _driverSigBytes,
                    shareDirectly: true,
                  ),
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
                            hintStyle: TextStyle(fontSize: 12.5),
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

  Widget _buildOfficialRecordsTab(bool isArabic, bool isDark) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => SaasPdfExporter.exportAndShareTripSheet(
                    trips: _trips,
                    driverName: _driverName,
                    driverPrn: _driverPrn,
                    shift: _shift,
                    busNo: _busNo,
                    driverSignatureBytes: _driverSigBytes,
                    shareDirectly: true,
                  ),
                  icon: const Icon(Icons.share),
                  label: const Text('إرسال ومشاركة (واتساب / قروب / حفظ)'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF008069), foregroundColor: Colors.white),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => SaasPdfExporter.exportAndShareTripSheet(
                  trips: _trips,
                  driverName: _driverName,
                  driverPrn: _driverPrn,
                  shift: _shift,
                  busNo: _busNo,
                  driverSignatureBytes: _driverSigBytes,
                  shareDirectly: false,
                ),
                icon: const Icon(Icons.print),
                label: const Text('طباعة / PDF'),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: isDark ? const Color(0xFF1F2C34).withValues(alpha: 0.92) : Colors.white.withValues(alpha: 0.92),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SingleChildScrollView(
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(const Color(0xFF1F2C34)),
                  headingTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                  columns: const [
                    DataColumn(label: Text('No.')),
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
                    DataColumn(label: Text('تعديل')),
                  ],
                  rows: _trips.map((t) {
                    return DataRow(cells: [
                      DataCell(Text('${t.rowNumber}')),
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
                      DataCell(Text(t.tocPrnAndSig ?? 'ناقص', style: TextStyle(color: t.tocPrnAndSig == null ? Colors.red : null))),
                      DataCell(IconButton(icon: const Icon(Icons.edit, size: 18), onPressed: () => _openEditDialog(t))),
                    ]);
                  }).toList(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOperatorTab(bool isArabic, bool isDark) {
    return Container(
      color: isDark ? const Color(0xFF0B141A).withValues(alpha: 0.92) : Colors.white.withValues(alpha: 0.92),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextFormField(
            initialValue: _driverName,
            decoration: const InputDecoration(labelText: 'اسم السائق (Driver Name)', border: OutlineInputBorder()),
            onChanged: (v) => _driverName = v,
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: _driverPrn,
            decoration: const InputDecoration(labelText: 'الرقم الوظيفي (PRN)', border: OutlineInputBorder()),
            onChanged: (v) => _driverPrn = v,
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: _shift,
            decoration: const InputDecoration(labelText: 'الوردية (Shift)', border: OutlineInputBorder()),
            onChanged: (v) => _shift = v,
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: '$_busNo',
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'رقم الحافلة (Bus No.)', border: OutlineInputBorder()),
            onChanged: (v) => _busNo = int.tryParse(v) ?? _busNo,
          ),
          const SizedBox(height: 16),
          const Text('التوقيع الإلكتروني المعتمد للسائق (يُدرج تلقائياً في الجداول وقوائم الفحص):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          Container(
            height: 110,
            decoration: BoxDecoration(border: Border.all(color: Colors.grey), color: Colors.white),
            child: Signature(controller: _driverSigCtrl, backgroundColor: Colors.white),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(onPressed: () => _driverSigCtrl.clear(), child: const Text('مسح التوقيع')),
              ElevatedButton.icon(
                onPressed: () async {
                  if (_driverSigCtrl.isNotEmpty) {
                    _driverSigBytes = await _driverSigCtrl.toPngBytes();
                  }
                  await SaasLocalDatabase.saveOperatorProfile(
                    driverName: _driverName,
                    driverPrn: _driverPrn,
                    shift: _shift,
                    busNo: _busNo,
                    signatureBase64: _driverSigBytes != null ? base64Encode(_driverSigBytes!) : null,
                  );
                  setState(() {});
                  _showSnack('تم حفظ بيانات السائق والتوقيع الإلكتروني في قاعدة البيانات بنجاح');
                },
                icon: const Icon(Icons.save),
                label: const Text('حفظ الملف والتوقيع'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openEditDialog(TripRecord trip) {
    final flightCtrl = TextEditingController(text: trip.flightNo);
    final gateCtrl = TextEditingController(text: trip.gateNo);
    final parkCtrl = TextEditingController(text: trip.acParking);
    final lineCtrl = TextEditingController(text: trip.arrdToLineZ ?? '');
    final gateTimeCtrl = TextEditingController(text: trip.arrdToGateZ ?? '');
    final loadCtrl = TextEditingController(text: trip.startLoadingPaxZ ?? '');
    final rlsdCtrl = TextEditingController(text: trip.rlsdFromTerminalZ ?? '');
    final tocCtrl = TextEditingController(text: trip.tocPrnAndSig ?? '');
    final remCtrl = TextEditingController(text: trip.remarks);

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('تعديل شامل للسجل (الصف ${trip.rowNumber})'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: flightCtrl, decoration: const InputDecoration(labelText: 'رقم الرحلة (FLIGHT NO.)')),
              TextField(controller: gateCtrl, decoration: const InputDecoration(labelText: 'رقم البوابة (GATE #)')),
              TextField(controller: parkCtrl, decoration: const InputDecoration(labelText: 'موقف الطائرة (A/C PARKING)')),
              TextField(controller: lineCtrl, decoration: const InputDecoration(labelText: 'ARRD TO LINE (Z)')),
              TextField(controller: gateTimeCtrl, decoration: const InputDecoration(labelText: 'ARRD TO GATE (Z)')),
              TextField(controller: loadCtrl, decoration: const InputDecoration(labelText: 'START LOADING (Z)')),
              TextField(controller: rlsdCtrl, decoration: const InputDecoration(labelText: 'RLSD FROM TERMINAL (Z)')),
              TextField(controller: tocCtrl, decoration: const InputDecoration(labelText: 'توقيع ورقم موظف T.O.C (PRN)')),
              TextField(controller: remCtrl, decoration: const InputDecoration(labelText: 'الملاحظات (REMARKS)')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          ElevatedButton(
            onPressed: () {
              setState(() {
                trip.flightNo = flightCtrl.text.trim();
                trip.gateNo = gateCtrl.text.trim();
                trip.acParking = parkCtrl.text.trim();
                trip.arrdToLineZ = lineCtrl.text.trim().isEmpty ? null : lineCtrl.text.trim();
                trip.arrdToGateZ = gateTimeCtrl.text.trim().isEmpty ? null : gateTimeCtrl.text.trim();
                trip.startLoadingPaxZ = loadCtrl.text.trim().isEmpty ? null : loadCtrl.text.trim();
                trip.rlsdFromTerminalZ = rlsdCtrl.text.trim().isEmpty ? null : rlsdCtrl.text.trim();
                trip.tocPrnAndSig = tocCtrl.text.trim().isEmpty ? null : tocCtrl.text.trim();
                trip.remarks = remCtrl.text.trim();
              });
              SaasLocalDatabase.upsertTrip(trip);
              Navigator.pop(context);
            },
            child: const Text('حفظ التعديلات'),
          ),
        ],
      ),
    );
  }
}

class _WhatsAppApronWallpaperPainter extends CustomPainter {
  final bool isDark;
  _WhatsAppApronWallpaperPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isDark
          ? Colors.white.withValues(alpha: 0.035)
          : const Color(0xFFD5CEC2).withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    const step = 68.0;
    for (double y = 16; y < size.height; y += step) {
      for (double x = 16; x < size.width; x += step) {
        final idx = ((x ~/ step) + (y ~/ step)) % 4;
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate((idx - 1.5) * 0.25);

        if (idx == 0) {
          final path = Path()
            ..moveTo(-10, 0)
            ..lineTo(10, 0)
            ..moveTo(0, -9)
            ..lineTo(3, 0)
            ..lineTo(0, 9)
            ..moveTo(-8, -4)
            ..lineTo(-6, 0)
            ..lineTo(-8, 4);
          canvas.drawPath(path, paint);
        } else if (idx == 1) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(const Rect.fromLTWH(-10, -6, 20, 11), const Radius.circular(2)),
            paint,
          );
          canvas.drawCircle(const Offset(-5, 6), 2, paint);
          canvas.drawCircle(const Offset(5, 6), 2, paint);
        } else if (idx == 2) {
          canvas.drawCircle(Offset.zero, 8, paint);
          canvas.drawLine(Offset.zero, const Offset(0, -5), paint);
          canvas.drawLine(Offset.zero, const Offset(4, 0), paint);
        } else {
          canvas.drawCircle(const Offset(0, -2), 5, paint);
          canvas.drawLine(const Offset(0, 3), const Offset(0, 9), paint);
          canvas.drawArc(
            Rect.fromCircle(center: Offset.zero, radius: 11),
            0,
            math.pi * 0.6,
            false,
            paint,
          );
        }
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WhatsAppApronWallpaperPainter oldDelegate) => oldDelegate.isDark != isDark;
}
