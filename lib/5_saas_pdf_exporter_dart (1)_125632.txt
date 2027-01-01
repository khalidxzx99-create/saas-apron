import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'airport_engine.dart';

class SaasPdfExporter {
  /// 1. تصدير ومشاركة سجل الرحلات الرسمي (SAAS OPS 101/19 & CREW BUS)
  static Future<void> exportAndShareTripTicketPdf({
    required List<TripRecord> trips,
    required DriverProfile driver,
    required ServiceType filterType,
    required bool shareExternally,
  }) async {
    final pdf = pw.Document();
    final filteredTrips = trips.where((t) => t.serviceType == filterType).toList();
    final dateStr = DateFormat('dd/MM/yyyy').format(DateTime.now().toUtc());

    Uint8List? driverSigBytes;
    if (driver.signatureBase64 != null && driver.signatureBase64!.isNotEmpty) {
      try {
        driverSigBytes = base64Decode(driver.signatureBase64!);
      } catch (_) {}
    }

    final title = filterType == ServiceType.pax
        ? 'SAAS BUS DIRECTION TRIP TICKET RECORD (PAX - OPS 101/19)'
        : 'SAAS CREW BUS TRIP RECORD';

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(18),
        build: (context) => [
          // ترويسة شركة SAAS
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(title, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
                    pw.SizedBox(height: 4),
                    pw.Text('Station: JED (King Abdulaziz International Airport)  |  Date (UTC): $dateStr',
                        style: const pw.TextStyle(fontSize: 9)),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Driver: ${driver.driverName.isEmpty ? "N/A" : driver.driverName}  |  PRN: ${driver.prn.isEmpty ? "N/A" : driver.prn}',
                        style: const pw.TextStyle(fontSize: 9)),
                    pw.SizedBox(height: 4),
                    pw.Text('Bus No: ${driver.busNo}  |  Shift: ${driver.shift}',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),

          // الجدول الرسمي
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 7.5, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 7.5),
            cellAlignment: pw.Alignment.center,
            headers: [
              'No.',
              'DIR',
              'FLIGHT',
              'A/C',
              'DEST/ORG',
              'STAND',
              'GATE',
              'ARRD LINE',
              'ARRD GATE',
              'START LOAD',
              'RLSD',
              'ARR A/C',
              'OFFLOAD',
              'BACK PARK',
              'T.O.C PRN',
              'REMARKS',
            ],
            data: filteredTrips.map((t) {
              return [
                '${t.rowNumber}',
                t.direction == FlightDirection.departure ? 'DEP' : 'ARR',
                t.flightNo,
                t.acCode,
                t.destOrOrigin,
                t.acParking,
                t.gateNo,
                t.arrdToLineZ ?? '-',
                t.arrdToGateZ ?? '-',
                t.startLoadingPaxZ ?? '-',
                t.rlsdFromTerminalZ ?? '-',
                t.arrToAcZ ?? '-',
                t.startOffloadPaxZ ?? '-',
                t.backToParkingZ ?? '-',
                t.tocPrnAndSig ?? 'PENDING',
                t.remarks,
              ];
            }).toList(),
          ),
          pw.SizedBox(height: 14),

