import 'package:flutter/material.dart';

/// "12+3×4" → 24; ভুল বা অসমাপ্ত হিসাব হলে null
double? calcEval(String input) {
  final s = input.replaceAll('×', '*').replaceAll('÷', '/').replaceAll('−', '-');
  final tokens = RegExp(r'\d+\.?\d*|\.\d+|[-+*/%]').allMatches(s).map((m) => m[0]!).toList();
  if (tokens.join() != s || tokens.isEmpty) return null;
  final nums = <double>[];
  final ops = <String>[];
  var neg = false, wantNum = true;
  for (final t in tokens) {
    if (wantNum) {
      if (t == '-' && !neg) {
        neg = true;
        continue;
      }
      final n = double.tryParse(t);
      if (n == null) return null;
      final v = neg ? -n : n;
      neg = false;
      if (ops.isNotEmpty && (ops.last == '*' || ops.last == '/')) {
        final a = nums.removeLast();
        nums.add(ops.removeLast() == '*' ? a * v : a / v);
      } else {
        nums.add(v);
      }
      wantNum = false;
    } else if (t == '%') {
      nums.last = nums.last / 100;
    } else if ('+-*/'.contains(t)) {
      ops.add(t);
      wantNum = true;
    } else {
      return null;
    }
  }
  if (wantNum) return null;
  var r = nums.first;
  for (var i = 0; i < ops.length; i++) {
    r = ops[i] == '+' ? r + nums[i + 1] : r - nums[i + 1];
  }
  return r.isFinite ? r : null;
}

String calcFormat(double v) {
  if (v == v.roundToDouble() && v.abs() < 1e15) return v.toStringAsFixed(0);
  return v.toStringAsFixed(8).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// লুকানো অ্যাপের সামনের পর্দা: সত্যিকারের কাজ করা একটা ক্যালকুলেটর।
/// পিন লিখে = → [onPin] true দিলে অ্যাপ খোলে; = চেপে ধরলে [onLongEquals] (ফিঙ্গার / পিন ভুলে গেলে)।
class CalculatorDisguise extends StatefulWidget {
  final bool Function(String pin) onPin;
  final VoidCallback onLongEquals;
  const CalculatorDisguise({super.key, required this.onPin, required this.onLongEquals});

  @override
  State<CalculatorDisguise> createState() => _CalculatorDisguiseState();
}

class _CalculatorDisguiseState extends State<CalculatorDisguise> {
  String _expr = '';
  String _above = '';

  void _press(String k) {
    if (k == '=') {
      if (RegExp(r'^\d{4}$').hasMatch(_expr) && widget.onPin(_expr)) return;
      final v = calcEval(_expr);
      setState(() {
        if (v == null) {
          _above = _expr.isEmpty ? '' : 'Error';
        } else {
          _above = '$_expr =';
          _expr = calcFormat(v).replaceFirst('-', '−');
        }
      });
      return;
    }
    setState(() {
      if (k == 'C') {
        _expr = _above = '';
      } else if (k == '⌫') {
        if (_expr.isNotEmpty) _expr = _expr.substring(0, _expr.length - 1);
      } else if (_expr.length < 40) {
        if (_above.endsWith('=') && RegExp(r'[\d.]').hasMatch(k)) _expr = '';
        _above = '';
        _expr += k;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const rows = [
      ['C', '⌫', '%', '÷'],
      ['7', '8', '9', '×'],
      ['4', '5', '6', '−'],
      ['1', '2', '3', '+'],
      ['00', '0', '.', '='],
    ];
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(_above, style: TextStyle(fontSize: 20, color: cs.onSurfaceVariant)),
                        Text(_expr.isEmpty ? '0' : _expr,
                            key: const Key('calc_display'), style: TextStyle(fontSize: 52, color: cs.onSurface)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final row in rows)
                Expanded(
                  child: Row(
                    children: [
                      for (final k in row)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: SizedBox.expand(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                                  backgroundColor: k == '='
                                      ? Colors.orange.shade700
                                      : RegExp(r'\d|\.').hasMatch(k)
                                          ? cs.surfaceContainerHighest
                                          : cs.secondaryContainer,
                                  foregroundColor: k == '=' ? Colors.white : cs.onSurface,
                                ),
                                onPressed: () => _press(k),
                                onLongPress: k == '=' ? widget.onLongEquals : null,
                                child: FittedBox(child: Text(k, style: const TextStyle(fontSize: 26))),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
