import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';

/// Gráfico de fluxo por mês: barras de entradas e saídas, linha suave do saldo com área preenchida,
/// escala com valores redondos, legenda e detalhe do mês tocado (ou com o mouse em cima).
class GraficoFluxo extends StatefulWidget {
  /// (mês, entradas, saídas, saldo no fim do mês)
  final List<(DateTime, double, double, double)> dados;
  final double altura;
  final bool mostrarSaldo;
  final String rotuloSaldo;
  const GraficoFluxo({super.key, required this.dados, this.altura = 230, this.mostrarSaldo = true, this.rotuloSaldo = 'Saldo'});

  @override
  State<GraficoFluxo> createState() => _GraficoFluxoState();
}

class _GraficoFluxoState extends State<GraficoFluxo> {
  int? _sel;

  static const _meses = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'];

  int? _indice(double x, double largura) {
    if (widget.dados.isEmpty) return null;
    final w = largura - _PintorFluxo.esq;
    final i = ((x - _PintorFluxo.esq) / (w / widget.dados.length)).floor();
    return i < 0 || i >= widget.dados.length ? null : i;
  }

  Widget _legenda(Color c, String t, {bool linha = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: linha ? 16 : 10,
          height: linha ? 3 : 10,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 5),
        Text(t, style: TextStyle(color: textoSuave, fontSize: 12, fontWeight: FontWeight.w600)),
      ]);

  @override
  Widget build(BuildContext context) {
    final d = widget.dados;
    final sel = _sel != null && _sel! < d.length ? _sel : null;
    final corSaldoLinha = azulMarinho;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 14, runSpacing: 4, children: [
        _legenda(corEntrada, 'Entradas'),
        _legenda(corSaida, 'Saídas'),
        if (widget.mostrarSaldo) _legenda(corSaldoLinha, widget.rotuloSaldo, linha: true),
      ]),
      const SizedBox(height: 10),
      SizedBox(
        height: widget.altura,
        child: LayoutBuilder(builder: (context, cx) {
          return MouseRegion(
            onHover: (e) => setState(() => _sel = _indice(e.localPosition.dx, cx.maxWidth)),
            onExit: (_) => setState(() => _sel = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (e) => setState(() => _sel = _indice(e.localPosition.dx, cx.maxWidth)),
              child: CustomPaint(
                size: Size.infinite,
                painter: _PintorFluxo(
                  dados: d,
                  sel: sel,
                  mostrarSaldo: widget.mostrarSaldo,
                  corEnt: corEntrada,
                  corSai: corSaida,
                  corSaldo: corSaldoLinha,
                  texto: textoSuave,
                  grade: linhaCor,
                  destaque: superficie2,
                ),
              ),
            ),
          );
        }),
      ),
      const SizedBox(height: 8),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: sel == null
            ? Text('Toque num mês para ver os valores.', key: const ValueKey('dica'), style: TextStyle(color: textoSuave, fontSize: 12))
            : Container(
                key: ValueKey(sel),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: superficie2, borderRadius: BorderRadius.circular(12)),
                child: Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${_meses[d[sel].$1.month - 1]}/${d[sel].$1.year}', style: const TextStyle(fontWeight: FontWeight.w900)),
                  Text('Entradas ${brl(d[sel].$2)}', style: const TextStyle(color: corEntrada, fontWeight: FontWeight.w700)),
                  Text('Saídas ${brl(d[sel].$3)}', style: const TextStyle(color: corSaida, fontWeight: FontWeight.w700)),
                  Text('Resultado ${brl(d[sel].$2 - d[sel].$3)}', style: TextStyle(color: corSaldo(d[sel].$2 - d[sel].$3), fontWeight: FontWeight.w700)),
                  if (widget.mostrarSaldo) Text('${widget.rotuloSaldo} ${brl(d[sel].$4)}', style: TextStyle(color: corSaldoLinha, fontWeight: FontWeight.w800)),
                ]),
              ),
      ),
    ]);
  }
}

class _PintorFluxo extends CustomPainter {
  static const esq = 54.0;
  static const base = 22.0;
  final List<(DateTime, double, double, double)> dados;
  final int? sel;
  final bool mostrarSaldo;
  final Color corEnt, corSai, corSaldo, texto, grade, destaque;
  _PintorFluxo({
    required this.dados,
    required this.sel,
    required this.mostrarSaldo,
    required this.corEnt,
    required this.corSai,
    required this.corSaldo,
    required this.texto,
    required this.grade,
    required this.destaque,
  });

  static double _passoRedondo(double bruto) {
    if (bruto <= 0) return 1;
    final p = math.pow(10, (math.log(bruto) / math.ln10).floor()).toDouble();
    final n = bruto / p;
    final m = n <= 1 ? 1 : (n <= 2 ? 2 : (n <= 2.5 ? 2.5 : (n <= 5 ? 5 : 10)));
    return m * p;
  }

  static String _curto(double v) {
    final a = v.abs();
    final s = v < 0 ? '-' : '';
    if (a >= 1000000) return '$s${(a / 1000000).toStringAsFixed(a % 1000000 == 0 ? 0 : 1).replaceAll('.', ',')} mi';
    if (a >= 1000) return '$s${(a / 1000).toStringAsFixed(a % 1000 == 0 ? 0 : 1).replaceAll('.', ',')} mil';
    return '$s${a.round()}';
  }

  static const _m = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'];

