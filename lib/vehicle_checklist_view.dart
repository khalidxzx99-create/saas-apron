import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:signature/signature.dart';
import 'airport_engine.dart';
import 'saas_pdf_exporter.dart';

class VehicleChecklistView extends StatefulWidget {
  final String driverName;
  final String driverPrn;
  final int busNo;
  final Uint8List? savedDriverSignature;

  const VehicleChecklistView({
    super.key,
    required this.driverName,
    required this.driverPrn,
    required this.busNo,
    this.savedDriverSignature,
  });

  @override
  State<VehicleChecklistView> createState() => _VehicleChecklistViewState();
}

class _VehicleChecklistViewState extends State<VehicleChecklistView> {
  BusChecklistType _selectedType = BusChecklistType.apronBusOps01;
  late List<ChecklistItemModel> _items;
  final List<DamageMarker> _markers = [];
  final TextEditingController _oilKmController = TextEditingController();
  final SignatureController _leaderSigCtrl = SignatureController(penStrokeWidth: 2.5, penColor: Colors.blue.shade900);

  @override
  void initState() {
    super.initState();
    _items = ChecklistStore.getApronBusOps01();
  }

  void _switchFormType(BusChecklistType type) {
    setState(() {
      _selectedType = type;
      _items = type == BusChecklistType.apronBusOps01
          ? ChecklistStore.getApronBusOps01()
          : ChecklistStore.getBigBusOps02();
    });
  }

  Future<void> _addDamageMarkerAt(Offset localPos, Size boxSize) async {
    final noteCtrl = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('تحديد خدش أو ضرر على هيكل الحافلة'),
        content: TextField(
          controller: noteCtrl,
          decoration: const InputDecoration(
            labelText: 'وصف الضرر (مثال: خدش باب أمامي، كسر مرآة)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(context, noteCtrl.text.trim()), child: const Text('تثبيت العلامة X')),
        ],
      ),
    );
    if (note != null) {
      setState(() {
        _markers.add(
          DamageMarker(
            relX: (localPos.dx / boxSize.width).clamp(0.02, 0.98),
            relY: (localPos.dy / boxSize.height).clamp(0.02, 0.98),
            note: note,
          ),
        );
      });
    }
  }

  Future<void> _exportChecklistPdf(bool shareDirectly) async {
    final leaderBytes = _leaderSigCtrl.isNotEmpty ? await _leaderSigCtrl.toPngBytes() : null;
    await SaasPdfExporter.exportAndShareChecklist(
      type: _selectedType,
      items: _items,
      markers: _markers,
      driverName: widget.driverName,
      driverPrn: widget.driverPrn,
      busNo: widget.busNo,
      engineOilKm: _oilKmController.text.trim(),
      driverSignatureBytes: widget.savedDriverSignature,
      leaderSignatureBytes: leaderBytes,
      shareDirectly: shareDirectly,
    );
  }

  @override
  void dispose() {
    _oilKmController.dispose();
    _leaderSigCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isApron = _selectedType == BusChecklistType.apronBusOps01;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      color: isDark ? const Color(0xFF0B141A).withValues(alpha: 0.92) : Colors.white.withValues(alpha: 0.92),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SegmentedButton<BusChecklistType>(
            segments: const [
              ButtonSegment(value: BusChecklistType.apronBusOps01, label: Text('Apron Bus (OPS-01)')),
              ButtonSegment(value: BusChecklistType.bigBusOps02, label: Text('Big Bus (OPS-02)')),
            ],
            selected: {_selectedType},
            onSelectionChanged: (v) => _switchFormType(v.first),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _exportChecklistPdf(true),
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة الفحص PDF (واتساب / قروب / حفظ)'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF008069), foregroundColor: Colors.white),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _exportChecklistPdf(false),
                icon: const Icon(Icons.print),
                label: const Text('طباعة'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text('مخطط هيكل الحافلة (اضغط على أي مكان في الرسم لتحديد خدش أو ضرر X):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, 180);
              return GestureDetector(
                onTapDown: (details) => _addDamageMarkerAt(details.localPosition, size),
                child: Container(
                  width: size.width,
                  height: size.height,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: Colors.grey.shade600, width: 1.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Stack(
                    children: [
                      CustomPaint(size: size, painter: _BusBlueprintPainter()),
                      ..._markers.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final m = entry.value;
                        return Positioned(
                          left: (m.relX * size.width) - 12,
                          top: (m.relY * size.height) - 12,
                          child: GestureDetector(
                            onLongPress: () => setState(() => _markers.removeAt(idx)),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              decoration: BoxDecoration(color: Colors.red.shade700, borderRadius: BorderRadius.circular(4)),
                              child: Text('X ${m.note}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              );
            },
          ),
          if (_markers.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _markers.clear()),
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('مسح علامات الخدوش', style: TextStyle(fontSize: 12)),
              ),
            ),
          const SizedBox(height: 8),
          if (!isApron)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: _oilKmController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'قراءة زيت المحرك (Engine Oil - km)', border: OutlineInputBorder()),
              ),
            ),
          ..._items.map((item) => Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('${item.sn}. ${item.arTitle}\n${item.enTitle}', style: const TextStyle(fontSize: 12)),
                          ),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(value: true, label: Text('YES')),
                              ButtonSegment(value: false, label: Text('NO')),
                            ],
                            selected: {item.isYes},
                            onSelectionChanged: (v) => setState(() => item.isYes = v.first),
                          ),
                        ],
                      ),
                      if (!item.isYes)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: TextFormField(
                            initialValue: item.bracketDetail,
                            decoration: const InputDecoration(
                              isDense: true,
                              labelText: 'حدد العنصر المعطل داخل الأقواس (مثال: الباب الأمامي / اليدوي)',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (val) => item.bracketDetail = val,
                          ),
                        ),
                    ],
                  ),
                ),
              )),
          const SizedBox(height: 10),
          const Text('توقيع مشرف الفريق (Team Leader Signature):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          const SizedBox(height: 4),
          Container(
            height: 90,
            decoration: BoxDecoration(border: Border.all(color: Colors.grey), color: Colors.white),
            child: Signature(controller: _leaderSigCtrl, backgroundColor: Colors.white),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => _leaderSigCtrl.clear(), child: const Text('مسح توقيع المشرف')),
          ),
        ],
      ),
    );
  }
}

class _BusBlueprintPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.blueGrey.shade700
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final w = size.width;
    final h = size.height;

    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(10, 10, w * 0.44, h * 0.36), const Radius.circular(6)), paint);
    canvas.drawCircle(Offset(10 + w * 0.09, 10 + h * 0.36), 9, paint);
    canvas.drawCircle(Offset(10 + w * 0.35, 10 + h * 0.36), 9, paint);

    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(10, h * 0.54, w * 0.44, h * 0.36), const Radius.circular(6)), paint);
    canvas.drawCircle(Offset(10 + w * 0.09, h * 0.90), 9, paint);
    canvas.drawCircle(Offset(10 + w * 0.35, h * 0.90), 9, paint);

    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.50, 10, w * 0.46, h * 0.36), const Radius.circular(6)), paint);

    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.52, h * 0.54, w * 0.18, h * 0.36), const Radius.circular(4)), paint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.75, h * 0.54, w * 0.18, h * 0.36), const Radius.circular(4)), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
