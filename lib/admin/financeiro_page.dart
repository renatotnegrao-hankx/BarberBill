import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/util.dart';
import '../core/widgets.dart';

const categoriasReceber = ['Serviços', 'Pacotes', 'Assinaturas', 'Venda de produtos', 'Outras receitas'];
const categoriasPagar = [
  'Comissões de terceiros',
  'Compra de materiais',
  'Aluguel',
  'Água / luz / internet',
  'Impostos',
  'Contador',
  'Marketing',
  'Manutenção',
  'Outras despesas',
];

/// Contas a receber e contas a pagar.
class FinanceiroPage extends StatelessWidget {
  final int inicial;
  const FinanceiroPage({super.key, this.inicial = 0});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: inicial,
      child: const Column(children: [
        TabBar(tabs: [Tab(text: 'A receber'), Tab(text: 'A pagar')]),
        Expanded(child: TabBarView(children: [_ListaLancamentos(tipo: 'receber'), _ListaLancamentos(tipo: 'pagar')])),
      ]),
    );
  }
}

class _ListaLancamentos extends StatefulWidget {
  final String tipo;
  const _ListaLancamentos({required this.tipo});
  @override
  State<_ListaLancamentos> createState() => _ListaLancamentosState();
}

class _ListaLancamentosState extends State<_ListaLancamentos> with AutomaticKeepAliveClientMixin {
  DateTime _mes = inicioMes(DateTime.now());
  String _filtro = 'todos'; // todos | aberto | pago

  @override
  bool get wantKeepAlive => true;

  bool get _receber => widget.tipo == 'receber';

