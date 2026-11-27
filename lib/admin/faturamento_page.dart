import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Lista de faturamento do mês para enviar ao contador (CSV que abre no Excel).
class FaturamentoPage extends StatefulWidget {
  const FaturamentoPage({super.key});
  @override
  State<FaturamentoPage> createState() => _FaturamentoPageState();
}

class _FaturamentoPageState extends State<FaturamentoPage> {
  DateTime _mes = inicioMes(DateTime.now());
  String _tipo = 'receber';

  String _csvCampo(String s) => '"${s.replaceAll('"', '""')}"';
  String _csvValor(double v) => v.toStringAsFixed(2).replaceAll('.', ',');

  Future<void> _exportar(List<Doc> docs, AppConfig cfg) async {
    final receitas = _tipo == 'receber';
    final b = StringBuffer();
    b.writeln('${_csvCampo(cfg.razaoSocial.isEmpty ? cfg.nome : cfg.razaoSocial)};${_csvCampo('CNPJ: ${cfg.cnpj}')}');
    b.writeln('${_csvCampo(receitas ? 'FATURAMENTO (receitas recebidas)' : 'DESPESAS PAGAS')};${_csvCampo(fmtMes(_mes))}');
    b.writeln();
    b.writeln('Data;Descrição;Categoria;${receitas ? 'Cliente' : 'Fornecedor'};Forma de pagamento;Valor (R\$)');
    double total = 0;
    final porForma = <String, double>{};
    for (final d in docs) {
      final m = d.data();
      final v = toDouble(m['valor']);
      total += v;
      final f = str(m['formaPagamento']).isEmpty ? 'Não informado' : str(m['formaPagamento']);
      porForma[f] = (porForma[f] ?? 0) + v;
      b.writeln([
        fmtData(toDate(m['dataPagamento'])!),
        _csvCampo(str(m['descricao'])),
        _csvCampo(str(m['categoria'])),
        _csvCampo(str(m[receitas ? 'cliente' : 'fornecedor'])),
        _csvCampo(f),
        _csvValor(v),
      ].join(';'));
    }
    b.writeln();
    b.writeln(';;;;TOTAL;${_csvValor(total)}');
    for (final e in porForma.entries) {
      b.writeln(';;;;${_csvCampo(e.key)};${_csvValor(e.value)}');
    }
    final nome = '${receitas ? 'faturamento' : 'despesas'}_${_mes.year}-${_mes.month.toString().padLeft(2, '0')}.csv';
    // BOM para o Excel reconhecer os acentos
    final bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(b.toString())]);
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, name: nome, mimeType: 'text/csv')],
      fileNameOverrides: [nome],
      subject: '${cfg.nome} — ${receitas ? 'Faturamento' : 'Despesas'} ${fmtMes(_mes)}',
      text: '${receitas ? 'Faturamento' : 'Despesas'} de ${fmtMes(_mes)} — total ${brl(total)}',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return Column(children: [
      SeletorMes(mes: _mes, onChanged: (m) => setState(() => _mes = m)),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'receber', label: Text('Receitas'), icon: Icon(Icons.trending_up)),
          ButtonSegment(value: 'pagar', label: Text('Despesas'), icon: Icon(Icons.trending_down)),
        ],
        selected: {_tipo},
        onSelectionChanged: (s) => setState(() => _tipo = s.first),
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: col('lancamentos')
              .where('dataPagamento', isGreaterThanOrEqualTo: Timestamp.fromDate(_mes))
              .where('dataPagamento', isLessThan: Timestamp.fromDate(proximoMes(_mes)))
              .orderBy('dataPagamento')
              .snapshots(),
          builder: (c, s) {
            if (s.hasError) return ErroTela(s.error);
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            final docs = s.data!.docs.where((d) => d.data()['tipo'] == _tipo && d.data()['status'] == 'pago').toList();
            final total = docs.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
            final porForma = <String, double>{};
            for (final d in docs) {
              final f = str(d.data()['formaPagamento']).isEmpty ? 'Não informado' : str(d.data()['formaPagamento']);
              porForma[f] = (porForma[f] ?? 0) + toDouble(d.data()['valor']);
            }
            final pagos = s.data!.docs.where((d) => d.data()['status'] == 'pago');
            final rec = pagos.where((d) => d.data()['tipo'] == 'receber').fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
            final desp = pagos.where((d) => d.data()['tipo'] == 'pagar').fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
            Widget kpi(String t, double v, Color cor, Color fundo) => Expanded(
                  child: Container(
                    margin: const EdgeInsets.all(4),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: fundo, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE6E9EE))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t, style: const TextStyle(fontSize: 12, color: Color(0xFF6B7684))),
                      FittedBox(child: Text(brl(v), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: cor))),
                    ]),
                  ),
                );
            return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(children: [
                  kpi('Recebido no mês', rec, verdeOk, const Color(0xFFEAF7EE)),
                  kpi('Despesas pagas', desp, vermelho, const Color(0xFFFDECEE)),
                  kpi('Resultado', rec - desp, const Color(0xFF16202C), Colors.white),
                ]),
              ),
              Secao(_tipo == 'receber' ? 'Recebimentos (${docs.length})' : 'Despesas (${docs.length})'),
              if (porForma.isNotEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      for (final e in porForma.entries)
                        Row(children: [Expanded(child: Text(e.key)), Text(brl(e.value))]),
                    ]),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: FilledButton.icon(
                  onPressed: docs.isEmpty ? null : () => _exportar(docs, cfg),
                  icon: const Icon(Icons.send),
                  label: Text(_tipo == 'receber' ? 'Enviar recebimentos ao contador (CSV)' : 'Enviar despesas ao contador (CSV)'),
                ),
              ),
              for (final d in docs)
                ListTile(
                  dense: true,
                  title: Text(str(d.data()['descricao'])),
                  subtitle: Text('${fmtData(toDate(d.data()['dataPagamento'])!)} • ${str(d.data()['formaPagamento'])}'),
                  trailing: Text(brl(toDouble(d.data()['valor']))),
                ),
            ]);
          },
        ),
      ),
    ]);
  }
}
