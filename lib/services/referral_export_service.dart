import 'dart:io';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/user_model.dart';
import 'data_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// ReferralExportService — export Excel des PARRAINS UTILISATEURS.
//
// Un parrain = un utilisateur dont le code personnel (myReferralCode) a été
// saisi par au moins un filleul (champ sponsorCode à l'inscription).
// Le jour du parrainage = date d'inscription du filleul (createdAt).
// Codes comparés sans tenir compte des majuscules ni des espaces.
//
// Feuilles :
//   • Résumé      : 1 ligne par parrain — aujourd'hui / cette semaine
//                   (lundi → aujourd'hui) / ce mois / total
//   • Par jour    : 60 derniers jours (colonnes)
//   • Par semaine : 26 dernières semaines (semaines du lundi)
//   • Par mois    : du 1er parrainage jusqu'au mois courant
// ─────────────────────────────────────────────────────────────────────────────
class ReferralExportService {
  ReferralExportService._();

  static const int _daysWindow = 60;
  static const int _weeksWindow = 26;

  /// Construit le fichier et le télécharge (web) ou ouvre la feuille de
  /// partage (Android/iOS). Retourne le nombre de parrains exportés.
  ///
  /// [date] : date de référence choisie par l'admin (défaut : aujourd'hui).
  /// Colonnes « jour / semaine / mois » et feuilles par période calculées par
  /// rapport à ce jour ; les filleuls inscrits APRÈS ce jour sont ignorés
  /// (le fichier montre la situation « au » jour choisi).
  static Future<int> export(DataService ds, {DateTime? date}) async {
    final users = await ds.getReferralUsersLight();
    final generatedAt = DateTime.now();
    final ref = date ?? generatedAt;
    final refDay = DateTime(ref.year, ref.month, ref.day);
    final rows = _buildRows(users, refDay.add(const Duration(days: 1)));
    final excel = _buildWorkbook(rows, refDay, generatedAt);
    final fileName = 'parrains_au_${_stamp(refDay).split('_').first}'
        '_${_stamp(generatedAt)}.xlsx';

    if (kIsWeb) {
      excel.save(fileName: fileName); // déclenche le téléchargement navigateur
      return rows.length;
    }

    final bytes = excel.encode();
    if (bytes == null) throw StateError('Encodage Excel impossible');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(
      files: [
        XFile(file.path,
            name: fileName,
            mimeType:
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
      ],
      subject: 'Parrains ImmoZone',
    ));
    return rows.length;
  }

  // ── Agrégation ─────────────────────────────────────────────────────────────

  static String _norm(String? code) =>
      (code ?? '').replaceAll(RegExp(r'\s+'), '').toUpperCase();

  static List<_ParrainRow> _buildRows(List<UserModel> users, DateTime cutoff) {
    final byCode = <String, _ParrainRow>{};
    for (final u in users) {
      final code = _norm(u.myReferralCode);
      if (code.isEmpty) continue;
      byCode.putIfAbsent(code, () => _ParrainRow(u, code));
    }
    for (final u in users) {
      final code = _norm(u.sponsorCode);
      if (code.isEmpty) continue;
      final parrain = byCode[code];
      if (parrain == null || parrain.user.id == u.id) continue;
      if (!u.createdAt.isBefore(cutoff)) continue; // après le jour choisi
      parrain.filleulDates.add(u.createdAt);
    }
    final rows = byCode.values.where((r) => r.filleulDates.isNotEmpty).toList()
      ..sort((a, b) {
        final c = b.filleulDates.length.compareTo(a.filleulDates.length);
        return c != 0 ? c : a.user.name.compareTo(b.user.name);
      });
    return rows;
  }

  // ── Classeur ──────────────────────────────────────────────────────────────