          // تذييل التوقيع وقاعدة FOD
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Expanded(
                child: pw.Text(
                  'SAFETY REMINDER (FOD): Check bus interior for passenger belongings & apron area for FOD before moving.',
                  style: pw.TextStyle(fontSize: 8, fontStyle: pw.FontStyle.italic),
                ),
              ),
              pw.SizedBox(width: 20),
              pw.Column(
                children: [
                  if (driverSigBytes != null)
                    pw.Image(pw.MemoryImage(driverSigBytes), width: 90, height: 35)
                  else
                    pw.SizedBox(height: 30),
                  pw.Container(width: 120, height: 1, color: PdfColors.black),
                  pw.Text('Driver Signature', style: const pw.TextStyle(fontSize: 8)),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    final bytes = await pdf.save();
    final fileName = 'SAAS_${filterType == ServiceType.pax ? "PAX" : "CREW"}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';

    if (shareExternally) {
      await _sharePdfBytes(bytes, fileName, title);
    } else {
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    }
  }

  /// 2. تصدير ومشاركة نموذج فحص الحافلة (OPS-01 / OPS-02) مع مخطط رسم الخدوش والتواقيع
  static Future<void> exportAndShareChecklistPdf({
    required BusChecklistModel model,
    required List<ChecklistItem> items,
    required List<BusDamageMarker> markers,
    required DriverProfile driver,
    required String engineOilKm,
    required String teamLeaderName,
    required Uint8List? teamLeaderSigBytes,
    required bool shareExternally,
  }) async {
    final pdf = pw.Document();
    final dateStr = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now().toUtc());
    final formCode = model == BusChecklistModel.ops01ApronBus
        ? 'SAAS HAND OVER CHECKLIST - APRON BUS (OPS-01)'
        : 'SAAS HAND OVER CHECKLIST - BIG BUS (OPS-02)';

    Uint8List? driverSigBytes;
    if (driver.signatureBase64 != null && driver.signatureBase64!.isNotEmpty) {
      try {
        driverSigBytes = base64Decode(driver.signatureBase64!);
      } catch (_) {}
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(formCode, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Date (UTC): $dateStr Z  |  Bus No: ${driver.busNo}  |  Shift: ${driver.shift}  |  Driver: ${driver.driverName} (PRN: ${driver.prn})',
                  style: const pw.TextStyle(fontSize: 9),
                ),
                if (model == BusChecklistModel.ops02BigBus)
                  pw.Text('Engine Oil Reading (KM): ${engineOilKm.isEmpty ? "N/A" : engineOilKm}',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9)),
              ],
            ),
          ),
          pw.SizedBox(height: 8),

          // جدول بنود الفحص
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 8),
            columnWidths: {
              0: const pw.FixedColumnWidth(28),
              1: const pw.FlexColumnWidth(4),
              2: const pw.FixedColumnWidth(45),
              3: const pw.FlexColumnWidth(2),
            },
            headers: ['#', 'Inspection Item', 'Status', 'Defect / Remarks'],
            data: items.map((item) {
              return [
                '${item.number}',
                item.titleEn,
                item.isYes ? 'YES' : 'NO',
                item.isYes ? '-' : (item.failureDetail.isEmpty ? 'Defect noted' : item.failureDetail),
              ];
            }).toList(),
          ),
          pw.SizedBox(height: 12),

          // مخطط الهيكل ومواقع الخدوش
          pw.Text('Bus Body Damage Diagram (Marked X Locations):',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5)),
          pw.SizedBox(height: 6),
          pw.Container(
            height: 110,
            width: double.infinity,
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
            child: pw.Stack(
              children: [
                pw.Center(
                  child: pw.Container(
                    width: 340,
                    height: 65,
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(width: 1.5, color: PdfColors.grey700),
                      borderRadius: pw.BorderRadius.circular(8),
                    ),
                    child: pw.Center(
                      child: pw.Text('FRONT   <------   BUS BODY (TOP / SIDES)   ------>   REAR',
                          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
                    ),
                  ),
                ),
                ...markers.map((m) => pw.Positioned(
                      left: m.dx * 480,
                      top: m.dy * 95,
                      child: pw.Text('X',
                          style: pw.TextStyle(
                            color: PdfColors.red,
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 12,
                          )),
                    )),
              ],
            ),
          ),
          if (markers.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Wrap(
              spacing: 10,
              children: markers
                  .asMap()
                  .entries
                  .map((e) => pw.Text('X${e.key + 1}: ${e.value.note}', style: const pw.TextStyle(fontSize: 8)))
                  .toList(),
            ),
          ],
          pw.SizedBox(height: 16),

          // التواقيع في أسفل الصفحة
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
            children: [
              pw.Column(
                children: [
                  if (driverSigBytes != null)
                    pw.Image(pw.MemoryImage(driverSigBytes), width: 100, height: 38)
                  else
                    pw.SizedBox(height: 35),
                  pw.Container(width: 140, height: 1, color: PdfColors.black),
                  pw.Text('Driver Signature (${driver.driverName})', style: const pw.TextStyle(fontSize: 8.5)),
                ],
              ),
              pw.Column(
                children: [
                  if (teamLeaderSigBytes != null)
                    pw.Image(pw.MemoryImage(teamLeaderSigBytes), width: 100, height: 38)
                  else
                    pw.SizedBox(height: 35),
                  pw.Container(width: 140, height: 1, color: PdfColors.black),
                  pw.Text('Team Leader Signature ($teamLeaderName)', style: const pw.TextStyle(fontSize: 8.5)),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    final bytes = await pdf.save();
    final fileName = 'SAAS_Checklist_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';

    if (shareExternally) {
      await _sharePdfBytes(bytes, fileName, formCode);
    } else {
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    }
  }

  /// مشاركة الملف عبر واتساب والتطبيقات باستخدام مجلد التطبيق المؤقت الموثوق
  static Future<void> _sharePdfBytes(Uint8List bytes, String fileName, String subject) async {
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/pdf')],
      subject: subject,
      text: subject,
    );
  }
}
