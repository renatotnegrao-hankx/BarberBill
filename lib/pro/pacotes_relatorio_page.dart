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

          // por pacote (vendas e usos no período)
          final porPac = <String, (int, double, int, double)>{};
          for (final m in vendasP) {
            final k = str(m['pacoteNome']);
            final x = porPac[k] ?? (0, 0.0, 0, 0.0);
            porPac[k] = (x.$1 + (m['tipo'] == 'venda' ? 1 : -1), x.$2 + toDouble(m['valorVenda']), x.$3, x.$4);
          }
          for (final m in usos) {
            final k = str(m['pacoteNome']);
            final x = porPac[k] ?? (0, 0.0, 0, 0.0);
            porPac[k] = (x.$1, x.$2, x.$3 + toInt(m['creditos']), x.$4 + toDouble(m['valorConsumido']));
          }
          // vendas x usos por semana (ou por dia no filtro de 7 dias)
          final porDia = _dias <= 7;
          final nBarras = porDia ? 7 : (_dias / 7).ceil().clamp(1, 53);
          final vend = List<double>.filled(nBarras, 0), usado = List<double>.filled(nBarras, 0);
          int idx(DateTime d) => ((inicioDia(agora).difference(inicioDia(d)).inDays) ~/ (porDia ? 1 : 7)).clamp(0, nBarras - 1);
          for (final m in vendasP) {
            vend[nBarras - 1 - idx(toDate(m['data'])!)] += toDouble(m['valorVenda']);
          }
          for (final m in usos) {
            usado[nBarras - 1 - idx(toDate(m['data'])!)] += toDouble(m['valorConsumido']);
          }
          final vencendo = ativas.where((d) {
            final v = toDate(d.data()['validadeAte']);
            return v != null && !PacotesService.vencido(d.data()) && v.difference(agora).inDays <= 15 && PacotesService.saldo(d.data()) > 0;
          }).toList()
            ..sort((a, b) => toDate(a.data()['validadeAte'])!.compareTo(toDate(b.data()['validadeAte'])!));

          return LayoutBuilder(builder: (context, cx) {
            final largo = cx.maxWidth >= 900;
            final cols = cx.maxWidth >= 1100 ? 5 : (cx.maxWidth >= 700 ? 4 : 2);
            final wKpi = (cx.maxWidth - 24 - (cols - 1) * 8) / cols;
            Widget kpi(String t, String v, IconData i, Color cor, {String? ajuda}) => SizedBox(
                  width: wKpi,
                  child: Tooltip(message: ajuda ?? '', child: _Kpi(titulo: t, valor: v, icone: i, cor: cor)),
                );
            final painelBarb = _Painel(
              titulo: 'Por barbeiro',
              child: porBarb.isEmpty
                  ? _vazio('Nenhum crédito usado no período.')
                  : _Tabela(
                      colunas: const ['Barbeiro', 'Créditos', 'Valor', 'Comissão', 'Barbearia'],
                      linhas: [
                        for (final b in porBarb.values) [b.$1, '${b.$2}', brl(b.$3), brl(b.$4), brl(b.$3 - b.$4)],
                      ],
                    ),
            );
            final painelPac = _Painel(
              titulo: 'Por pacote',
              child: porPac.isEmpty
                  ? _vazio('Nenhuma venda ou uso no período.')
                  : _Tabela(
                      colunas: const ['Pacote', 'Vendas', 'Vendido', 'Créditos usados', 'Valor usado'],
                      linhas: [
                        for (final e in porPac.entries) [e.key.isEmpty ? '—' : e.key, '${e.value.$1}', brl(e.value.$2), '${e.value.$3}', brl(e.value.$4)],
                      ],
                    ),
            );
            final painelGrafico = _Painel(
              titulo: porDia ? 'Vendas e usos por dia' : 'Vendas e usos por semana',
              child: _Barras(a: vend, b: usado, corA: azulMarinho, corB: verdeOk, rotuloA: 'Vendido', rotuloB: 'Usado'),
            );
            final painelVencendo = _Painel(
              titulo: 'Vencem em até 15 dias (${vencendo.length})',
              child: vencendo.isEmpty
                  ? _vazio('Nenhum pacote com crédito vencendo.')
                  : _Tabela(
                      colunas: const ['Cliente', 'Pacote', 'Saldo', 'Vence'],
                      linhas: [
                        for (final d in vencendo.take(10))
                          [str(d.data()['clienteNome']), str(d.data()['pacoteNome']), '${PacotesService.saldo(d.data())}', fmtData(toDate(d.data()['validadeAte'])!)],
                      ],
                    ),
            );
            Widget lado(Widget x, Widget y) => largo
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: x), const SizedBox(width: 10), Expanded(child: y)])
                : Column(children: [x, const SizedBox(height: 10), y]);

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
              Wrap(spacing: 8, runSpacing: 8, children: [
                kpi('Vendido em pacotes', brl(vendido), Icons.card_giftcard, azulMarinho, ajuda: '$qtdVendas venda(s) no período, já descontados os estornos'),
                kpi('Créditos usados', '$creditosUsados (${brl(valorUsado)})', Icons.check_circle_outline, verdeOk,
                    ajuda: 'Valor proporcional (preço do pacote ÷ créditos)'),
                kpi('Comissões geradas', brl(comissoes), Icons.groups_outlined, laranja, ajuda: 'Comissões dos serviços feitos com crédito no período'),
                kpi('Resultado da barbearia', brl(barbearia), Icons.storefront, corSaldo(barbearia), ajuda: 'Valor dos créditos usados menos as comissões'),
                kpi('Créditos disponíveis', '$disponiveis (${brl(valorAberto)})', Icons.confirmation_number_outlined, textoSuave,
                    ajuda: 'Saldo dos clientes hoje: serviço que a barbearia ainda deve'),
                _ComissoesAPagar(largura: wKpi),
              ]),
              const SizedBox(height: 10),
              lado(painelGrafico, painelVencendo),
              const SizedBox(height: 10),
              lado(painelBarb, painelPac),
              const SizedBox(height: 10),
              _Painel(
                titulo: 'Histórico',
                acao: Wrap(spacing: 6, children: [
                  for (final t in const [('todos', 'Tudo'), ('venda', 'Vendas'), ('consumo', 'Usos'), ('estorno', 'Estornos')])
                    ChoiceChip(
                      label: Text(t.$2, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      selected: _tipo == t.$1,
                      onSelected: (_) => setState(() => _tipo = t.$1),
                    ),
                ]),
                child: lista.isEmpty
                    ? _vazio('Nada neste período.')
                    : _Tabela(
                        colunas: const ['Data', 'Tipo', 'Cliente', 'Serviço / pacote', 'Barbeiro', 'Créditos', 'Valor', 'Comissão'],
                        linhas: [
                          for (final m in lista.take(200))
                            [
                              fmtDataHora(toDate(m['data'])!),
                              switch (str(m['tipo'])) { 'venda' => 'Venda', 'consumo' => 'Uso', 'estorno_venda' => 'Estorno venda', _ => 'Estorno uso' },
                              str(m['clienteNome']),
                              str(m['tipo']).contains('venda') ? str(m['pacoteNome']) : str(m['servicoNome']),
                              str(m['profissionalNome']),
                              '${toInt(m['creditos'])}',
                              brl(str(m['tipo']).contains('venda') ? toDouble(m['valorVenda']) : toDouble(m['valorConsumido'])),
                              str(m['tipo']).contains('venda') ? '—' : brl(toDouble(m['comissao'])),
                            ],
                        ],
                      ),
              ),
            ]);
          });
        },
      ),
    );
  }

  Widget _vazio(String t) => Padding(padding: const EdgeInsets.all(12), child: Text(t, style: TextStyle(color: textoSuave)));
}

