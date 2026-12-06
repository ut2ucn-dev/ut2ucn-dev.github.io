import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../util/domain.dart';
import 'scope.dart';
import 'theme.dart';

/// Marks a model printed at once, or un-marks it. Weight, time, printer
/// and filament are optional: they can be added afterwards from the
/// "+ дані друку" chip ([editPrintData]). True when it ends up printed.
Future<bool> togglePrinted(BuildContext context, Lesson lesson, Student student, Work? work) async {
  final store = context.storeRead;
  final printed = !(work?.printed ?? false);
  HapticFeedback.selectionClick();
  await store.setPrinted(lesson, student, printed);
  return printed;
}

/// Adds or corrects the print data of a printed model.
Future<void> editPrintData(BuildContext context, Lesson lesson, Student student, Work? work) async {
  final store = context.storeRead;
  final data = await showPrintDataDialog(context, work: work, title: student.name);
  if (data != null) await store.setPrintData(lesson, student, data);
}

/// The entered fields, or null when dismissed.
Future<Map<String, Object?>?> showPrintDataDialog(BuildContext context, {Work? work, String? title}) {
  context.storeRead.loadPrintDirectory();
  return showDialog<Map<String, Object?>>(
    context: context,
    builder: (_) => _PrintDataDialog(work: work, title: title),
  );
}

class _PrintDataDialog extends StatefulWidget {
  const _PrintDataDialog({this.work, this.title});
  final Work? work;
  final String? title;

  @override
  State<_PrintDataDialog> createState() => _PrintDataDialogState();
}

/// Up to [maxPrintParts] printers per model, each with up to
/// [maxPartFilaments] filaments (a model printed in parts and assembled),
/// as works.print_parts (sql/0024).
const maxPrintParts = 10;
const maxPartFilaments = 10;

class _FilamentEdit {
  _FilamentEdit(this.filamentId, String weight) : weight = TextEditingController(text: weight);
  String? filamentId;
  final TextEditingController weight;
}

class _PartEdit {
  _PartEdit(this.printerId, String hours, String mins, this.filaments)
    : hours = TextEditingController(text: hours),
      mins = TextEditingController(text: mins);
  String? printerId;
  final TextEditingController hours;
  final TextEditingController mins;
  final List<_FilamentEdit> filaments;

  void dispose() {
    hours.dispose();
    mins.dispose();
    for (final f in filaments) {
      f.weight.dispose();
    }
  }
}

