import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/pacotes_service.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'pacotes_relatorio_page.dart';

/// Menu › Gestão de pacotes: todos os pacotes vendidos (ativos, aguardando pagamento e encerrados),
/// com o cliente, os créditos disponíveis e os consumidos (com as datas). Aba "Relatório" com os números.
class GestaoPacotesPage extends StatelessWidget {
  const GestaoPacotesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(children: [
        Material(
          color: superficie,
          child: const TabBar(tabs: [Tab(text: 'Pacotes dos clientes'), Tab(text: 'Relatório')]),
        ),
        const Expanded(child: TabBarView(children: [_ListaPacotes(), PacotesRelatorioPage()])),
      ]),
    );
  }
}

class _ListaPacotes extends StatefulWidget {
  const _ListaPacotes();
  @override
  State<_ListaPacotes> createState() => _ListaPacotesState();
}

class _ListaPacotesState extends State<_ListaPacotes> {
  String _filtro = 'ativos'; // ativos | pendentes | encerrados | todos
  String _busca = '';

  Future<void> _marcarPago(Doc d) async {
    final formas = formasPagamento.where((f) => f != 'Pacote' && f != 'Pago pelo app').toList();
    final forma = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('Receber ${brl(toDouble(d.data()['valorVenda']))} de ${d.data()['clienteNome']}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('Pacote "${d.data()['pacoteNome']}". Como foi pago?'),
          ),
          for (final f in formas) ListTile(leading: const Icon(Icons.payments_outlined), title: Text(f), onTap: () => Navigator.pop(c, f)),
        ]),
      ),
    );
    if (forma == null || !mounted) return;
    try {
      await PacotesService.confirmarPagamento(d.id, formaPagamento: forma);
      if (mounted) aviso(context, 'Pagamento registrado: o valor entrou no financeiro e os créditos estão liberados.');
    } catch (e) {
      if (mounted) aviso(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: PacotesService.vendas.snapshots(),
      builder: (c, sv) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: PacotesService.movs.snapshots(),
        builder: (c, sm) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: col('comandas').where('status', isEqualTo: 'aberta').snapshots(),
          builder: (c, sc) {
            if (sv.hasError) return ErroTela(sv.error);
            if (!sv.hasData) return const Center(child: CircularProgressIndicator());
            final todas = sv.data!.docs;
            final usos = <String, List<Map<String, dynamic>>>{};
            final movsAj = PacotesService.movsComAjustes(sm.data?.docs ?? <Doc>[]);
            for (final m in movsAj) {
              if (m['tipo'] == 'consumo' || m['tipo'] == 'estorno') usos.putIfAbsent(str(m['vendaId']), () => []).add(m);
            }
            // créditos já lançados em comandas abertas (ainda não usados de fato)
            final reservados = <String, int>{};
            for (final cm in sc.data?.docs ?? <Doc>[]) {
              for (final i in ((cm.data()['itens'] as List?) ?? const []).whereType<Map>()) {
                if (str(i['pacoteVendaId']).isEmpty) continue;
                final k = '${i['pacoteVendaId']}|${i['servicoId']}';
                reservados[k] = (reservados[k] ?? 0) + (toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd']).round());
              }
            }
            final zeradas = movsAj.where((m) => m['tipo'] == 'consumo' && toDouble(m['comissao']) <= 0 && str(m['profissionalId']).isNotEmpty).length;
            final ativos = todas.where((d) => d.data()['status'] == 'ativo' && !PacotesService.encerrado(d.data())).toList();
            final pend = todas.where((d) => d.data()['status'] == 'pendente').toList();
            final encerrados = todas.where((d) => PacotesService.encerrado(d.data())).length;
            final creditosDisp = ativos.fold<int>(0, (a, d) => a + PacotesService.saldo(d.data()));
            final valorAberto = ativos.fold<double>(0, (a, d) => a + PacotesService.valorEmAberto(d.data()));
            final aReceber = pend.fold<double>(0, (a, d) => a + toDouble(d.data()['valorVenda']));
            final comissoes = movsAj.where((m) => m['tipo'] == 'consumo' || m['tipo'] == 'estorno').fold<double>(0, (a, m) => a + toDouble(m['comissao']));
            bool passa(Doc d) {
              final m = d.data();
              if (_busca.isNotEmpty && !'${m['clienteNome']} ${m['clienteTelefone']} ${m['pacoteNome']}'.toLowerCase().contains(_busca)) return false;
              return switch (_filtro) {
                'pendentes' => m['status'] == 'pendente',
                'encerrados' => PacotesService.encerrado(m),
                'ativos' => m['status'] == 'ativo' && !PacotesService.encerrado(m),
                _ => true,
              };
            }

            DateTime quando(Map<String, dynamic> m) => toDate(m['vendidoEm']) ?? toDate(m['pedidoEm']) ?? DateTime(2000);
            final lista = todas.where(passa).toList()
              ..sort((a, b) {
                // ativos: o que vence primeiro no topo; demais: mais recentes primeiro
                if (_filtro == 'ativos') {
                  return (toDate(a.data()['validadeAte']) ?? DateTime(2999)).compareTo(toDate(b.data()['validadeAte']) ?? DateTime(2999));
                }
                return quando(b.data()).compareTo(quando(a.data()));
              });
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              // 1) Resumo
              LayoutBuilder(builder: (c, cx) {
                final w = cx.maxWidth >= 700 ? (cx.maxWidth - 24) / 4 : (cx.maxWidth - 8) / 2;
                return Wrap(spacing: 8, runSpacing: 8, children: [
                  _resumo(w, Icons.people_alt_outlined, '${ativos.length}', 'pacotes ativos', verdeOk),
                  _resumo(w, Icons.confirmation_number_outlined, '$creditosDisp', 'créditos a usar (${brl(valorAberto)})', azulMarinho),
                  _resumo(w, Icons.hourglass_top, '${pend.length}', 'esperando pagamento (${brl(aReceber)})', laranja),
                  _resumo(w, Icons.payments_outlined, brl(comissoes), 'comissão de pacotes', textoSuave),
                ]);
              }),
              // 2) O que precisa de atenção
              if (pend.isNotEmpty && _filtro != 'pendentes')
                _alerta(
                  laranja,
                  Icons.hourglass_top,
                  '${pend.length} pacote(s) pedido(s) pelo app esperando o pagamento na barbearia',
                  'Ao receber, toque em "Marcar como pago": o valor entra no financeiro e os créditos são liberados.',
                  TextButton(onPressed: () => setState(() => _filtro = 'pendentes'), child: const Text('Ver pedidos')),
                ),
              if (zeradas > 0)
                _alerta(
                  vermelho,
                  Icons.calculate_outlined,
                  '$zeradas crédito(s) usado(s) com comissão R\$ 0,00',
                  'Foram fechados quando o barbeiro estava sem % de comissão. Recalcule com a comissão atual de Equipe e lance no contas a pagar.',
                  FilledButton(
                    onPressed: () async {
                      if (!await confirmar(context,
                          'Recalcular as comissões zeradas com a comissão atual de cada barbeiro (Equipe) e lançar no contas a pagar?',
                          ok: 'Recalcular')) return;
                      try {
                        final (n, v) = await PacotesService.recalcularComissoesZeradas();
                        if (!context.mounted) return;
                        aviso(context, n == 0
                            ? 'Nada para recalcular: confira se o barbeiro tem % de comissão em Equipe.'
                            : '$n comissão(ões) recalculada(s): ${brl(v)} lançado(s) no contas a pagar.');
                      } catch (e) {
                        if (context.mounted) aviso(context, '$e');
                      }
                    },
                    child: const Text('Recalcular comissões zeradas'),
                  ),
                ),
              const SizedBox(height: 12),
              // 3) Filtros e busca
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final f in [
                  ('ativos', 'Ativos (${ativos.length})'),
                  ('pendentes', 'Aguardando pagamento (${pend.length})'),
                  ('encerrados', 'Encerrados / expirados'),
                  ('todos', 'Todos (${todas.length})'),
                ])
                  ChoiceChip(
                    label: Text(f.$1 == 'encerrados' && encerrados > 0 ? '${f.$2} ($encerrados)' : f.$2),
                    selected: _filtro == f.$1,
                    onSelected: (_) => setState(() => _filtro = f.$1),
                  ),
              ]),
              const SizedBox(height: 8),
              TextField(
                decoration: rotulo('Buscar cliente, telefone ou pacote').copyWith(prefixIcon: const Icon(Icons.search)),
                onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 8),
              if (lista.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    switch (_filtro) {
                      'pendentes' => 'Nenhum pacote aguardando pagamento.',
                      'encerrados' => 'Nenhum pacote encerrado.',
                      'ativos' => 'Nenhum pacote ativo. Os pacotes vendidos na comanda ou comprados pelo app aparecem aqui.',
                      _ => 'Nenhum pacote vendido ainda.',
                    },
                    textAlign: TextAlign.center,
                    style: TextStyle(color: textoSuave),
                  ),
                ),
              for (final d in lista) _cartao(d, usos[d.id] ?? const [], reservados),
            ]);
          },
        ),
      ),
    );
  }

  Widget _resumo(double w, IconData ic, String v, String t, Color cor) => SizedBox(
        width: w,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(14), border: Border.all(color: cor.withAlpha(90))),
          child: Row(children: [
            Icon(ic, color: cor),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: cor)),
                Text(t, style: TextStyle(fontSize: 11.5, color: textoSuave)),
              ]),
            ),
          ]),
        ),
      );

  Widget _alerta(Color cor, IconData ic, String titulo, String texto, Widget acao) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(14), border: Border.all(color: cor)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(ic, color: cor),
            const SizedBox(width: 8),
            Expanded(child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 4),
          Text(texto, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerRight, child: acao),
        ]),
      );

  Widget _cartao(Doc d, List<Map<String, dynamic>> usos, Map<String, int> reservados) {
    final m = d.data();
    final pend = m['status'] == 'pendente';
    final enc = PacotesService.encerrado(m);
    final cor = pend ? laranja : (enc ? textoSuave : verdeOk);
    final total = PacotesService.creditosTotais(m), usados = PacotesService.creditosUsados(m);
    final ordenados = [...usos]..sort((a, b) => (toDate(b['data']) ?? DateTime(2000)).compareTo(toDate(a['data']) ?? DateTime(2000)));
    final validade = toDate(m['validadeAte']);
    final dias = validade == null ? null : inicioDia(validade).difference(inicioDia(DateTime.now())).inDays;
    final nome = str(m['clienteNome']).isEmpty ? 'Cliente' : str(m['clienteNome']);
    final comissaoTotal = usos.fold<double>(0, (a, u) => a + toDouble(u['comissao']));
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cor.withAlpha(140))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // cabeçalho: cliente e situação
          Row(children: [
            CircleAvatar(radius: 18, backgroundColor: cor.withAlpha(40), child: Text(nome.characters.first.toUpperCase(), style: TextStyle(color: cor, fontWeight: FontWeight.w900))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nome, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                Text([
                  str(m['pacoteNome']),
                  brl(toDouble(m['valorVenda'])),
                  if (str(m['clienteTelefone']).isNotEmpty) str(m['clienteTelefone']),
                ].join(' • '), style: TextStyle(color: textoSuave, fontSize: 12.5)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: cor.withAlpha(30), borderRadius: BorderRadius.circular(20), border: Border.all(color: cor)),
              child: Text(PacotesService.statusTexto(m), style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 8),
          // datas
          Wrap(spacing: 12, runSpacing: 2, children: [
            if (pend && toDate(m['pedidoEm']) != null) _info(Icons.phone_iphone, 'Pedido pelo app em ${fmtDataHora(toDate(m['pedidoEm'])!)}'),
            if (!pend && toDate(m['vendidoEm']) != null)
              _info(Icons.check_circle_outline, 'Pago em ${fmtData(toDate(m['vendidoEm'])!)}${str(m['formaPagamento']).isEmpty ? '' : ' (${m['formaPagamento']})'}'),
            if (validade != null)
              _info(Icons.event, PacotesService.vencido(m) ? 'Expirou em ${fmtData(validade)}' : 'Vale até ${fmtData(validade)}${dias != null && dias <= 15 ? ' (faltam $dias dias)' : ''}',
                  cor: PacotesService.vencido(m) ? vermelho : (dias != null && dias <= 15 ? laranja : null)),
            if (pend && toInt(m['validadeDias']) > 0) _info(Icons.event, 'Validade de ${toInt(m['validadeDias'])} dias após o pagamento'),
          ]),
          if (!pend) ...[
            const SizedBox(height: 10),
            Row(children: [
              _numero('${total - usados}', 'disponíveis', verdeOk),
              const SizedBox(width: 8),
              _numero('$usados', 'usados', azulMarinho),
              const SizedBox(width: 8),
              _numero('$total', 'comprados', textoSuave),
            ]),
            const SizedBox(height: 10),
            // um por serviço: barra de uso
            for (final it in PacotesService.itensDe(m)) _linhaServico(d.id, it, reservados),
          ] else ...[
            const SizedBox(height: 8),
            for (final it in PacotesService.itensDe(m)) Text('• ${toInt(it['qtd'])}× ${it['nome']}', style: const TextStyle(fontSize: 13)),
          ],
          if (ordenados.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text('Histórico de uso (${ordenados.length}) • comissão ${brl(comissaoTotal)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                children: [
                  for (final u in ordenados)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(u['tipo'] == 'estorno' ? Icons.undo : Icons.content_cut, color: u['tipo'] == 'estorno' ? vermelho : verdeOk, size: 20),
                      title: Text('${toDate(u['data']) != null ? fmtDataHora(toDate(u['data'])!) : ''} — ${u['servicoNome']}'
                          '${toInt(u['creditos']).abs() > 1 ? ' (${toInt(u['creditos']).abs()}×)' : ''}${u['tipo'] == 'estorno' ? ' (estornado)' : ''}'),
                      subtitle: Text([
                        str(u['profissionalNome']).isEmpty ? 'sem barbeiro' : str(u['profissionalNome']),
                        if (u['osNumero'] != null) 'Comanda ${u['osNumero']}',
                      ].join(' • ')),
                      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(brl(toDouble(u['comissao'])),
                            style: TextStyle(fontWeight: FontWeight.w800, color: u['tipo'] != 'estorno' && toDouble(u['comissao']) <= 0 ? vermelho : null)),
                        Text(u['tipo'] != 'estorno' && toDouble(u['comissao']) <= 0 ? 'sem comissão' : 'comissão${u['ajustada'] == true ? ' (recalculada)' : ''}',
                            style: TextStyle(fontSize: 11, color: textoSuave)),
                      ]),
                    ),
                ],
              ),
            ),
          if (pend)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: verdeOk, foregroundColor: Colors.white),
                    onPressed: () => _marcarPago(d),
                    icon: const Icon(Icons.check),
                    label: const Text('Marcar como pago'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () async {
                    if (await confirmar(context, 'Cancelar o pedido do pacote "${m['pacoteNome']}" de ${m['clienteNome']}?', ok: 'Cancelar pedido')) {
                      await PacotesService.cancelarPedido(d.reference);
                    }
                  },
                  child: const Text('Cancelar'),
                ),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _info(IconData ic, String t, {Color? cor}) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(ic, size: 14, color: cor ?? textoSuave),
        const SizedBox(width: 4),
        Text(t, style: TextStyle(color: cor ?? textoSuave, fontSize: 12.5, fontWeight: cor != null ? FontWeight.w700 : null)),
      ]);

  Widget _linhaServico(String vendaId, Map<String, dynamic> it, Map<String, int> reservados) {
    final qtd = toInt(it['qtd']), usados = toInt(it['usados']);
    final resta = qtd - usados;
    final res = reservados['$vendaId|${it['servicoId']}'] ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(str(it['nome']), style: const TextStyle(fontWeight: FontWeight.w700))),
          Text('$usados de $qtd usados • $resta disponíveis', style: TextStyle(fontSize: 12.5, color: resta > 0 ? null : vermelho)),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: qtd <= 0 ? 0 : usados / qtd,
            minHeight: 8,
            backgroundColor: verdeOk.withAlpha(40),
            color: resta > 0 ? azulMarinho : vermelho,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Crédito vale ${brl(toDouble(it['valorCredito']))}'
          '${res > 0 ? ' • $res já lançado(s) em comanda aberta' : ''}',
          style: TextStyle(fontSize: 11.5, color: res > resta ? vermelho : textoSuave),
        ),
      ]),
    );
  }

  Widget _numero(String v, String t, Color cor) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(12)),
          child: Column(children: [
            Text(v, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: cor)),
            Text(t, style: TextStyle(fontSize: 11.5, color: textoSuave)),
          ]),
        ),
      );
}