  Future<void> _acoes(Doc d) async {
    final m = d.data();
    await showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(str(m['descricao'])),
            subtitle: Text('${brl(toDouble(m['valor']))} • vence ${fmtData(toDate(m['vencimento'])!)}'),
          ),
          const Divider(),
          if (m['status'] == 'aberto')
            ListTile(
              leading: const Icon(Icons.check_circle, color: Colors.greenAccent),
              title: Text(_receber ? 'Marcar como recebido' : 'Marcar como pago'),
              onTap: () {
                Navigator.pop(c);
                _baixar(d);
              },
            )
          else
            ListTile(
              leading: const Icon(Icons.undo),
              title: const Text('Voltar para "em aberto"'),
              onTap: () async {
                Navigator.pop(c);
                await d.reference.update({'status': 'aberto', 'dataPagamento': null});
              },
            ),
          ListTile(
            leading: const Icon(Icons.edit),
            title: const Text('Editar'),
            onTap: () {
              Navigator.pop(c);
              editarLancamento(context, widget.tipo, d);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
            title: const Text('Excluir'),
            onTap: () async {
              Navigator.pop(c);
              if (await confirmar(context, 'Excluir este lançamento?', ok: 'Excluir')) await d.reference.delete();
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _baixar(Doc d) async {
    DateTime data = inicioDia(DateTime.now());
    String forma = str(d.data()['formaPagamento']).isEmpty ? 'Pix' : str(d.data()['formaPagamento']);
    if (!formasPagamento.contains(forma)) forma = 'Outro';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(_receber ? 'Confirmar recebimento' : 'Confirmar pagamento'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            CampoData(rotulo: 'Data', data: data, onChanged: (v) => setS(() => data = v)),
            espaco,
            DropdownButtonFormField<String>(
              initialValue: forma,
              decoration: rotulo('Forma'),
              items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
              onChanged: (v) => forma = v ?? forma,
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirmar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final agora = DateTime.now();
    await d.reference.update({
      'status': 'pago',
      'dataPagamento': Timestamp.fromDate(DateTime(data.year, data.month, data.day, agora.hour, agora.minute)),
      'formaPagamento': forma,
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novo${widget.tipo}',
        icon: const Icon(Icons.add),
        label: Text(_receber ? 'A receber' : 'A pagar'),
        onPressed: () => editarLancamento(context, widget.tipo),
      ),
      body: Column(children: [
        SeletorMes(mes: _mes, onChanged: (m) => setState(() => _mes = m)),
        SegmentedButton<String>(
          segments: [
            const ButtonSegment(value: 'todos', label: Text('Todos')),
            const ButtonSegment(value: 'aberto', label: Text('Em aberto')),
            ButtonSegment(value: 'pago', label: Text(_receber ? 'Recebidos' : 'Pagos')),
          ],
          selected: {_filtro},
          onSelectionChanged: (s) => setState(() => _filtro = s.first),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: col('lancamentos')
                .where('vencimento', isGreaterThanOrEqualTo: Timestamp.fromDate(_mes))
                .where('vencimento', isLessThan: Timestamp.fromDate(proximoMes(_mes)))
                .orderBy('vencimento')
                .snapshots(),
            builder: (c, s) {
              if (s.hasError) return ErroTela(s.error);
              if (!s.hasData) return const Center(child: CircularProgressIndicator());
              final todos = s.data!.docs.where((d) => d.data()['tipo'] == widget.tipo).toList();
              final aberto = todos.where((d) => d.data()['status'] == 'aberto').fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
              final pago = todos.where((d) => d.data()['status'] == 'pago').fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
              final lista = todos.where((d) => _filtro == 'todos' || d.data()['status'] == _filtro).toList();
              final hoje = inicioDia(DateTime.now());
              return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                Row(children: [
                  Expanded(child: Indicador(titulo: 'Em aberto', valor: brl(aberto), icone: Icons.schedule, cor: Colors.orangeAccent)),
                  Expanded(
                    child: Indicador(
                      titulo: _receber ? 'Recebido' : 'Pago',
                      valor: brl(pago),
                      icone: Icons.check,
                      cor: Colors.greenAccent,
                    ),
                  ),
                ]),
                if (lista.isEmpty) const Vazio('Nenhum lançamento neste mês.', icone: Icons.receipt),
                for (final d in lista)
                  Builder(builder: (context) {
                    final m = d.data();
                    final venc = toDate(m['vencimento'])!;
                    final pg = m['status'] == 'pago';
                    final atrasado = !pg && venc.isBefore(hoje);
                    return Card(
                      child: ListTile(
                        onTap: () => _acoes(d),
                        leading: Icon(
                          pg ? Icons.check_circle : (atrasado ? Icons.error : Icons.schedule),
                          color: pg ? Colors.greenAccent : (atrasado ? Colors.redAccent : Colors.orangeAccent),
                        ),
                        title: Text(str(m['descricao'])),
                        subtitle: Text('${str(m['categoria'])} • vence ${fmtData(venc)}'
                            '${pg ? '\n${_receber ? 'Recebido' : 'Pago'} em ${fmtData(toDate(m['dataPagamento']) ?? venc)} (${str(m['formaPagamento'])})' : (atrasado ? '\nEM ATRASO' : '')}'),
                        isThreeLine: pg || atrasado,
                        trailing: Text(brl(toDouble(m['valor'])), style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    );
                  }),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

/// Novo lançamento (com repetição mensal opcional) ou edição.
Future<void> editarLancamento(BuildContext context, String tipo, [Doc? d]) async {
  final m = d?.data() ?? {};
  final receber = tipo == 'receber';
  final cats = receber ? categoriasReceber : categoriasPagar;
  final desc = TextEditingController(text: str(m['descricao']));
  final valor = TextEditingController(text: m['valor'] == null ? '' : toDouble(m['valor']).toStringAsFixed(2).replaceAll('.', ','));
  final pessoa = TextEditingController(text: str(m[receber ? 'cliente' : 'fornecedor']));
  final repetir = TextEditingController(text: '1');
  String cat = cats.contains(str(m['categoria'])) ? str(m['categoria']) : cats.first;
  DateTime venc = toDate(m['vencimento']) ?? inicioDia(DateTime.now());
  bool jaPago = m['status'] == 'pago';
  String forma = formasPagamento.contains(str(m['formaPagamento'])) ? str(m['formaPagamento']) : 'Pix';

  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(d == null ? (receber ? 'Nova conta a receber' : 'Nova conta a pagar') : 'Editar lançamento'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: desc, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Descrição')),
            espaco,
            TextField(controller: valor, keyboardType: tecladoValor, decoration: rotulo('Valor', prefixo: r'R$ ')),
            espaco,
            DropdownButtonFormField<String>(
              initialValue: cat,
              isExpanded: true,
              decoration: rotulo('Categoria'),
              items: [for (final x in cats) DropdownMenuItem(value: x, child: Text(x))],
              onChanged: (v) => cat = v ?? cat,
            ),
            espaco,
            TextField(controller: pessoa, decoration: rotulo(receber ? 'Cliente (opcional)' : 'Fornecedor (opcional)')),
            espaco,
            CampoData(rotulo: 'Vencimento', data: venc, onChanged: (v) => setS(() => venc = v)),
            if (d == null) ...[
              espaco,
              TextField(
                controller: repetir,
                keyboardType: TextInputType.number,
                decoration: rotulo('Repetir por quantos meses?', ajuda: '1 = só este mês (ex.: aluguel = 12)'),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(receber ? 'Já recebido' : 'Já pago'),
              value: jaPago,
              onChanged: (v) => setS(() => jaPago = v),
            ),
            if (jaPago)
              DropdownButtonFormField<String>(
                initialValue: forma,
                decoration: rotulo('Forma'),
                items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
                onChanged: (v) => forma = v ?? forma,
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    ),
  );
  if (ok != true || desc.text.trim().isEmpty) return;
  Map<String, dynamic> dados(DateTime v) => {
        'tipo': tipo,
        'descricao': desc.text.trim(),
        'valor': parseNum(valor.text),
        'categoria': cat,
        (receber ? 'cliente' : 'fornecedor'): pessoa.text.trim(),
        'vencimento': Timestamp.fromDate(v),
        'status': jaPago ? 'pago' : 'aberto',
        'dataPagamento': jaPago ? (m['dataPagamento'] ?? Timestamp.fromDate(v)) : null,
        'formaPagamento': jaPago ? forma : null,
      };
  if (d != null) {
    await d.reference.update(dados(venc));
    return;
  }
  final n = (int.tryParse(repetir.text.trim()) ?? 1).clamp(1, 60).toInt();
  final batch = db.batch();
  for (var i = 0; i < n; i++) {
    final v = DateTime(venc.year, venc.month + i, venc.day);
    final x = dados(v);
    if (n > 1) x['descricao'] = '${desc.text.trim()} (${i + 1}/$n)';
    if (i > 0) {
      x['status'] = 'aberto';
      x['dataPagamento'] = null;
    }
    x['origem'] = 'manual';
    x['criadoEm'] = FieldValue.serverTimestamp();
    batch.set(col('lancamentos').doc(), x);
  }
  await batch.commit();
}