class _PrintDataDialogState extends State<_PrintDataDialog> {
  final List<_PartEdit> _parts = [];
  bool _picked = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_picked) return;
    _picked = true;
    final settings = SettingsScope.read(context);
    final existing = widget.work?.parts ?? const <PrintPart>[];
    if (existing.isEmpty) {
      _parts.add(_blankPart(settings.lastPrinterId, settings.lastFilamentId));
    } else {
      for (final p in existing) {
        final m = p.minutes?.round();
        _parts.add(
          _PartEdit(p.printerId, m == null ? '' : '${m ~/ 60}', m == null ? '' : '${m % 60}', [
            for (final f in p.filaments) _FilamentEdit(f.filamentId, f.weightG == null ? '' : formatGrams(f.weightG!)),
            if (p.filaments.isEmpty) _FilamentEdit(null, ''),
          ]),
        );
      }
    }
  }

  _PartEdit _blankPart(String? printerId, String? filamentId) =>
      _PartEdit(printerId, '', '', [_FilamentEdit(filamentId, '')]);

  @override
  void dispose() {
    for (final p in _parts) {
      p.dispose();
    }
    super.dispose();
  }

  double _number(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;
  int _minutes(_PartEdit p) => (_number(p.hours) * 60 + _number(p.mins)).round();

  void _save() {
    for (var i = 0; i < _parts.length; i++) {
      final label = _parts.length > 1 ? 'Принтер ${i + 1}: ' : '';
      if (_minutes(_parts[i]) <= 0) return setState(() => _error = '$labelвкажіть час друку');
      if (_parts[i].filaments.any((f) => _number(f.weight) <= 0)) {
        return setState(() => _error = '$labelвкажіть вагу кожного пластику в грамах');
      }
    }
    SettingsScope.read(context).saveLastPrintChoice(_parts.first.printerId, _parts.first.filaments.first.filamentId);
    final parts = [
      for (final p in _parts)
        {
          'printer_id': p.printerId,
          'minutes': _minutes(p),
          'filaments': [
            for (final f in p.filaments) {'filament_id': f.filamentId, 'weight_g': _number(f.weight)},
          ],
        },
    ];
    Navigator.pop(context, printPartsPatch(parts));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.c;
    final usedPrinters = {for (final p in _parts) p.printerId};
    final usedFilaments = {
      for (final p in _parts)
        for (final f in p.filaments) f.filamentId,
    };
    // Hidden ones stay pickable only for the model that already uses them.
    final printers = store.printers.where((p) => p.active || usedPrinters.contains(p.id)).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final filaments = store.filaments.where((f) => f.active || usedFilaments.contains(f.id)).toList()
      ..sort((a, b) => a.material.compareTo(b.material));
    // A remembered choice that's since been hidden falls back to "none"; a
    // single option is picked by itself.
    for (final p in _parts) {
      if (!printers.any((x) => x.id == p.printerId)) p.printerId = printers.length == 1 ? printers.first.id : null;
      for (final f in p.filaments) {
        if (!filaments.any((x) => x.id == f.filamentId)) {
          f.filamentId = filaments.length == 1 ? filaments.first.id : null;
        }
      }
    }

    // Labels stay up, so the hints and units are always visible.
    InputDecoration field(String label, {String? hint, String? suffix}) => InputDecoration(
      labelText: label,
      hintText: hint,
      suffixText: suffix,
      isDense: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
    );
    final digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final totalWeight = _parts.fold(0.0, (s, p) => s + p.filaments.fold(0.0, (t, f) => t + _number(f.weight)));
    final totalMinutes = _parts.fold(0, (s, p) => s + _minutes(p));

    Widget partCard(int i) {
      final p = _parts[i];
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        decoration: BoxDecoration(
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _parts.length > 1 ? 'Принтер ${i + 1}' : 'Принтер',
                    style: TextStyle(color: c.brandText, fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ),
                if (_parts.length > 1)
                  TextButton(
                    onPressed: () => setState(() => _parts.removeAt(i).dispose()),
                    child: const Text('Прибрати'),
                  ),
              ],
            ),
            DropdownButtonFormField<String?>(
              key: ValueKey('printer-$i-${printers.length}-${p.printerId}'),
              initialValue: p.printerId,
              isExpanded: true,
              decoration: field('Принтер'),
              hint: Text(printers.isEmpty ? 'Принтери ще не додані' : 'Оберіть принтер…'),
              items: [for (final x in printers) DropdownMenuItem(value: x.id, child: Text(x.name))],
              onChanged: (v) => setState(() => p.printerId = v),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: p.hours,
                    autofocus: i == 0,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: field('Час друку', hint: '2', suffix: 'год'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: p.mins,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: field('і хвилин', hint: '15', suffix: 'хв'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            for (var j = 0; j < p.filaments.length; j++)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String?>(
                        key: ValueKey('filament-$i-$j-${filaments.length}-${p.filaments[j].filamentId}'),
                        initialValue: p.filaments[j].filamentId,
                        isExpanded: true,
                        decoration: field('Пластик'),
                        hint: Text(filaments.isEmpty ? 'Пластик ще не доданий' : 'Оберіть пластик…'),
                        items: [
                          for (final f in filaments)
                            DropdownMenuItem(value: f.id, child: Text(filamentLabel(f.material, f.color))),
                        ],
                        onChanged: (v) => setState(() => p.filaments[j].filamentId = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 92,
                      child: TextField(
                        controller: p.filaments[j].weight,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: digits,
                        decoration: field('Вага', hint: '42', suffix: 'г'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    if (p.filaments.length > 1)
                      IconButton(
                        tooltip: 'Прибрати пластик',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => p.filaments.removeAt(j).weight.dispose()),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                  ],
                ),
              ),
            if (p.filaments.length < maxPartFilaments)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => p.filaments.add(_FilamentEdit(p.filaments.last.filamentId, ''))),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('ще пластик'),
                ),
              ),
          ],
        ),
      );
    }

    return AlertDialog(
      title: const Text('Дані друку', style: TextStyle(fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.title != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(widget.title!, style: TextStyle(color: c.inkSoft)),
                ),
              for (var i = 0; i < _parts.length; i++) partCard(i),
              if (_parts.length < maxPrintParts)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(
                      () => _parts.add(_blankPart(_parts.last.printerId, _parts.last.filaments.first.filamentId)),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('ще принтер (модель друкувалась частинами)'),
                  ),
                ),
              if (_parts.length > 1 || _parts.first.filaments.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Разом: ${printSummary(totalWeight, totalMinutes.toDouble())}',
                    style: TextStyle(color: c.inkSoft, fontWeight: FontWeight.w700),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                'Вагу й час видно у слайсері або на екрані принтера. Якщо модель друкувалась частинами — '
                'додайте кожен принтер з його часом і пластиками.',
                style: TextStyle(color: c.inkSoft, fontSize: 12.5),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: TextStyle(color: c.danger, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Скасувати')),
        FilledButton(onPressed: _save, child: const Text('Готово')),
      ],
    );
  }
}

/// "42 г · 2:05 год" under a printed model, or "+ дані друку" when nothing
/// was entered; tap to correct (PrintDataChip on the web).
class PrintDataChip extends StatelessWidget {
  const PrintDataChip({super.key, required this.work, this.onTap});
  final Work? work;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final parts = work?.partCount ?? 0;
    final base = printSummary(work?.weightG, work?.printMinutes);
    final summary = base == null || parts <= 1
        ? base
        : '$base · ${pluralUk(parts, 'принтер', 'принтери', 'принтерів')}';
    final fg = summary == null ? c.alertText : c.inkSoft;
    return Material(
      color: summary == null ? c.alertSoft : c.sand,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(summary == null ? Icons.add_rounded : Icons.scale_rounded, size: 15, color: fg),
              const SizedBox(width: 5),
              Text(
                summary ?? 'дані друку',
                style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
