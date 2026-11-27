import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

double totalComanda(Map<String, dynamic> c) => ((c['itens'] as List?) ?? [])
    .whereType<Map>()
    .fold<double>(0, (a, i) => a + toDouble(i['valor']) * (toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd'])));

/// Lista de comandas abertas e fechadas hoje.
class ComandasPage extends StatelessWidget {
  const ComandasPage({super.key});

  Future<void> _nova(BuildContext context) async {
    final id = await AgendaService.abrirComanda();
    if (context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: id)));
  }

  @override
  Widget build(BuildContext context) {
    final hoje = inicioDia(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const Text('Ordens de serviço (O.S.)')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novaComanda',
        shape: const StadiumBorder(),
        onPressed: () => _nova(context),
        icon: const Icon(Icons.add),
        label: const Text('Nova O.S.'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('comandas').where('criadaEm', isGreaterThanOrEqualTo: Timestamp.fromDate(hoje.subtract(const Duration(days: 30)))).snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs.toList()..sort((a, b) => toInt(b.data()['numero']).compareTo(toInt(a.data()['numero'])));
          final abertas = docs.where((d) => d.data()['status'] == 'aberta').toList();
          final fechadas = docs.where((d) {
            final f = toDate(d.data()['fechadaEm']);
            return d.data()['status'] == 'fechada' && f != null && !f.isBefore(hoje);
          }).toList();
          return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
            const Secao('Abertas'),
            if (abertas.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nenhuma O.S. aberta.', style: TextStyle(color: Color(0xFF6B7684)))),
            for (final d in abertas)
              LinhaBorda(
                cor: azulAcao,
                titulo: 'O.S. nº ${d.data()['numero']}',
                subtitulo: '${d.data()['clienteNome']} • ${((d.data()['itens'] as List?) ?? []).length} item(ns)',
                trailing: Text(brl(totalComanda(d.data())), style: const TextStyle(fontWeight: FontWeight.w700)),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: d.id))),
              ),
            const Secao('Fechadas hoje'),
            for (final d in fechadas)
              LinhaBorda(
                cor: verdeOk,
                titulo: 'O.S. nº ${d.data()['numero']}',
                subtitulo: '${d.data()['clienteNome']} • ${d.data()['formaPagamento']}',
                trailing: Text(brl(toDouble(d.data()['total'])), style: const TextStyle(fontWeight: FontWeight.w700, color: verdeOk)),
              ),
          ]);
        },
      ),
    );
  }
}

/// Comanda do cliente: serviços, produtos e gorjeta; ao finalizar, lança tudo automaticamente.
class ComandaPage extends StatefulWidget {
  final String id;
  const ComandaPage({super.key, required this.id});
  @override
  State<ComandaPage> createState() => _ComandaPageState();
}

class _ComandaPageState extends State<ComandaPage> {
  bool _salvando = false;
  DocumentReference<Map<String, dynamic>> get _ref => col('comandas').doc(widget.id);

  Future<void> _addItem(Map<String, dynamic> item) => _ref.update({'itens': FieldValue.arrayUnion([item])});

