import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:signature/signature.dart';
import 'airport_engine.dart';
import 'saas_pdf_exporter.dart';

class VehicleChecklistView extends StatefulWidget {
  final DriverProfile driver;
  final bool isArabic;

  const VehicleChecklistView({
    super.key,
    required this.driver,
    required this.isArabic,
  });

  @override
  State<VehicleChecklistView> createState() => _VehicleChecklistViewState();
}

class _VehicleChecklistViewState extends State<VehicleChecklistView> {
  BusChecklistModel _selectedModel = BusChecklistModel.ops01ApronBus;
  late List<ChecklistItem> _items;
  final List<BusDamageMarker> _damageMarkers = [];
  final TextEditingController _oilKmController = TextEditingController();
  final TextEditingController _teamLeaderController = TextEditingController();

  final SignatureController _leaderSigController = SignatureController(
    penStrokeWidth: 2.5,
    penColor: Colors.blue.shade900,
    exportBackgroundColor: Colors.white,
  );

  @override
  void initState() {
    super.initState();
    _items = SaasChecklistTemplates.getOps01ApronBusItems();
  }

  void _switchModel(BusChecklistModel model) {
    if (_selectedModel == model) return;
    setState(() {
      _selectedModel = model;
      _items = model == BusChecklistModel.ops01ApronBus
          ? SaasChecklistTemplates.getOps01ApronBusItems()
          : SaasChecklistTemplates.getOps02BigBusItems();
    });
  }