/// Indicador compacto do painel (título legível no tema claro e escuro, valor numa linha).
class _Kpi extends StatelessWidget {
  final String titulo, valor;
  final IconData icone;
  final Color cor;
  const _Kpi({required this.titulo, required this.valor, required this.icone, required this.cor});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(12), border: Border.all(color: linhaCor)),
        child: Row(children: [
          Icon(icone, color: cor, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(valor, maxLines: 1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: cor)),
              ),
            ]),
          ),
        ]),
      );
}

/// Bloco do painel com título.
class _Painel extends StatelessWidget {
  final String titulo;
  final Widget child;
  final Widget? acao;
  const _Painel({required this.titulo, required this.child, this.acao});
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(12), border: Border.all(color: linhaCor)),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
            if (acao != null) acao!,
          ]),
          const SizedBox(height: 6),
          child,
        ]),
      );
}

/// Tabela compacta: cabe na largura (rola de lado se precisar), linhas baixas.
class _Tabela extends StatelessWidget {
  final List<String> colunas;
  final List<List<String>> linhas;
  const _Tabela({required this.colunas, required this.linhas});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (c, cx) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: cx.maxWidth),
            child: DataTable(
              headingRowHeight: 34,
              dataRowMinHeight: 30,
              dataRowMaxHeight: 36,
              horizontalMargin: 4,
              columnSpacing: 18,
              headingTextStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: textoSuave),
              dataTextStyle: TextStyle(fontSize: 13, color: textoApp),
              columns: [for (var i = 0; i < colunas.length; i++) DataColumn(label: Text(colunas[i]), numeric: i > 0 && _numerica(i))],
              rows: [for (final l in linhas) DataRow(cells: [for (final x in l) DataCell(Text(x))])],
            ),
          ),
        ),
      );
  bool _numerica(int i) => linhas.isNotEmpty && RegExp(r'^(R\$|-?\d|—)').hasMatch(linhas.first[i].trim());
}

