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
  static Future<void> exportAndShareTripSheet({
    required List<TripRecord> trips,
    required String driverName,
    required String driverPrn,
    required String shift,
    required int busNo,
    Uint8List? driverSignatureBytes,
    bool shareDirectly = true,
  }) async {
    final pdf = pw.Document();
    final now = DateTime.now();
    final dayName = DateFormat('EEEE').format(now);
    final dateStr = DateFormat('dd/MM/yyyy').format(now);

    final departures = trips.where((t) => t.direction == FlightDirection.departure).toList();
    final arrivals = trips.where((t) => t.direction == FlightDirection.arrival).toList();
    final sigImage = driverSignatureBytes != null ? pw.MemoryImage(driverSignatureBytes) : null;

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(16),
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Center(
                child: pw.Text(
                  'SAAS - BUS DIRECTION TRIP TICKET RECORD (JED)',
                  style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('DAY: $dayName    DATE: $dateStr', style: const pw.TextStyle(fontSize: 9)),
                  pw.Text('STATION: JED    BUS NO.: $busNo', style: const pw.TextStyle(fontSize: 9)),
                ],
              ),
              pw.SizedBox(height: 5),
              pw.Center(child: pw.Text('DEPARTURE', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold))),
              _buildDepartureTable(departures),
              pw.SizedBox(height: 6),
              pw.Center(child: pw.Text('ARRIVAL', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold))),
              _buildArrivalTable(arrivals),
              pw.SizedBox(height: 6),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.7)),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Row(
                      children: [
                        pw.Text('Driver Name: $driverName  |  PRN: $driverPrn  |  SHIFT: $shift  |  Signature: ', style: const pw.TextStyle(fontSize: 8)),
                        if (sigImage != null) pw.Image(sigImage, height: 22, width: 65),
                      ],
                    ),
                    pw.Text('Supervisor Name: ______________  |  PRN: ______', style: const pw.TextStyle(fontSize: 8)),
                  ],
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('NOTE: Drivers must perform physical check of pax cabin for left behind and F.O.D after each trip. SAAS OPS 101/19 Issue#3', style: const pw.TextStyle(fontSize: 6.5)),
                  pw.Text('NOTE: ALL TIME MUST BE IN (Z) TIME', style: pw.TextStyle(fontSize: 6.5, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ],
          );
        },
      ),
    );

    final bytes = await pdf.save();
    await _deliverPdf(bytes, 'SAAS_OPS_101_19_Bus_${busNo}_${DateFormat('yyyyMMdd_HHmm').format(now)}.pdf', 'سجل رحلات الباص $busNo', shareDirectly);
  }

  static Future<void> exportAndShareChecklist({
    required BusChecklistType type,
    required List<ChecklistItemModel> items,
    required List<DamageMarker> markers,
    required String driverName,
    required String driverPrn,
    required int busNo,
    String? engineOilKm,
    Uint8List? driverSignatureBytes,
    Uint8List? leaderSignatureBytes,
    bool shareDirectly = true,
  }) async {
    final pdf = pw.Document();
    final now = DateTime.now();
    final dateStr = DateFormat('dd/MM/yyyy').format(now);
    final dayStr = DateFormat('EEEE').format(now);
    final isApron = type == BusChecklistType.apronBusOps01;
    final formCode = isApron ? 'OPS - 01' : 'OPS - 02';
    final formTitle = isApron ? 'Hand Over Checklist Apron Bus' : 'Hand Over Checklist Big Bus';

    final driverSig = driverSignatureBytes != null ? pw.MemoryImage(driverSignatureBytes) : null;
    final leaderSig = leaderSignatureBytes != null ? pw.MemoryImage(leaderSignatureBytes) : null;

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
                    child: pw.Text('SAAS', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                  ),
                  pw.Text(formTitle, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                  pw.Text(formCode, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Date: $dateStr    Day: $dayStr', style: const pw.TextStyle(fontSize: 9.5)),
                  pw.Text('Bus Number: $busNo', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                headers: ['S/N', 'ITEM DESCRIPTION', 'YES', 'NO', 'REMARKS / BRACKET DETAIL'],
                data: items.map((item) {
                  final detail = (item.sn == 16 && !isApron && engineOilKm != null)
                      ? '$engineOilKm km ${item.bracketDetail}'
                      : item.bracketDetail;
                  return [
                    '${item.sn}',
                    item.enTitle,
                    item.isYes ? 'X' : '',
                    !item.isYes ? 'X' : '',
                    detail,
                  ];
                }).toList(),
                headerStyle: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 7),
                columnWidths: {
                  0: const pw.FixedColumnWidth(24),
                  1: const pw.FlexColumnWidth(4),
                  2: const pw.FixedColumnWidth(28),
                  3: const pw.FixedColumnWidth(28),
                  4: const pw.FlexColumnWidth(2),
                },
                border: pw.TableBorder.all(width: 0.5),
              ),
              pw.SizedBox(height: 8),
              pw.Text(
                'Vehicle Body Inspection Diagram (Marked X indicates scratches/damage):',
                style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.Container(
                height: 120,
                decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
                child: pw.LayoutBuilder(
                  builder: (ctx, constraints) {
                    final w = constraints!.maxWidth;
                    final h = constraints.maxHeight;
                    return pw.Stack(
                      children: [
                        pw.CustomPaint(
                          size: PdfPoint(w, h),
                          painter: (canvas, size) {
                            canvas
                              ..setStrokeColor(PdfColors.grey700)
                              ..setLineWidth(1.0);
                            canvas.drawRect(15, h * 0.56, w * 0.42, h * 0.34);
                            canvas.drawEllipse(15 + w * 0.08, h * 0.56, 10, 10);
                            canvas.drawEllipse(15 + w * 0.34, h * 0.56, 10, 10);
                            canvas.drawRect(15, h * 0.12, w * 0.42, h * 0.34);
                            canvas.drawEllipse(15 + w * 0.08, h * 0.12, 10, 10);
                            canvas.drawEllipse(15 + w * 0.34, h * 0.12, 10, 10);
                            canvas.drawRect(w * 0.50, h * 0.56, w * 0.44, h * 0.34);
                            canvas.drawRect(w * 0.52, h * 0.12, w * 0.16, h * 0.34);
                            canvas.drawRect(w * 0.74, h * 0.12, w * 0.16, h * 0.34);
                            canvas.strokePath();
                          },
                        ),
                        ...markers.map((m) {
                          return pw.Positioned(
                            left: (m.relX * w) - 6,
                            top: (m.relY * h) - 6,
                            child: pw.Container(
                              padding: const pw.EdgeInsets.symmetric(horizontal: 2),
                              color: PdfColors.red100,
                              child: pw.Text(
                                'X ${m.note}',
                                style: pw.TextStyle(color: PdfColors.red900, fontSize: 7.5, fontWeight: pw.FontWeight.bold),
                              ),
                            ),
                          );
                        }),
                      ],
                    );
                  },
                ),
              ),
              pw.SizedBox(height: 8),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Row(
                    children: [
                      pw.Text('Driver Name: $driverName   PRN: $driverPrn   Signature: ', style: const pw.TextStyle(fontSize: 8.5)),
                      if (driverSig != null) pw.Image(driverSig, height: 24, width: 70),
                    ],
                  ),
                  pw.Row(
                    children: [
                      pw.Text('Team Leader Signature: ', style: const pw.TextStyle(fontSize: 8.5)),
                      if (leaderSig != null) pw.Image(leaderSig, height: 24, width: 70),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                'Note: In case of any damage, you must indicate it in the photo and immediately report any damage or defect to the Dispatcher or Supervisor.',
                style: const pw.TextStyle(fontSize: 7),
              ),
            ],
          );
        },
      ),
    );

    final bytes = await pdf.save();
    await _deliverPdf(bytes, 'SAAS_${formCode.replaceAll(' ', '')}_Bus_${busNo}_${DateFormat('yyyyMMdd_HHmm').format(now)}.pdf', 'قائمة فحص الباص رقم $busNo', shareDirectly);
  }

  static Future<void> _deliverPdf(Uint8List bytes, String fileName, String shareText, bool shareDirectly) async {
    if (shareDirectly) {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes);
      await Share.shareXFiles([XFile(file.path)], text: shareText);
    } else {
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    }
  }

  static pw.Widget _buildDepartureTable(List<TripRecord> list) {
    final headers = [
      'No.', 'FLIGHT NO.', 'A/C CODE', 'DEST.', 'A/C PARKING', 'GATE #',
      'ARRD LINE', 'ARRD GATE', 'START LOAD', 'RLSD TERM',
      'ARR A/C', 'OFFLOAD', 'BACK PARK', 'T.O.C PRN', 'REMARKS'
    ];
    final rows = List.generate(13, (i) {
      if (i < list.length) {
        final t = list[i];
        return [
          '${i + 1}', t.flightNo, t.acCode, t.destOrOrigin, t.acParking, t.gateNo,
          t.arrdToLineZ ?? '', t.arrdToGateZ ?? '', t.startLoadingPaxZ ?? '',
          t.rlsdFromTerminalZ ?? '', t.arrToAcZ ?? '', t.startOffloadPaxZ ?? '',
          t.backToParkingZ ?? '', t.tocPrnAndSig ?? '', t.remarks
        ];
      }
      return ['${i + 1}', '', '', '', '', '', '', '', '', '', '', '', '', '', ''];
    });
    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: rows,
      headerStyle: pw.TextStyle(fontSize: 5.5, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 6),
      cellAlignment: pw.Alignment.center,
      border: pw.TableBorder.all(width: 0.5),
    );
  }

  static pw.Widget _buildArrivalTable(List<TripRecord> list) {
    final headers = [
      'No.', 'FLIGHT NO.', 'A/C CODE', 'ORIGIN', 'A/C PARKING', 'A/C B/N',
      'DISPATCHED', 'ARRVD A/C', 'LOAD START', 'LOAD FINISH',
      'DOM/INT', 'PAX NO.', 'ARRVD GATE', 'BACK PARK', 'T.O.C PRN'
    ];
    final rows = List.generate(13, (i) {
      if (i < list.length) {
        final t = list[i];
        return [
          '${i + 1}', t.flightNo, t.acCode, t.destOrOrigin, t.acParking, '',
          t.arrdToLineZ ?? '', t.arrToAcZ ?? '', t.startLoadingPaxZ ?? '',
          t.rlsdFromTerminalZ ?? '', t.categoryDomOrInt, '${t.paxCount ?? ''}',
          t.arrdToGateZ ?? '', t.backToParkingZ ?? '', t.tocPrnAndSig ?? ''
        ];
      }
      return ['${i + 1}', '', '', '', '', '', '', '', '', '', '', '', '', '', ''];
    });
    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: rows,
      headerStyle: pw.TextStyle(fontSize: 5.5, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 6),
      cellAlignment: pw.Alignment.center,
      border: pw.TableBorder.all(width: 0.5),
    );
  }
}