  @override
  void paint(Canvas c, Size s) {
    if (dados.isEmpty) return;
    var maxV = 0.0, minV = 0.0;
    for (final (_, e, sa, sal) in dados) {
      maxV = math.max(maxV, math.max(e, sa));
      if (mostrarSaldo) {
        maxV = math.max(maxV, sal);
        minV = math.min(minV, sal);
      }
    }
    if (maxV == 0 && minV == 0) maxV = 100;
    final passo = _passoRedondo((maxV - minV) / 4);
    final topo = (maxV / passo).ceil() * passo;
    final fundo = (minV / passo).floor() * passo;
    final faixa = topo - fundo == 0 ? 1.0 : topo - fundo;
    const cima = 8.0;
    final h = s.height - base - cima;
    final w = s.width - esq;
    double y(double v) => cima + h - (v - fundo) / faixa * h;

    final tp = TextPainter(textDirection: TextDirection.ltr);
    final pGrade = Paint()
      ..color = grade
      ..strokeWidth = 1;
    for (var v = fundo; v <= topo + passo / 2; v += passo) {
      final yy = y(v);
      final zero = v.abs() < passo / 1000;
      c.drawLine(Offset(esq, yy), Offset(s.width, yy), zero ? (Paint()..color = texto.withAlpha(140)..strokeWidth = 1.2) : pGrade);
      tp.text = TextSpan(text: _curto(v), style: TextStyle(color: texto, fontSize: 10.5));
      tp.layout();
      tp.paint(c, Offset(esq - tp.width - 8, yy - tp.height / 2));
    }

    final col = w / dados.length;
    final bw = math.min(18.0, col * .28);
    final pts = <Offset>[];
    for (var i = 0; i < dados.length; i++) {
      final (m, e, sa, sal) = dados[i];
      final x = esq + col * i + col / 2;
      if (i == sel) {
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(esq + col * i + 2, cima - 4, col - 4, h + 8), const Radius.circular(10)), Paint()..color = destaque);
      }
      void barra(double l, double r, double v, Color cor) {
        if (v <= 0) return;
        final rr = RRect.fromRectAndCorners(Rect.fromLTRB(l, y(v), r, y(0)), topLeft: const Radius.circular(5), topRight: const Radius.circular(5));
        c.drawRRect(
          rr,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [cor, cor.withAlpha(150)],
            ).createShader(rr.outerRect),
        );
      }

      barra(x - bw - 2, x - 2, e, corEnt);
      barra(x + 2, x + bw + 2, sa, corSai);
      pts.add(Offset(x, y(sal)));
      tp.text = TextSpan(
        text: dados.length > 12 ? _m[m.month - 1][0] : (m.month == 1 || i == 0 ? '${_m[m.month - 1]}/${m.year % 100}' : _m[m.month - 1]),
        style: TextStyle(color: i == sel ? corSaldo : texto, fontSize: 10.5, fontWeight: i == sel ? FontWeight.w800 : FontWeight.w500),
      );
      tp.layout();
      tp.paint(c, Offset(x - tp.width / 2, s.height - base + 6));
    }

    if (!mostrarSaldo || pts.isEmpty) return;
    // curva suave (Catmull-Rom → Bézier)
    final linha = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i == 0 ? pts[i] : pts[i - 1];
      final p1 = pts[i], p2 = pts[i + 1];
      final p3 = i + 2 < pts.length ? pts[i + 2] : p2;
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      linha.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    final area = Path.from(linha)
      ..lineTo(pts.last.dx, y(math.max(0, fundo)))
      ..lineTo(pts.first.dx, y(math.max(0, fundo)))
      ..close();
    c.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [corSaldo.withAlpha(70), corSaldo.withAlpha(0)])
            .createShader(Rect.fromLTWH(0, cima, s.width, h)),
    );
    c.drawPath(
      linha,
      Paint()
        ..color = corSaldo
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    for (var i = 0; i < pts.length; i++) {
      c.drawCircle(pts[i], i == sel ? 6 : 4, Paint()..color = Colors.white);
      c.drawCircle(pts[i], i == sel ? 4.5 : 2.8, Paint()..color = corSaldo);
    }
  }

  @override
  bool shouldRepaint(covariant _PintorFluxo o) => o.dados != dados || o.sel != sel || o.corSaldo != corSaldo || o.texto != texto;
}

/// Barra horizontal empilhada (ex.: comissões de serviços avulsos x de pacotes).
class BarraDividida extends StatelessWidget {
  final List<(String, double, Color)> partes;
  const BarraDividida({super.key, required this.partes});
  @override
  Widget build(BuildContext context) {
    final total = partes.fold<double>(0, (a, p) => a + math.max(0, p.$2));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 12,
          child: total <= 0
              ? ColoredBox(color: superficie2)
              : Row(children: [
                  for (final p in partes)
                    if (p.$2 > 0) Expanded(flex: math.max(1, (p.$2 / total * 1000).round()), child: ColoredBox(color: p.$3)),
                ]),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 16, runSpacing: 6, children: [
        for (final p in partes)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: p.$3, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text('${p.$1}: ', style: TextStyle(color: textoSuave, fontSize: 12.5)),
            Text(brl(p.$2), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
            if (total > 0) Text('  ${(p.$2 / total * 100).round()}%', style: TextStyle(color: textoSuave, fontSize: 12)),
          ]),
      ]),
    ]);
  }
}