  static xl.Excel _buildWorkbook(
      List<_ParrainRow> rows, DateTime refDay, DateTime generatedAt) {
    final excel = xl.Excel.createExcel();
    final defaultSheet = excel.getDefaultSheet() ?? 'Sheet1';
    excel.rename(defaultSheet, 'Résumé');
    excel.setDefaultSheet('Résumé');

    final today = refDay;
    final weekStart = today.subtract(Duration(days: today.weekday - 1));
    final monthStart = DateTime(today.year, today.month, 1);
    final isToday = _sameDay(refDay, generatedAt);

    // Résumé
    final resume = excel['Résumé'];
    _header(resume, [
      'Parrain', 'Téléphone', 'Code',
      isToday ? "Aujourd'hui" : 'Le ${_fmtDay(refDay)}',
      isToday ? 'Cette semaine' : 'Semaine du ${_fmtDay(weekStart)}',
      isToday
          ? 'Ce mois'
          : 'Mois ${today.month.toString().padLeft(2, '0')}/${today.year}',
      isToday ? 'Total' : 'Total au ${_fmtDay(refDay)}',
    ]);
    for (final r in rows) {
      final d = r.filleulDates;
      resume.appendRow([
        xl.TextCellValue(r.user.name),
        xl.TextCellValue(r.user.phone),
        xl.TextCellValue(r.code),
        xl.IntCellValue(d.where((x) => !x.isBefore(today)).length),
        xl.IntCellValue(d.where((x) => !x.isBefore(weekStart)).length),
        xl.IntCellValue(d.where((x) => !x.isBefore(monthStart)).length),
        xl.IntCellValue(d.length),
      ]);
    }
    resume.appendRow([]);
    resume.appendRow([
      xl.TextCellValue('Situation au ${_fmtDay(refDay)} — semaine = du lundi '
          'au ${_fmtDay(refDay)}, mois = du 1er au ${_fmtDay(refDay)}'),
    ]);
    resume.appendRow([
      xl.TextCellValue('Généré le ${_fmtDay(generatedAt)} '
          '${generatedAt.hour.toString().padLeft(2, '0')}:'
          '${generatedAt.minute.toString().padLeft(2, '0')}'),
    ]);
    _widths(resume, isToday
        ? [28, 18, 16, 13, 15, 11, 9]
        : [28, 18, 16, 15, 22, 15, 18]);

    // Par jour
    final days = [
      for (int i = _daysWindow - 1; i >= 0; i--)
        today.subtract(Duration(days: i)),
    ];
    _periodSheet(excel, 'Par jour', rows,
        labels: days.map(_fmtDay).toList(),
        keyOf: (dt) => DateTime(dt.year, dt.month, dt.day),
        keys: days);

    // Par semaine (semaines commençant le lundi)
    final weeks = [
      for (int i = _weeksWindow - 1; i >= 0; i--)
        weekStart.subtract(Duration(days: 7 * i)),
    ];
    _periodSheet(excel, 'Par semaine', rows,
        labels: weeks.map((w) => 'Sem. ${_fmtDay(w)}').toList(),
        keyOf: (dt) {
          final d = DateTime(dt.year, dt.month, dt.day);
          return d.subtract(Duration(days: d.weekday - 1));
        },
        keys: weeks);

    // Par mois (du premier parrainage au mois courant)
    DateTime first = monthStart;
    for (final r in rows) {
      for (final d in r.filleulDates) {
        if (d.isBefore(first)) first = DateTime(d.year, d.month, 1);
      }
    }
    final months = <DateTime>[];
    for (var m = DateTime(first.year, first.month, 1);
        !m.isAfter(monthStart);
        m = DateTime(m.year, m.month + 1, 1)) {
      months.add(m);
    }
    _periodSheet(excel, 'Par mois', rows,
        labels: months
            .map((m) => '${m.month.toString().padLeft(2, '0')}/${m.year}')
            .toList(),
        keyOf: (dt) => DateTime(dt.year, dt.month, 1),
        keys: months);

    return excel;
  }

  /// Feuille « parrains en lignes × périodes en colonnes » + total période.
  static void _periodSheet(
    xl.Excel excel,
    String name,
    List<_ParrainRow> rows, {
    required List<String> labels,
    required List<DateTime> keys,
    required DateTime Function(DateTime) keyOf,
  }) {
    final sheet = excel[name];
    _header(sheet, ['Parrain', 'Code', ...labels, 'Total période']);
    final index = {for (int i = 0; i < keys.length; i++) keys[i]: i};
    for (final r in rows) {
      final counts = List<int>.filled(keys.length, 0);
      for (final d in r.filleulDates) {
        final i = index[keyOf(d)];
        if (i != null) counts[i]++;
      }
      sheet.appendRow([
        xl.TextCellValue(r.user.name),
        xl.TextCellValue(r.code),
        for (final c in counts) xl.IntCellValue(c),
        xl.IntCellValue(counts.fold(0, (a, b) => a + b)),
      ]);
    }
    _widths(sheet, [28, 16]);
  }

  static void _header(xl.Sheet sheet, List<String> titles) {
    sheet.appendRow([for (final t in titles) xl.TextCellValue(t)]);
    final style = xl.CellStyle(bold: true);
    for (int c = 0; c < titles.length; c++) {
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0))
          .cellStyle = style;
    }
  }

  static void _widths(xl.Sheet sheet, List<double> widths) {
    for (int c = 0; c < widths.length; c++) {
      sheet.setColumnWidth(c, widths[c]);
    }
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _fmtDay(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  static String _stamp(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}'
      '_${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}';
}

class _ParrainRow {
  final UserModel user;
  final String code;
  final List<DateTime> filleulDates = [];
  _ParrainRow(this.user, this.code);
}
