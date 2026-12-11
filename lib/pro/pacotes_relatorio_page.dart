import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/pacotes_service.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Menu › Gestão › Pacotes e créditos: vendas, saldos dos clientes, consumos, comissões e resultado da barbearia.
/// Tudo vem do histórico de pacotes (pacote_movs), que só recebe lançamentos novos (estornos entram negativos).
class PacotesRelatorioPage extends StatefulWidget {
  const PacotesRelatorioPage({super.key});
  @override
  State<PacotesRelatorioPage> createState() => _PacotesRelatorioPageState();
}

class _PacotesRelatorioPageState extends State<PacotesRelatorioPage> {
  int _dias = 30;
  String? _barbeiro;
  String? _pacote;
  String _tipo = 'todos'; // todos | venda | consumo | estorno

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: PacotesService.movs.snapshots(),
      builder: (c, sm) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: PacotesService.vendas.snapshots(),
        builder: (c, sv) {
          if (sm.hasError) return ErroTela(sm.error);
          if (sv.hasError) return ErroTela(sv.error);
          if (!sm.hasData || !sv.hasData) return const Center(child: CircularProgressIndicator());
          final agora = DateTime.now();
          final ini = agora.subtract(Duration(days: _dias));
          final todos = PacotesService.movsComAjustes(sm.data!.docs);
          final vendas = sv.data!.docs;
          final barbeiros = <String, String>{
            for (final m in todos)
              if (str(m['profissionalId']).isNotEmpty) str(m['profissionalId']): str(m['profissionalNome']),
          };
          final pacotes = <String>{for (final m in todos) str(m['pacoteNome'])}..remove('');
          bool passa(Map<String, dynamic> m) {
            final dt = toDate(m['data']);
            if (dt == null || dt.isBefore(ini)) return false;
            if (_pacote != null && str(m['pacoteNome']) != _pacote) return false;
            final t = str(m['tipo']);
            final ehVenda = t == 'venda' || t == 'estorno_venda';
            if (_barbeiro != null && (ehVenda || str(m['profissionalId']) != _barbeiro)) return false;
            return switch (_tipo) {
              'venda' => t == 'venda',
              'consumo' => t == 'consumo',
              'estorno' => t.startsWith('estorno'),
              _ => true,
            };
          }

          final lista = todos.where(passa).toList()..sort((a, b) => toDate(b['data'])!.compareTo(toDate(a['data'])!));
          // números do período (estornos entram negativos e anulam o original)
          final periodo = todos.where((m) {
            final dt = toDate(m['data']);
            if (dt == null || dt.isBefore(ini)) return false;
            if (_pacote != null && str(m['pacoteNome']) != _pacote) return false;
            return true;
          }).toList();
          final vendasP = periodo.where((m) => m['tipo'] == 'venda' || m['tipo'] == 'estorno_venda');
          final usos = periodo.where((m) => (m['tipo'] == 'consumo' || m['tipo'] == 'estorno') && (_barbeiro == null || str(m['profissionalId']) == _barbeiro));
          final vendido = vendasP.fold<double>(0, (a, m) => a + toDouble(m['valorVenda']));
          final qtdVendas = vendasP.fold<int>(0, (a, m) => a + (m['tipo'] == 'venda' ? 1 : -1));
          final creditosUsados = usos.fold<int>(0, (a, m) => a + toInt(m['creditos']));
          final valorUsado = usos.fold<double>(0, (a, m) => a + toDouble(m['valorConsumido']));
          final comissoes = usos.fold<double>(0, (a, m) => a + toDouble(m['comissao']));
          final barbearia = usos.fold<double>(0, (a, m) => a + toDouble(m['valorBarbearia']));
          // saldos atuais dos clientes (independe do período)
          final ativas = vendas.where((d) => d.data()['status'] == 'ativo' && (_pacote == null || str(d.data()['pacoteNome']) == _pacote)).toList();
          final disponiveis = ativas.where((d) => !PacotesService.vencido(d.data())).fold<int>(0, (a, d) => a + PacotesService.saldo(d.data()));
          final valorAberto = ativas.where((d) => !PacotesService.vencido(d.data())).fold<double>(0, (a, d) => a + PacotesService.valorEmAberto(d.data()));
          // por barbeiro
          final porBarb = <String, (String, int, double, double)>{};
          for (final m in usos) {
            final k = str(m['profissionalId']);
            final a = porBarb[k] ?? (str(m['profissionalNome']), 0, 0.0, 0.0);
            porBarb[k] = (a.$1, a.$2 + toInt(m['creditos']), a.$3 + toDouble(m['valorConsumido']), a.$4 + toDouble(m['comissao']));
          }

          Widget kpi(String t, String v, IconData i, {Color? cor, String? ajuda}) =>
              SizedBox(width: 175, child: Tooltip(message: ajuda ?? '', child: Indicador(titulo: t, valor: v, icone: i, cor: cor)));

          return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 32), children: [
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final p in const [(7, '7 dias'), (30, '30 dias'), (90, '3 meses'), (365, '12 meses')])
                ChoiceChip(label: Text(p.$2), selected: _dias == p.$1, onSelected: (_) => setState(() => _dias = p.$1)),
              DropdownButton<String?>(
                value: _barbeiro,
                hint: const Text('Todos os barbeiros'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Todos os barbeiros')),
                  for (final e in barbeiros.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _barbeiro = v),
              ),
              DropdownButton<String?>(
                value: _pacote,
                hint: const Text('Todos os pacotes'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Todos os pacotes')),
                  for (final p in pacotes) DropdownMenuItem<String?>(value: p, child: Text(p)),
                ],
                onChanged: (v) => setState(() => _pacote = v),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 4, runSpacing: 4, children: [
              kpi('Vendido em pacotes', brl(vendido), Icons.card_giftcard, ajuda: '$qtdVendas venda(s) no período, já descontados os estornos'),
              kpi('Créditos disponíveis', '$disponiveis', Icons.confirmation_number_outlined, ajuda: 'Saldo dos clientes hoje (pacotes ativos e dentro da validade)'),
              kpi('Valor dos créditos em aberto', brl(valorAberto), Icons.account_balance_wallet_outlined, ajuda: 'Serviço que a barbearia ainda deve aos clientes'),
              kpi('Créditos usados', '$creditosUsados', Icons.check_circle_outline, cor: verdeOk),
              kpi('Valor dos créditos usados', brl(valorUsado), Icons.price_check, ajuda: 'Valor proporcional (preço do pacote ÷ créditos)'),
              kpi('Comissões geradas', brl(comissoes), Icons.groups_outlined, cor: laranja, ajuda: 'Comissões dos serviços feitos com crédito no período (estornos descontados)'),
              const _ComissoesAPagar(),
              kpi('Resultado da barbearia', brl(barbearia), Icons.storefront, cor: corSaldo(barbearia), ajuda: 'Valor dos créditos usados menos as comissões'),
            ]),
            if (porBarb.isNotEmpty) ...[
              const Secao('Por barbeiro (créditos usados)'),
              Card(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingTextStyle: const TextStyle(fontWeight: FontWeight.w800),
                    columns: const [
                      DataColumn(label: Text('Barbeiro')),
                      DataColumn(label: Text('Créditos'), numeric: true),
                      DataColumn(label: Text('Valor'), numeric: true),
                      DataColumn(label: Text('Comissão'), numeric: true),
                      DataColumn(label: Text('Barbearia'), numeric: true),
                    ],
                    rows: [
                      for (final b in porBarb.values)
                        DataRow(cells: [
                          DataCell(Text(b.$1)),
                          DataCell(Text('${b.$2}')),
                          DataCell(Text(brl(b.$3))),
                          DataCell(Text(brl(b.$4))),
                          DataCell(Text(brl(b.$3 - b.$4))),
                        ]),
                    ],
                  ),
                ),
              ),
            ],
            const Secao('Clientes com créditos'),
            if (ativas.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('Nenhum pacote ativo.', style: TextStyle(color: textoSuave))),
            for (final d in ativas..sort((a, b) => str(a.data()['clienteNome']).compareTo(str(b.data()['clienteNome']))))
              LinhaBorda(
                cor: PacotesService.vencido(d.data()) ? vermelho : verdeOk,
                titulo: '${d.data()['clienteNome']} — ${d.data()['pacoteNome']}',
                subtitulo: '${PacotesService.resumoSaldo(d.data())}\n'
                    'Comprado em ${fmtData(toDate(d.data()['vendidoEm'])!)} por ${brl(toDouble(d.data()['valorVenda']))}'
                    '${toDate(d.data()['validadeAte']) != null ? ' • ${PacotesService.vencido(d.data()) ? 'VENCEU' : 'vale até'} ${fmtData(toDate(d.data()['validadeAte'])!)}' : ''}',
                trailing: Text('${PacotesService.saldo(d.data())} de ${PacotesService.creditosTotais(d.data())}', style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            const Secao('Histórico'),
            Wrap(spacing: 8, children: [
              for (final t in const [('todos', 'Tudo'), ('venda', 'Vendas'), ('consumo', 'Usos'), ('estorno', 'Estornos')])
                ChoiceChip(label: Text(t.$2), selected: _tipo == t.$1, onSelected: (_) => setState(() => _tipo = t.$1)),
            ]),
            const SizedBox(height: 6),
            if (lista.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('Nada neste período.', style: TextStyle(color: textoSuave))),
            for (final m in lista.take(200))
              LinhaBorda(
                cor: switch (str(m['tipo'])) { 'venda' => azulMarinho, 'consumo' => verdeOk, _ => vermelho },
                titulo: switch (str(m['tipo'])) {
                  'venda' => 'Venda: ${m['pacoteNome']} — ${m['clienteNome']}',
                  'consumo' => 'Uso: ${m['servicoNome']} — ${m['clienteNome']}',
                  'estorno_venda' => 'Estorno da venda: ${m['pacoteNome']} — ${m['clienteNome']}',
                  _ => 'Estorno do uso: ${m['servicoNome']} — ${m['clienteNome']}',
                },
                subtitulo: [
                  fmtDataHora(toDate(m['data'])!),
                  if (m['osNumero'] != null) 'Comanda ${m['osNumero']}',
                  if (str(m['profissionalNome']).isNotEmpty) str(m['profissionalNome']),
                  '${toInt(m['creditos'])} crédito(s)',
                  if (str(m['tipo']) == 'consumo' || str(m['tipo']) == 'estorno')
                    'comissão ${fmtNum(toDouble(m['pctComissao']))}% = ${brl(toDouble(m['comissao']))} • barbearia ${brl(toDouble(m['valorBarbearia']))}',
                ].join(' • '),
                trailing: Text(
                  brl(str(m['tipo']).contains('venda') ? toDouble(m['valorVenda']) : toDouble(m['valorConsumido'])),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// Contas a pagar das comissões de pacote (uma por crédito consumido): pendentes e pagas, hoje.
class _ComissoesAPagar extends StatelessWidget {
  const _ComissoesAPagar();
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('lancamentos').where('origem', isEqualTo: 'comissao_pacote').snapshots(),
      builder: (c, s) {
        final l = s.data?.docs ?? <Doc>[];
        final pend = l.where((d) => d.data()['status'] == 'aberto').fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        final pagas = l.where((d) => d.data()['status'] == 'pago').fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        Widget k(String t, double v, IconData i, Color cor, String ajuda) => SizedBox(
            width: 175, child: Tooltip(message: ajuda, child: Indicador(titulo: t, valor: s.hasData ? brl(v) : '…', icone: i, cor: cor)));
        return Wrap(spacing: 4, runSpacing: 4, children: [
          k('Comissões a pagar', pend, Icons.pending_actions, laranja, 'Contas a pagar em aberto (Financeiro › Contas a pagar › Comissões de pacote)'),
          k('Comissões pagas', pagas, Icons.task_alt, verdeOk, 'Comissões de pacote já quitadas'),
        ]);
      },
    );
  }
}
