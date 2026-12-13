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
  final _abertos = <String>{};
  int _limite = 50;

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
            final recalcular = TextButton(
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
            );
            return LayoutBuilder(builder: (context, cx) {
              final largo = cx.maxWidth >= 900;
              final mostrar = lista.take(_limite).toList();
              return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 32), children: [
                // 1) Resumo numa linha
                Wrap(spacing: 8, runSpacing: 6, children: [
                  _pilula(Icons.people_alt_outlined, '${ativos.length} ativos', verdeOk),
                  _pilula(Icons.confirmation_number_outlined, '$creditosDisp créditos a usar • ${brl(valorAberto)}', azulMarinho),
                  _pilula(Icons.hourglass_top, '${pend.length} aguardando • ${brl(aReceber)}', laranja),
                  _pilula(Icons.payments_outlined, 'Comissões ${brl(comissoes)}', textoSuave),
                ]),
                // 2) Avisos (uma linha cada)
                if (pend.isNotEmpty && _filtro != 'pendentes')
                  _alerta(laranja, Icons.hourglass_top, '${pend.length} pacote(s) pedido(s) pelo app esperando o pagamento na barbearia',
                      TextButton(onPressed: () => setState(() => _filtro = 'pendentes'), child: const Text('Ver pedidos'))),
                if (zeradas > 0) _alerta(vermelho, Icons.calculate_outlined, '$zeradas crédito(s) usado(s) com comissão R\$ 0,00', recalcular),
                const SizedBox(height: 10),
                // 3) Filtros e busca
                Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  for (final f in [
                    ('ativos', 'Ativos (${ativos.length})'),
                    ('pendentes', 'Aguardando pagamento (${pend.length})'),
                    ('encerrados', 'Encerrados / expirados${encerrados > 0 ? ' ($encerrados)' : ''}'),
                    ('todos', 'Todos (${todas.length})'),
                  ])
                    ChoiceChip(
                      label: Text(f.$2),
                      visualDensity: VisualDensity.compact,
                      selected: _filtro == f.$1,
                      onSelected: (_) => setState(() {
                        _filtro = f.$1;
                        _limite = 50;
                      }),
                    ),
                  SizedBox(
                    width: largo ? 320 : cx.maxWidth - 24,
                    child: TextField(
                      decoration: rotulo('Buscar cliente, telefone ou pacote').copyWith(prefixIcon: const Icon(Icons.search), isDense: true),
                      onChanged: (v) => setState(() {
                        _busca = v.trim().toLowerCase();
                        _limite = 50;
                      }),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                // 4) Lista compacta (tabela no computador)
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
                  )
                else
                  Container(
                    decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(12), border: Border.all(color: linhaCor)),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      if (largo) _cabecalho(),
                      for (var i = 0; i < mostrar.length; i++) ...[
                        if (i > 0 || largo) Divider(height: 1, color: linhaCor),
                        _linha(mostrar[i], usos[mostrar[i].id] ?? const [], reservados, largo),
                      ],
                    ]),
                  ),
                if (lista.length > mostrar.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Center(
                      child: OutlinedButton(
                        onPressed: () => setState(() => _limite += 50),
                        child: Text('Mostrar mais (${lista.length - mostrar.length} restantes)'),
                      ),
                    ),
                  ),
              ]);
            });
          },
        ),
      ),
    );
  }

  Widget _pilula(IconData ic, String t, Color cor) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(20), border: Border.all(color: cor.withAlpha(90))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(ic, size: 16, color: cor),
          const SizedBox(width: 6),
          Text(t, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: cor == textoSuave ? textoApp : cor)),
        ]),
      );

  Widget _alerta(Color cor, IconData ic, String titulo, Widget acao) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(10), border: Border.all(color: cor)),
        child: Row(children: [
          Icon(ic, color: cor, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          acao,
        ]),
      );

  static const _flex = [26, 22, 22, 13, 13, 4];

  Widget _cabecalho() {
    Widget h(String t, int f, {bool fim = false}) => Expanded(
          flex: f,
          child: Text(t, textAlign: fim ? TextAlign.right : TextAlign.left, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: textoSuave)),
        );
    return Container(
      color: linhaCor.withAlpha(90),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(children: [
        h('Cliente', _flex[0]),
        h('Pacote', _flex[1]),
        h('Créditos disponíveis', _flex[2]),
        h('Validade', _flex[3]),
        h('Situação', _flex[4]),
        const SizedBox(width: 28),
      ]),
    );
  }

  Widget _situacao(Map<String, dynamic> m, Color cor) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: cor.withAlpha(28), borderRadius: BorderRadius.circular(20)),
        child: Text(PacotesService.statusTexto(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 11.5)),
      );

  Widget _barraCreditos(int usados, int total) {
    final resta = total - usados;
    return Row(children: [
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: total <= 0 ? 0 : usados / total,
            minHeight: 6,
            backgroundColor: verdeOk.withAlpha(45),
            color: resta > 0 ? azulMarinho : vermelho,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Text('$resta de $total', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
    ]);
  }

  Widget _linha(Doc d, List<Map<String, dynamic>> usos, Map<String, int> reservados, bool largo) {
    final m = d.data();
    final pend = m['status'] == 'pendente';
    final enc = PacotesService.encerrado(m);
    final cor = pend ? laranja : (enc ? textoSuave : verdeOk);
    final total = PacotesService.creditosTotais(m), usados = PacotesService.creditosUsados(m);
    final validade = toDate(m['validadeAte']);
    final dias = validade == null ? null : inicioDia(validade).difference(inicioDia(DateTime.now())).inDays;
    final corVal = validade == null ? null : (PacotesService.vencido(m) ? vermelho : (dias! <= 15 ? laranja : null));
    final txtVal = validade == null ? (pend ? '${toInt(m['validadeDias'])} dias após pagar' : 'Sem validade') : fmtData(validade);
    final nome = str(m['clienteNome']).isEmpty ? 'Cliente' : str(m['clienteNome']);
    final aberto = _abertos.contains(d.id);
    final reservadoTotal = PacotesService.itensDe(m).fold<int>(0, (a, it) => a + (reservados['${d.id}|${it['servicoId']}'] ?? 0));
    final seta = Icon(aberto ? Icons.expand_less : Icons.expand_more, color: textoSuave);
    final linha = largo
        ? Row(children: [
            Expanded(
              flex: _flex[0],
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nome, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                if (str(m['clienteTelefone']).isNotEmpty) Text(str(m['clienteTelefone']), style: TextStyle(color: textoSuave, fontSize: 11.5)),
              ]),
            ),
            Expanded(
              flex: _flex[1],
              child: Text('${m['pacoteNome']} • ${brl(toDouble(m['valorVenda']))}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            ),
            Expanded(
              flex: _flex[2],
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: pend
                    ? Text('$total créditos', style: TextStyle(fontSize: 12.5, color: textoSuave))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _barraCreditos(usados, total),
                        const SizedBox(height: 2),
                        // resta por serviço: "Barba 2 de 2 · Corte 1 de 2"
                        Text('Resta: ${PacotesService.restaPorServico(m)}', style: TextStyle(fontSize: 11.5, color: textoSuave)),
                      ]),
              ),
            ),
            Expanded(
              flex: _flex[3],
              child: Text(txtVal, style: TextStyle(fontSize: 12.5, color: corVal, fontWeight: corVal != null ? FontWeight.w800 : null)),
            ),
            Expanded(flex: _flex[4], child: Align(alignment: Alignment.centerLeft, child: _situacao(m, cor))),
            SizedBox(width: 28, child: seta),
          ])
        : Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(nome, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                  _situacao(m, cor),
                ]),
                const SizedBox(height: 2),
                Text('${m['pacoteNome']} • ${pend ? '$total créditos' : '${total - usados} de $total disponíveis'} • $txtVal',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: corVal ?? textoSuave, fontSize: 12.5)),
                if (!pend) Text('Resta: ${PacotesService.restaPorServico(m)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ]),
            ),
            seta,
          ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        onTap: () => setState(() => aberto ? _abertos.remove(d.id) : _abertos.add(d.id)),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), child: linha),
      ),
      if (pend && !aberto)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(children: [
            Expanded(child: Text('Pedido pelo app — receber ${brl(toDouble(m['valorVenda']))}', style: TextStyle(fontSize: 12.5, color: textoSuave))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: verdeOk, foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
              onPressed: () => _marcarPago(d),
              child: const Text('Marcar como pago'),
            ),
          ]),
        ),
      if (aberto) _detalhes(d, usos, reservados, reservadoTotal),
    ]);
  }

  Widget _detalhes(Doc d, List<Map<String, dynamic>> usos, Map<String, int> reservados, int reservadoTotal) {
    final m = d.data();
    final pend = m['status'] == 'pendente';
    final ordenados = [...usos]..sort((a, b) => (toDate(b['data']) ?? DateTime(2000)).compareTo(toDate(a['data']) ?? DateTime(2000)));
    final comissaoTotal = usos.fold<double>(0, (a, u) => a + toDouble(u['comissao']));
    TextStyle suave = TextStyle(color: textoSuave, fontSize: 12.5);
    return Container(
      color: linhaCor.withAlpha(40),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          [
            if (pend && toDate(m['pedidoEm']) != null) 'Pedido pelo app em ${fmtDataHora(toDate(m['pedidoEm'])!)}',
            if (!pend && toDate(m['vendidoEm']) != null)
              'Pago em ${fmtData(toDate(m['vendidoEm'])!)}${str(m['formaPagamento']).isEmpty ? '' : ' (${m['formaPagamento']})'}',
            'Valor ${brl(toDouble(m['valorVenda']))}',
            if (!pend) 'Em aberto ${brl(PacotesService.valorEmAberto(m))}',
            if (reservadoTotal > 0) '$reservadoTotal já lançado(s) em comanda aberta',
          ].join(' • '),
          style: suave,
        ),
        const SizedBox(height: 6),
        // por serviço
        for (final it in PacotesService.itensDe(m))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Expanded(flex: 3, child: Text(str(it['nome']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
              Expanded(flex: 4, child: _barraCreditos(toInt(it['usados']), toInt(it['qtd']))),
              const SizedBox(width: 12),
              Text('${brl(toDouble(it['valorCredito']))}/crédito', style: suave),
              if ((reservados['${d.id}|${it['servicoId']}'] ?? 0) > 0) ...[
                const SizedBox(width: 8),
                Text('${reservados['${d.id}|${it['servicoId']}']} em comanda', style: TextStyle(color: laranja, fontSize: 12, fontWeight: FontWeight.w700)),
              ],
            ]),
          ),
        if (ordenados.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Histórico de uso (${ordenados.length}) • comissão ${brl(comissaoTotal)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          const SizedBox(height: 2),
          for (final u in ordenados)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Icon(u['tipo'] == 'estorno' ? Icons.undo : Icons.content_cut, size: 15, color: u['tipo'] == 'estorno' ? vermelho : verdeOk),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    [
                      toDate(u['data']) != null ? fmtDataHora(toDate(u['data'])!) : '',
                      '${u['servicoNome']}${toInt(u['creditos']).abs() > 1 ? ' (${toInt(u['creditos']).abs()}×)' : ''}${u['tipo'] == 'estorno' ? ' (estornado)' : ''}',
                      str(u['profissionalNome']).isEmpty ? 'sem barbeiro' : str(u['profissionalNome']),
                      if (u['osNumero'] != null) 'Comanda ${u['osNumero']}',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                Text(
                  u['tipo'] != 'estorno' && toDouble(u['comissao']) <= 0
                      ? 'sem comissão'
                      : 'comissão ${brl(toDouble(u['comissao']))}${u['ajustada'] == true ? ' (recalc.)' : ''}',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: u['tipo'] != 'estorno' && toDouble(u['comissao']) <= 0 ? vermelho : textoSuave),
                ),
              ]),
            ),
        ],
        if (pend)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 8, children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: verdeOk, foregroundColor: Colors.white),
                onPressed: () => _marcarPago(d),
                icon: const Icon(Icons.check),
                label: const Text('Marcar como pago'),
              ),
              OutlinedButton(
                onPressed: () async {
                  if (await confirmar(context, 'Cancelar o pedido do pacote "${m['pacoteNome']}" de ${m['clienteNome']}?', ok: 'Cancelar pedido')) {
                    await PacotesService.cancelarPedido(d.reference);
                  }
                },
                child: const Text('Cancelar pedido'),
              ),
            ]),
          ),
      ]),
    );
  }
}
