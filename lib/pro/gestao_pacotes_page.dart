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
        builder: (c, sm) {
          if (sv.hasError) return ErroTela(sv.error);
          if (!sv.hasData) return const Center(child: CircularProgressIndicator());
          final todas = sv.data!.docs;
          final usos = <String, List<Map<String, dynamic>>>{};
          final movsAj = PacotesService.movsComAjustes(sm.data?.docs ?? <Doc>[]);
          for (final m in movsAj) {
            if (m['tipo'] == 'consumo' || m['tipo'] == 'estorno') usos.putIfAbsent(str(m['vendaId']), () => []).add(m);
          }
          final zeradas = movsAj.where((m) => m['tipo'] == 'consumo' && toDouble(m['comissao']) <= 0 && str(m['profissionalId']).isNotEmpty).length;
          final pendentes = todas.where((d) => d.data()['status'] == 'pendente').length;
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
          final lista = todas.where(passa).toList()..sort((a, b) => quando(b.data()).compareTo(quando(a.data())));
          return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 32), children: [
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final f in [
                ('ativos', 'Ativos'),
                ('pendentes', 'Aguardando pagamento${pendentes > 0 ? ' ($pendentes)' : ''}'),
                ('encerrados', 'Encerrados / expirados'),
                ('todos', 'Todos'),
              ])
                ChoiceChip(label: Text(f.$2), selected: _filtro == f.$1, onSelected: (_) => setState(() => _filtro = f.$1)),
            ]),
            if (zeradas > 0)
              Card(
                margin: const EdgeInsets.only(top: 8),
                color: laranja.withAlpha(25),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const Icon(Icons.calculate_outlined, color: laranja),
                    const SizedBox(width: 8),
                    Expanded(child: Text('$zeradas crédito(s) usado(s) com comissão R\$ 0,00', style: const TextStyle(fontWeight: FontWeight.w700))),
                  ]),
                  const SizedBox(height: 4),
                  const Text('Foram fechados quando o barbeiro estava sem % de comissão. Recalcule com a comissão atual e lance no contas a pagar.'),
                  const SizedBox(height: 8),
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
                  ]),
                ),
              ),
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
            for (final d in lista) _cartao(d, usos[d.id] ?? const []),
          ]);
        },
      ),
    );
  }

  Widget _cartao(Doc d, List<Map<String, dynamic>> usos) {
    final m = d.data();
    final pend = m['status'] == 'pendente';
    final enc = PacotesService.encerrado(m);
    final cor = pend ? laranja : (enc ? textoSuave : verdeOk);
    final total = PacotesService.creditosTotais(m), usados = PacotesService.creditosUsados(m);
    final ordenados = [...usos]..sort((a, b) => (toDate(b['data']) ?? DateTime(2000)).compareTo(toDate(a['data']) ?? DateTime(2000)));
    final validade = toDate(m['validadeAte']);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cor.withAlpha(140))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(str(m['clienteNome']).isEmpty ? 'Cliente' : str(m['clienteNome']), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                if (str(m['clienteTelefone']).isNotEmpty) Text(str(m['clienteTelefone']), style: TextStyle(color: textoSuave, fontSize: 12.5)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: cor.withAlpha(30), borderRadius: BorderRadius.circular(20), border: Border.all(color: cor)),
              child: Text(PacotesService.statusTexto(m), style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 6),
          Text('${m['pacoteNome']} • ${brl(toDouble(m['valorVenda']))}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(
            [
              if (pend && toDate(m['pedidoEm']) != null) 'Pedido pelo app em ${fmtDataHora(toDate(m['pedidoEm'])!)}',
              if (!pend && toDate(m['vendidoEm']) != null) 'Pago em ${fmtData(toDate(m['vendidoEm'])!)}${str(m['formaPagamento']).isEmpty ? '' : ' (${m['formaPagamento']})'}',
              if (validade != null) '${PacotesService.vencido(m) ? 'Expirou em' : 'Vale até'} ${fmtData(validade)}',
              if (pend && toInt(m['validadeDias']) > 0) 'Validade de ${toInt(m['validadeDias'])} dias após o pagamento',
            ].join(' • '),
            style: TextStyle(color: textoSuave, fontSize: 12.5),
          ),
          if (!pend) ...[
            const SizedBox(height: 8),
            Row(children: [
              _numero('${total - usados}', 'disponíveis', verdeOk),
              const SizedBox(width: 8),
              _numero('$usados', 'consumidos', azulMarinho),
              const SizedBox(width: 8),
              _numero('$total', 'no total', textoSuave),
            ]),
            const SizedBox(height: 6),
            for (final it in PacotesService.itensDe(m))
              Text('• ${it['nome']}: ${toInt(it['qtd']) - toInt(it['usados'])} de ${toInt(it['qtd'])} disponíveis (${brl(toDouble(it['valorCredito']))} cada)',
                  style: const TextStyle(fontSize: 13)),
          ],
          if (ordenados.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text('Créditos consumidos (${ordenados.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                children: [
                  for (final u in ordenados)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(u['tipo'] == 'estorno' ? Icons.undo : Icons.check_circle, color: u['tipo'] == 'estorno' ? vermelho : verdeOk, size: 20),
                      title: Text('${toDate(u['data']) != null ? fmtDataHora(toDate(u['data'])!) : ''} — ${u['servicoNome']}'
                          '${u['tipo'] == 'estorno' ? ' (estornado)' : ''}'),
                      subtitle: Text([
                        if (str(u['profissionalNome']).isNotEmpty) str(u['profissionalNome']),
                        if (u['osNumero'] != null) 'Comanda ${u['osNumero']}',
                        'comissão ${brl(toDouble(u['comissao']))}',
                      ].join(' • ')),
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