/// Gráfico de barras simples (duas séries lado a lado).
class _Barras extends StatelessWidget {
  final List<double> a, b;
  final Color corA, corB;
  final String rotuloA, rotuloB;
  const _Barras({required this.a, required this.b, required this.corA, required this.corB, required this.rotuloA, required this.rotuloB});
  @override
  Widget build(BuildContext context) {
    final maximo = [...a, ...b].fold<double>(0, (m, v) => v > m ? v : m);
    Widget leg(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 4),
          Text(t, style: TextStyle(fontSize: 12, color: textoSuave)),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [leg(corA, '$rotuloA ${brl(a.fold<double>(0, (s, v) => s + v))}'), const SizedBox(width: 12), leg(corB, '$rotuloB ${brl(b.fold<double>(0, (s, v) => s + v))}')]),
      const SizedBox(height: 8),
      SizedBox(
        height: 140,
        child: maximo <= 0
            ? Center(child: Text('Sem movimento no período.', style: TextStyle(color: textoSuave)))
            : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (var i = 0; i < a.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Expanded(child: Tooltip(message: '$rotuloA ${brl(a[i])}', child: Container(height: 2 + 136 * a[i] / maximo, color: corA))),
                        const SizedBox(width: 1),
                        Expanded(child: Tooltip(message: '$rotuloB ${brl(b[i])}', child: Container(height: 2 + 136 * b[i] / maximo, color: corB))),
                      ]),
                    ),
                  ),
              ]),
      ),
    ]);
  }
}

/// Comissões de pacote ainda não pagas (entram no fechamento de comissões de cada barbeiro).
class _ComissoesAPagar extends StatelessWidget {
  final double largura;
  const _ComissoesAPagar({required this.largura});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('comissoes').where('origem', isEqualTo: 'pacote').snapshots(),
      builder: (c, s) {
        final l = s.data?.docs ?? <Doc>[];
        final pend = l.where((d) => d.data()['pagaEm'] == null).fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        final pagas = l.where((d) => d.data()['pagaEm'] != null).fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        return SizedBox(
          width: largura,
          child: Tooltip(
            message: 'Comissões de pacote ainda não pagas (vão para o Fechamento de comissões de cada barbeiro). Já pagas: ${brl(pagas)}',
            child: _Kpi(titulo: 'Comissões a pagar', valor: s.hasData ? brl(pend) : '…', icone: Icons.pending_actions, cor: laranja),
          ),
        );
      },
    );
  }
}