  void _onDiagramTap(TapUpDetails details, BoxConstraints constraints) {
    final dx = (details.localPosition.dx / constraints.maxWidth).clamp(0.05, 0.95);
    final dy = (details.localPosition.dy / constraints.maxHeight).clamp(0.08, 0.92);

    final noteCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(widget.isArabic ? 'تحديد خدش أو ضرر (X)' : 'Mark Body Damage (X)'),
        content: TextField(
          controller: noteCtrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: widget.isArabic ? 'مثال: خدش الباب الأمامي الأيمن' : 'e.g. Scratch on right front door',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(widget.isArabic ? 'إلغاء' : 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              setState(() {
                _damageMarkers.add(
                  BusDamageMarker(
                    dx: dx,
                    dy: dy,
                    note: noteCtrl.text.trim().isEmpty ? 'Damage' : noteCtrl.text.trim(),
                  ),
                );
              });
              Navigator.pop(context);
            },
            child: Text(widget.isArabic ? 'تثبيت العلامة' : 'Add Mark'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportChecklist(bool shareExternally) async {
    Uint8List? leaderSigBytes;
    if (_leaderSigController.isNotEmpty) {
      leaderSigBytes = await _leaderSigController.toPngBytes();
    }

    await SaasPdfExporter.exportAndShareChecklistPdf(
      model: _selectedModel,
      items: _items,
      markers: _damageMarkers,
      driver: widget.driver,
      engineOilKm: _oilKmController.text.trim(),
      teamLeaderName: _teamLeaderController.text.trim(),
      teamLeaderSigBytes: leaderSigBytes,
      shareExternally: shareExternally,
    );
  }

  @override
  void dispose() {
    _oilKmController.dispose();
    _teamLeaderController.dispose();
    _leaderSigController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ar = widget.isArabic;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // 1. اختيار نموذج الحافلة (OPS-01 أو OPS-02)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar ? 'قائمة فحص واستلام الحافلة (SAAS Hand Over)' : 'SAAS Bus Hand Over Checklist',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                SegmentedButton<BusChecklistModel>(
                  segments: const [
                    ButtonSegment(
                      value: BusChecklistModel.ops01ApronBus,
                      label: Text('Apron Bus (OPS-01)'),
                    ),
                    ButtonSegment(
                      value: BusChecklistModel.ops02BigBus,
                      label: Text('Big Bus (OPS-02)'),
                    ),
                  ],
                  selected: {_selectedModel},
                  onSelectionChanged: (set) => _switchModel(set.first),
                ),
                if (_selectedModel == BusChecklistModel.ops02BigBus) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _oilKmController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: ar ? 'قراءة تغيير زيت المحرك (KM)' : 'Engine Oil Change Reading (KM)',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // 2. بنود الفحص الـ 18 أو الـ 16
        ..._items.map((item) {
          return Card(
            margin: const EdgeInsets.only(bottom: 6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: const Color(0xFF008069),
                        child: Text('${item.number}',
                            style: const TextStyle(color: Colors.white, fontSize: 11)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(ar ? item.titleAr : item.titleEn,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                            Text(ar ? item.titleEn : item.titleAr,
                                style: const TextStyle(fontSize: 11, color: Colors.grey)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        label: const Text('YES'),
                        selected: item.isYes,
                        selectedColor: Colors.green.shade700,
                        labelStyle: TextStyle(
                            color: item.isYes ? Colors.white : null,
                            fontWeight: FontWeight.bold,
                            fontSize: 11),
                        onSelected: (_) => setState(() => item.isYes = true),
                      ),
                      const SizedBox(width: 4),
                      ChoiceChip(
                        label: const Text('NO'),
                        selected: !item.isYes,
                        selectedColor: Colors.red.shade700,
                        labelStyle: TextStyle(
                            color: !item.isYes ? Colors.white : null,
                            fontWeight: FontWeight.bold,
                            fontSize: 11),
                        onSelected: (_) => setState(() => item.isYes = false),
                      ),
                    ],
                  ),
                  if (!item.isYes) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: item.failureDetail,
                      onChanged: (val) => item.failureDetail = val,
                      decoration: InputDecoration(
                        labelText: ar ? 'حدد الجزء المعطل أو الملاحظة' : 'Specify defective part / note',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }),
        const SizedBox(height: 10),

        // 3. مخطط رسم الخدوش التفاعلي باللمس
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      ar ? 'مخطط هيكل الحافلة (المس لتحديد الخدوش X)' : 'Bus Body Diagram (Tap to mark X)',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    if (_damageMarkers.isNotEmpty)
                      TextButton.icon(
                        onPressed: () => setState(() => _damageMarkers.removeLast()),
                        icon: const Icon(Icons.undo, size: 16),
                        label: Text(ar ? 'تراجع' : 'Undo', style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    return GestureDetector(
                      onTapUp: (details) => _onDiagramTap(details, constraints),
                      child: Container(
                        height: 160,
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1F2C34) : Colors.grey.shade100,
                          border: Border.all(color: Colors.grey.shade500, width: 1.5),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Stack(
                          children: [
                            CustomPaint(
                              size: Size(constraints.maxWidth, 160),
                              painter: _BusOutlinePainter(isDark: isDark),
                            ),
                            ..._damageMarkers.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final m = entry.value;
                              return Positioned(
                                left: (m.dx * constraints.maxWidth) - 12,
                                top: (m.dy * 160) - 12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade700,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    'X${idx + 1}',
                                    style: const TextStyle(
                                        color: Colors.white, fontWeight: FontWeight.bold, fontSize: 10),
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
                if (_damageMarkers.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _damageMarkers
                        .asMap()
                        .entries
                        .map((e) => Chip(
                              label: Text('X${e.key + 1}: ${e.value.note}', style: const TextStyle(fontSize: 11)),
                              onDeleted: () => setState(() => _damageMarkers.removeAt(e.key)),
                            ))
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 4. توقيع مشرف الفريق (Team Leader Signature) وأزرار التصدير
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _teamLeaderController,
                  decoration: InputDecoration(
                    labelText: ar ? 'اسم / رقم مشرف الفريق (Team Leader)' : 'Team Leader Name / PRN',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(ar ? 'توقيع مشرف الفريق:' : 'Team Leader Signature:',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    TextButton(
                      onPressed: () => _leaderSigController.clear(),
                      child: Text(ar ? 'مسح التوقيع' : 'Clear'),
                    ),
                  ],
                ),
                Container(
                  height: 110,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Signature(
                      controller: _leaderSigController,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _exportChecklist(true),
                        icon: const Icon(Icons.share),
                        label: Text(ar ? 'مشاركة PDF (واتساب)' : 'Share PDF'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF008069),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _exportChecklist(false),
                        icon: const Icon(Icons.print),
                        label: Text(ar ? 'معاينة / حفظ PDF' : 'Preview / Save PDF'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _BusOutlinePainter extends CustomPainter {
  final bool isDark;
  _BusOutlinePainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isDark ? Colors.white54 : Colors.black54
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width * 0.12, size.height * 0.22, size.width * 0.76, size.height * 0.56),
      const Radius.circular(14),
    );
    canvas.drawRRect(rect, paint);

    // الزجاج الأمامي والخلفي
    canvas.drawLine(
      Offset(size.width * 0.20, size.height * 0.22),
      Offset(size.width * 0.20, size.height * 0.78),
      paint,
    );
    canvas.drawLine(
      Offset(size.width * 0.80, size.height * 0.22),
      Offset(size.width * 0.80, size.height * 0.78),
      paint,
    );

    // الأبواب الجانبية
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.34, size.height * 0.22, size.width * 0.10, 6),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.56, size.height * 0.22, size.width * 0.10, 6),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.34, size.height * 0.78 - 6, size.width * 0.10, 6),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.56, size.height * 0.78 - 6, size.width * 0.10, 6),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
