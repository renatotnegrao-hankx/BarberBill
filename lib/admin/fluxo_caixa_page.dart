import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'financeiro_page.dart';

/// Calendário financeiro (como no Appsico): entradas, saídas e saldo de cada dia,
/// com recebido, pago, saldo acumulado, a receber, a pagar e vencidas. Também em tabela.
class FluxoCaixaPage extends StatefulWidget {
  const FluxoCaixaPage({super.key});
  @override
  State<FluxoCaixaPage> createState() => _FluxoCaixaPageState();
}

class _FluxoCaixaPageState extends State<FluxoCaixaPage> {
  DateTime _mes = inicioMes(DateTime.now());
  DateTime _sel = inicioDia(DateTime.now());
  bool _tabela = false;

  Widget _kpi(String t, String v, {Color? cor, Color? fundo, Color? borda, bool gradiente = false}) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: fundo ?? Colors.white,
          gradient: gradiente ? LinearGradient(colors: gradTema) : null,
          borderRadius: BorderRadius.circular(16),
          border: gradiente ? null : Border.all(color: borda ?? const Color(0xFFE6E9EE)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: TextStyle(color: gradiente ? Colors.white70 : const Color(0xFF6B7684), fontSize: 13)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(v, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: gradiente ? Colors.white : cor)),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final fimMes = proximoMes(_mes);
    final hoje = inicioDia(DateTime.now());
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('lancamentos').where('dataPagamento', isLessThan: Timestamp.fromDate(fimMes)).snapshots(),
      builder: (c, rs) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('lancamentos').where('status', isEqualTo: 'aberto').snapshots(),
        builder: (c, abs) {
          if (rs.hasError) return ErroTela(rs.error);
          if (abs.hasError) return ErroTela(abs.error);
          if (!rs.hasData || !abs.hasData) return const Center(child: CircularProgressIndicator());
          // movimentos realizados (pagos), por dia
          final mov = <DateTime, List<Map<String, dynamic>>>{};
          double saldoAntes = 0, rec = 0, pag = 0;
          for (final d in rs.data!.docs) {
            final m = d.data();
            if (m['status'] != 'pago') continue;
            final dt = toDate(m['dataPagamento']);
            if (dt == null) continue;
            final v = toDouble(m['valor']) * (m['tipo'] == 'receber' ? 1 : -1);
            if (dt.isBefore(_mes)) {
              saldoAntes += v;
            } else {
              mov.putIfAbsent(inicioDia(dt), () => []).add({...m, '_v': v});
              if (v > 0) {
                rec += v;
              } else {
                pag -= v;
              }
            }
          }
          final abertos = abs.data!.docs.map((d) => d.data()).toList();
          final aRec = abertos.where((m) => m['tipo'] == 'receber').fold<double>(0, (a, m) => a + toDouble(m['valor']));
          final aPag = abertos.where((m) => m['tipo'] == 'pagar').fold<double>(0, (a, m) => a + toDouble(m['valor']));
          final vencidas = abertos.where((m) => toDate(m['vencimento'])?.isBefore(hoje) ?? false).length;
          final vencNoDia = <DateTime>{for (final m in abertos) if (toDate(m['vencimento']) != null) inicioDia(toDate(m['vencimento'])!)};
          final diasMes = fimMes.subtract(const Duration(days: 1)).day;
          final saldoDia = <int, double>{};
          var acc = saldoAntes;
          for (var d = 1; d <= diasMes; d++) {
            acc += (mov[DateTime(_mes.year, _mes.month, d)] ?? const []).fold<double>(0, (a, m) => a + (m['_v'] as double));
            saldoDia[d] = acc;
          }
          final doDia = [
            ...(mov[_sel] ?? const []),
            ...abertos.where((m) => toDate(m['vencimento']) != null && mesmoDia(toDate(m['vencimento'])!, _sel)),
          ];

          return ListView(padding: const EdgeInsets.only(bottom: 30), children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Row(children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: verdeOk, side: const BorderSide(color: Color(0xFFBFE6CB))),
                  onPressed: () => abrirTela(context, 'Contas a receber', const FinanceiroPage(inicial: 0)),
                  icon: const Icon(Icons.download_for_offline_outlined),
                  label: const Text('Contas a receber'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: vermelho, side: const BorderSide(color: Color(0xFFF6C9CF))),
                  onPressed: () => abrirTela(context, 'Contas a pagar', const FinanceiroPage(inicial: 1)),
                  icon: const Icon(Icons.credit_card),
                  label: const Text('Contas a pagar'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(onPressed: () => editarLancamento(context, 'pagar'), icon: const Icon(Icons.add), label: const Text('Conta')),
              ]),
            ),
            SeletorMes(mes: _mes, onChanged: (m) => setState(() => _mes = m)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.2,
                children: [
                  _kpi('Recebido no mês', brl(rec), cor: verdeOk),
                  _kpi('Pago no mês', brl(pag), cor: vermelho),
                  _kpi('Saldo acumulado', brl(saldoDia[diasMes] ?? saldoAntes), gradiente: true),
                  _kpi('A receber', brl(aRec), cor: verdeOk, fundo: const Color(0xFFEAF7EE), borda: const Color(0xFFBFE6CB)),
                  _kpi('A pagar', brl(aPag), cor: vermelho, fundo: const Color(0xFFFDECEE), borda: const Color(0xFFF6C9CF)),
                  _kpi('Vencidas', '$vencidas', cor: vencidas > 0 ? vermelho : null),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Calendário'), icon: Icon(Icons.calendar_month)),
                  ButtonSegment(value: true, label: Text('Tabela'), icon: Icon(Icons.table_rows)),
                ],
                selected: {_tabela},
                onSelectionChanged: (v) => setState(() => _tabela = v.first),
              ),
            ),
            if (_tabela)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(8),
                child: DataTable(
                  columnSpacing: 16,
                  columns: const [
                    DataColumn(label: Text('Dia')),
                    DataColumn(label: Text('Entradas'), numeric: true),
                    DataColumn(label: Text('Saídas'), numeric: true),
                    DataColumn(label: Text('Saldo'), numeric: true),
                  ],
                  rows: [
                    for (var d = 1; d <= diasMes; d++)
                      if (mov.containsKey(DateTime(_mes.year, _mes.month, d)))
                        DataRow(cells: [
                          DataCell(Text(fmtDataCurta(DateTime(_mes.year, _mes.month, d)))),
                          DataCell(Text(brl(mov[DateTime(_mes.year, _mes.month, d)]!
                              .where((m) => (m['_v'] as double) > 0)
                              .fold<double>(0, (a, m) => a + (m['_v'] as double))), style: const TextStyle(color: verdeOk))),
                          DataCell(Text(brl(-mov[DateTime(_mes.year, _mes.month, d)]!
                              .where((m) => (m['_v'] as double) < 0)
                              .fold<double>(0, (a, m) => a + (m['_v'] as double))), style: const TextStyle(color: vermelho))),
                          DataCell(Text(brl(saldoDia[d]!), style: const TextStyle(fontWeight: FontWeight.w700))),
                        ]),
                  ],
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                child: GridView.count(
                  crossAxisCount: 7,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 3,
                  crossAxisSpacing: 3,
                  childAspectRatio: .62,
                  children: [
                    for (final t in const ['DOM', 'SEG', 'TER', 'QUA', 'QUI', 'SEX', 'SÁB'])
                      Align(alignment: Alignment.bottomCenter, child: Text(t, style: const TextStyle(fontSize: 11, color: Color(0xFF6B7684)))),
                    for (var i = 0; i < _mes.weekday % 7; i++) const SizedBox(),
                    for (var d = 1; d <= diasMes; d++)
                      Builder(builder: (context) {
                        final data = DateTime(_mes.year, _mes.month, d);
                        final l = mov[data] ?? const [];
                        final ent = l.where((m) => (m['_v'] as double) > 0).fold<double>(0, (a, m) => a + (m['_v'] as double));
                        final sai = -l.where((m) => (m['_v'] as double) < 0).fold<double>(0, (a, m) => a + (m['_v'] as double));
                        final sel = mesmoDia(data, _sel);
                        return InkWell(
                          onTap: () => setState(() => _sel = data),
                          borderRadius: BorderRadius.circular(9),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: sel ? azulAcao : const Color(0xFFE6E9EE), width: sel ? 2 : 1),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Text('$d', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                const Spacer(),
                                if (vencNoDia.contains(data))
                                  Container(width: 7, height: 7, decoration: const BoxDecoration(color: laranja, shape: BoxShape.circle)),
                              ]),
                              if (ent > 0) Text('+${ent.round()}', style: const TextStyle(color: verdeOk, fontSize: 10)),
                              if (sai > 0) Text('−${sai.round()}', style: const TextStyle(color: vermelho, fontSize: 10)),
                              const Spacer(),
                              if (!data.isAfter(hoje))
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(saldoDia[d]!.round().toString(), style: const TextStyle(fontSize: 9, color: Color(0xFF6B7684))),
                                ),
                            ]),
                          ),
                        );
                      }),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Secao('${fmtData(_sel)} · movimentos'),
              if (doDia.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nada neste dia.')),
              for (final m in doDia)
                LinhaBorda(
                  cor: m['tipo'] == 'receber' ? verdeOk : vermelho,
                  titulo: str(m['descricao']),
                  subtitulo: m['status'] == 'pago' ? 'Realizado • ${str(m['formaPagamento'])}' : 'Previsto (em aberto)',
                  trailing: Text(brl(toDouble(m['valor'])),
                      style: TextStyle(fontWeight: FontWeight.w700, color: m['tipo'] == 'receber' ? verdeOk : vermelho)),
                ),
            ],
          ]);
        },
      ),
    );
  }
}