  Future<String?> _escolherProf() async {
    final profs = (await col('profissionais').orderBy('nome').get()).docs.where((d) => d.data()['ativo'] != false).toList();
    if (!mounted) return null;
    if (profs.length == 1) return profs.first.id;
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Profissional', style: TextStyle(fontWeight: FontWeight.w700))),
          for (final p in profs) ListTile(title: Text(str(p.data()['nome'])), onTap: () => Navigator.pop(c, p.id)),
        ]),
      ),
    );
  }

  Future<void> _addServico() async {
    final servs = (await col('servicos').orderBy('nome').get()).docs.where((d) => d.data()['ativo'] != false).toList();
    if (!mounted) return;
    final sid = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Adicionar serviço', style: TextStyle(fontWeight: FontWeight.w700))),
          for (final s in servs)
            ListTile(title: Text(str(s.data()['nome'])), trailing: Text(brl(toDouble(s.data()['preco']))), onTap: () => Navigator.pop(c, s.id)),
        ]),
      ),
    );
    if (sid == null) return;
    final pid = await _escolherProf();
    if (pid == null) return;
    final s = servs.firstWhere((e) => e.id == sid).data();
    final p = (await col('profissionais').doc(pid).get()).data() ?? {};
    await _addItem({
      'tipo': 'servico',
      'nome': str(s['nome']),
      'valor': toDouble(s['preco']),
      'qtd': 1,
      'servicoId': sid,
      'profissionalId': pid,
      'profissionalNome': str(p['nome']),
      'k': DateTime.now().microsecondsSinceEpoch,
    });
  }

  Future<void> _addProduto() async {
    final itens = (await col('estoque_itens').orderBy('nome').get()).docs.where((d) => toDouble(d.data()['precoVenda']) > 0).toList();
    if (!mounted) return;
    final escolha = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Adicionar produto', style: TextStyle(fontWeight: FontWeight.w700))),
          if (itens.isEmpty)
            const ListTile(subtitle: Text('Para vender produtos, informe o "preço de venda" no cadastro do item em Estoque.')),
          for (final i in itens)
            ListTile(
              title: Text(str(i.data()['nome'])),
              subtitle: Text('Estoque: ${fmtNum(toDouble(i.data()['quantidade']))}'),
              trailing: Text(brl(toDouble(i.data()['precoVenda']))),
              onTap: () => Navigator.pop(c, i.id),
            ),
          ListTile(leading: const Icon(Icons.edit), title: const Text('Item avulso (digitar)'), onTap: () => Navigator.pop(c, '')),
        ]),
      ),
    );
    if (escolha == null) return;
    if (escolha.isEmpty) {
      final r = await _dialogoValor('Item avulso', comNome: true);
      if (r != null) await _addItem({'tipo': 'produto', 'nome': r.$1, 'valor': r.$2, 'qtd': 1, 'k': DateTime.now().microsecondsSinceEpoch});
      return;
    }
    final i = itens.firstWhere((e) => e.id == escolha).data();
    await _addItem({
      'tipo': 'produto',
      'nome': str(i['nome']),
      'valor': toDouble(i['precoVenda']),
      'qtd': 1,
      'estoqueItemId': escolha,
      'k': DateTime.now().microsecondsSinceEpoch,
    });
  }

  Future<void> _addGorjeta() async {
    final r = await _dialogoValor('Gorjeta');
    if (r == null) return;
    final pid = await _escolherProf();
    if (pid == null) return;
    final p = (await col('profissionais').doc(pid).get()).data() ?? {};
    await _addItem({
      'tipo': 'gorjeta',
      'nome': 'Gorjeta',
      'valor': r.$2,
      'qtd': 1,
      'profissionalId': pid,
      'profissionalNome': str(p['nome']),
      'k': DateTime.now().microsecondsSinceEpoch,
    });
  }

  Future<(String, double)?> _dialogoValor(String titulo, {bool comNome = false}) async {
    final nome = TextEditingController();
    final valor = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titulo),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (comNome) ...[TextField(controller: nome, decoration: rotulo('Descrição')), espaco],
          TextField(controller: valor, keyboardType: tecladoValor, autofocus: !comNome, decoration: rotulo('Valor', prefixo: r'R$ ')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Adicionar')),
        ],
      ),
    );
    if (ok != true || parseNum(valor.text) <= 0) return null;
    return (nome.text.trim().isEmpty ? 'Item avulso' : nome.text.trim(), parseNum(valor.text));
  }

  Future<void> _trocarCliente(String atual) async {
    final ctl = TextEditingController(text: atual == 'Sem cadastro' ? '' : atual);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cliente'),
        content: TextField(controller: ctl, textCapitalization: TextCapitalization.words, decoration: rotulo('Nome do cliente')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok == true) await _ref.update({'clienteNome': ctl.text.trim().isEmpty ? 'Sem cadastro' : ctl.text.trim()});
  }

  Future<void> _finalizar(Map<String, dynamic> c) async {
    if (((c['itens'] as List?) ?? []).isEmpty) return aviso(context, 'Adicione pelo menos um item.');
    setState(() => _salvando = true);
    try {
      final total = await AgendaService.finalizarComanda(widget.id, c, str(c['formaPagamento']).isEmpty ? 'Pix' : str(c['formaPagamento']));
      if (!mounted) return;
      aviso(context, 'O.S. finalizada: ${brl(total)} no caixa, comissões e estoque lançados.');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) aviso(context, 'Erro ao finalizar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Widget _chip(String t, Color fundo, Color texto, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Material(
          color: fundo,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(t, style: TextStyle(color: texto, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _ref.snapshots(),
      builder: (context, s) {
        final c = s.data?.data();
        final aberta = c?['status'] == 'aberta';
        return Scaffold(
          appBar: AppBar(
            title: Text(c == null ? 'O.S.' : 'O.S. nº ${c['numero']}'),
            actions: [
              if (aberta)
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: vermelho),
                  onPressed: () async {
                    if (await confirmar(context, 'Excluir esta O.S.?', ok: 'Excluir')) {
                      final ag = str(c!['agendamentoId']);
                      await _ref.delete();
                      if (ag.isNotEmpty) await col('agendamentos').doc(ag).update({'comandaId': null});
                      if (context.mounted) Navigator.pop(context);
                    }
                  },
                ),
            ],
          ),
          body: c == null
              ? (s.hasData ? const Vazio('O.S. não encontrada.') : const Center(child: CircularProgressIndicator()))
              : Column(children: [
                  Expanded(
                    child: ListView(children: [
                      const Secao('Cliente'),
                      ListTile(
                        leading: const CircleAvatar(backgroundColor: Color(0xFFDBE2EA), child: Icon(Icons.person, color: Colors.white)),
                        title: Text(str(c['clienteNome']), style: const TextStyle(fontWeight: FontWeight.w600)),
                        trailing: aberta ? const Icon(Icons.chevron_right) : null,
                        onTap: aberta ? () => _trocarCliente(str(c['clienteNome'])) : null,
                      ),
                      const Secao('Itens'),
                      for (final i in ((c['itens'] as List?) ?? []).whereType<Map>())
                        LinhaBorda(
                          cor: azulMarinho,
                          titulo: str(i['nome']),
                          subtitulo: str(i['profissionalNome']).isEmpty ? (i['tipo'] == 'produto' ? 'Produto' : '') : str(i['profissionalNome']),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text('${fmtNum(toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd']))} und  ',
                                style: const TextStyle(color: Color(0xFF6B7684), fontSize: 13)),
                            Text(brl(toDouble(i['valor'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                            if (aberta)
                              IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => _ref.update({'itens': FieldValue.arrayRemove([i])}),
                              ),
                          ]),
                        ),
                      if (aberta)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                          child: Row(children: [
                            _chip('+ produto', const Color(0xFFDBE7FB), const Color(0xFF1D4FA0), _addProduto),
                            _chip('+ serviço', const Color(0xFFF3D9F6), const Color(0xFF8B2FA0), _addServico),
                            _chip('+ gorjeta', const Color(0xFFD9F5DC), const Color(0xFF237A3B), _addGorjeta),
                          ]),
                        ),
                    ]),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(children: [
                        Row(children: [
                          const Expanded(child: Text('Pagamento', style: TextStyle(color: Color(0xFF6B7684), fontSize: 16))),
                          DropdownButton<String>(
                            value: formasPagamento.contains(str(c['formaPagamento'])) ? str(c['formaPagamento']) : 'Pix',
                            underline: const SizedBox(),
                            style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF16202C), fontSize: 16),
                            items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
                            onChanged: aberta ? (v) => _ref.update({'formaPagamento': v}) : null,
                          ),
                        ]),
                        const Divider(),
                        Row(children: [
                          const Expanded(child: Text('Valor total', style: TextStyle(color: Color(0xFF6B7684), fontSize: 18))),
                          Text(brl(aberta ? totalComanda(c) : toDouble(c['total'])),
                              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                        ]),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: (!aberta || _salvando) ? null : () => _finalizar(c),
                            child: Text(aberta ? 'Finalizar' : 'O.S. finalizada'),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ]),
        );
      },
    );
  }
}
