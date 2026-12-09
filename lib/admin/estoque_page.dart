import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'nfe_xml.dart';

/// Controle de estoque de materiais: itens, entradas (nota fiscal ou manual) e saídas por baixa de consumo.
class EstoquePage extends StatelessWidget {
  const EstoquePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 2,
      child: Column(children: [
        TabBar(tabs: [Tab(text: 'Itens'), Tab(text: 'Movimentações')]),
        Expanded(child: TabBarView(children: [_Itens(), _Movimentacoes()])),
      ]),
    );
  }
}

Future<void> editarItem(BuildContext context, [Doc? d]) async {
  final m = d?.data() ?? {};
  final nome = TextEditingController(text: str(m['nome']));
  final un = TextEditingController(text: str(m['unidade']).isEmpty ? 'un' : str(m['unidade']));
  final min = TextEditingController(text: m['minimo'] == null ? '0' : fmtNum(toDouble(m['minimo'])));
  final ideal = TextEditingController(text: toDouble(m['ideal']) > 0 ? fmtNum(toDouble(m['ideal'])) : '');
  final forn = TextEditingController(text: str(m['fornecedor']));
  final qtd = TextEditingController(text: '0');
  final venda = TextEditingController(text: toDouble(m['precoVenda']) > 0 ? toDouble(m['precoVenda']).toStringAsFixed(2).replaceAll('.', ',') : '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(d == null ? 'Novo material' : 'Editar material'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nome, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Nome (ex.: Lâmina descartável)')),
          espaco,
          TextField(controller: un, decoration: rotulo('Unidade (un, ml, g, cx...)')),
          espaco,
          Row(children: [
            Expanded(child: TextField(controller: min, keyboardType: tecladoValor, decoration: rotulo('Estoque mínimo'))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: ideal, keyboardType: tecladoValor, decoration: rotulo('Estoque ideal'))),
          ]),
          espaco,
          TextField(controller: forn, textCapitalization: TextCapitalization.words, decoration: rotulo('Fornecedor (opcional)')),
          espaco,
          TextField(
            controller: venda,
            keyboardType: tecladoValor,
            decoration: rotulo('Preço de venda (opcional)', prefixo: r'R$ ', ajuda: 'Preencha para vender na comanda e no caixa (cerveja, salgadinho...)'),
          ),
          if (d == null) ...[
            espaco,
            TextField(controller: qtd, keyboardType: tecladoValor, decoration: rotulo('Quantidade atual')),
          ],
        ]),
      ),
      actions: [
        if (d != null)
          TextButton(
            onPressed: () async {
              if (await confirmar(c, 'Excluir este material?', ok: 'Excluir')) {
                await d.reference.delete();
                if (c.mounted) Navigator.pop(c, false);
              }
            },
            child: const Text('Excluir', style: TextStyle(color: Colors.redAccent)),
          ),
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
      ],
    ),
  );
  if (ok != true || nome.text.trim().isEmpty) return;
  if (d == null) {
    final ref = await col('estoque_itens').add({
      'nome': nome.text.trim(),
      'unidade': un.text.trim(),
      'minimo': parseNum(min.text),
      'ideal': parseNum(ideal.text),
      'fornecedor': forn.text.trim(),
      'quantidade': parseNum(qtd.text),
      'custoUnit': 0.0,
      'precoVenda': parseNum(venda.text),
      'criadoEm': FieldValue.serverTimestamp(),
    });
    if (parseNum(qtd.text) > 0) {
      await col('estoque_movs').add({
        'itemId': ref.id,
        'itemNome': nome.text.trim(),
        'tipo': 'entrada',
        'origem': 'manual',
        'qtd': parseNum(qtd.text),
        'data': Timestamp.now(),
        'usuario': str(auth.currentUser?.email),
        'obs': 'Saldo inicial no cadastro',
      });
    }
  } else {
    await d.reference.update({
      'nome': nome.text.trim(),
      'unidade': un.text.trim(),
      'minimo': parseNum(min.text),
      'ideal': parseNum(ideal.text),
      'fornecedor': forn.text.trim(),
      'precoVenda': parseNum(venda.text),
    });
  }
}

/// Entrada e saída na mesma tela: escolha "Entrada" ou "Saída" no topo do formulário.
Future<void> movimentoManual(BuildContext context, {required bool entrada, Doc? item}) async {
  final itens = (await col('estoque_itens').orderBy('nome').get()).docs;
  final profs = (await col('profissionais').orderBy('nome').get()).docs;
  if (!context.mounted) return;
  if (itens.isEmpty) return aviso(context, 'Cadastre os materiais primeiro.');
  String? itemId = item?.id;
  String? profId;
  String motivo = 'Consumo no atendimento';
  final qtd = TextEditingController(text: '1');
  final custo = TextEditingController();
  final obs = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('Movimentar estoque'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('Entrada'), icon: Icon(Icons.call_received)),
                ButtonSegment(value: false, label: Text('Saída'), icon: Icon(Icons.call_made)),
              ],
              selected: {entrada},
              onSelectionChanged: (v) => setS(() => entrada = v.first),
            ),
            espaco,
            DropdownButtonFormField<String>(
              initialValue: itemId,
              isExpanded: true,
              decoration: rotulo('Material'),
              items: [
                for (final i in itens)
                  DropdownMenuItem(
                    value: i.id,
                    child: Text('${i.data()['nome']} (saldo ${fmtNum(toDouble(i.data()['quantidade']))} ${i.data()['unidade'] ?? ''})'),
                  ),
              ],
              onChanged: (v) => itemId = v,
            ),
            espaco,
            TextField(controller: qtd, keyboardType: tecladoValor, decoration: rotulo('Quantidade')),
            if (entrada) ...[
              espaco,
              TextField(controller: custo, keyboardType: tecladoValor, decoration: rotulo('Custo unitário (opcional)', prefixo: r'R$ ')),
            ] else ...[
              espaco,
              DropdownButtonFormField<String>(
                initialValue: motivo,
                isExpanded: true,
                decoration: rotulo('Motivo da saída'),
                items: [
                  for (final m in const ['Consumo no atendimento', 'Uso interno', 'Perda / quebra', 'Vencido', 'Outro'])
                    DropdownMenuItem(value: m, child: Text(m)),
                ],
                onChanged: (v) => motivo = v ?? motivo,
              ),
              if (profs.isNotEmpty) ...[
                espaco,
                DropdownButtonFormField<String?>(
                  isExpanded: true,
                  decoration: rotulo('Usado por (opcional)'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('—')),
                    for (final p in profs) DropdownMenuItem<String?>(value: p.id, child: Text(str(p.data()['nome']))),
                  ],
                  onChanged: (v) => profId = v,
                ),
              ],
            ],
            espaco,
            TextField(controller: obs, decoration: rotulo('Observação')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(entrada ? 'Dar entrada' : 'Dar saída')),
        ],
      ),
    ),
  );
  if (ok != true || itemId == null) return;
  final q = parseNum(qtd.text);
  if (q <= 0) return;
  final it = itens.firstWhere((e) => e.id == itemId);
  final prof = primeiroOuNulo(profs.where((p) => p.id == profId));
  final batch = db.batch();
  final upd = <String, dynamic>{'quantidade': FieldValue.increment(entrada ? q : -q)};
  if (entrada && parseNum(custo.text) > 0) upd['custoUnit'] = parseNum(custo.text);
  batch.update(it.reference, upd);
  batch.set(col('estoque_movs').doc(), {
    'itemId': it.id,
    'itemNome': it.data()['nome'],
    'tipo': entrada ? 'entrada' : 'saida',
    'origem': entrada ? 'manual' : 'consumo',
    'qtd': q,
    'custoUnit': entrada ? parseNum(custo.text) : null,
    'profissional': entrada ? null : prof?.data()['nome'],
    'data': Timestamp.now(),
    'usuario': str(auth.currentUser?.email),
    'obs': [if (!entrada) motivo, obs.text.trim()].where((x) => x.isNotEmpty).join(' — '),
  });
  await batch.commit();
}

/// Situação do estoque de um item.
enum NivelEstoque { normal, baixo, critico, semEstoque }

NivelEstoque nivelEstoque(Map<String, dynamic> m) {
  final q = toDouble(m['quantidade']);
  final min = toDouble(m['minimo']);
  final ideal = toDouble(m['ideal']);
  if (q <= 0) return NivelEstoque.semEstoque;
  if (q <= min) return NivelEstoque.critico;
  if (ideal > min ? q < ideal : q <= min * 1.5) return NivelEstoque.baixo;
  return NivelEstoque.normal;
}

(String, Color, IconData) estiloNivel(NivelEstoque n) => switch (n) {
      NivelEstoque.normal => ('Normal', verdeOk, Icons.check_circle_outline),
      NivelEstoque.baixo => ('Baixo', laranja, Icons.trending_down),
      NivelEstoque.critico => ('Crítico', vermelho, Icons.warning_amber),
      NivelEstoque.semEstoque => ('Sem estoque', const Color(0xFF8B1E22), Icons.remove_shopping_cart_outlined),
    };

/// Quanto comprar para voltar ao estoque ideal (ou ao dobro do mínimo).
double sugestaoCompra(Map<String, dynamic> m) {
  final q = toDouble(m['quantidade']);
  final alvo = toDouble(m['ideal']) > 0 ? toDouble(m['ideal']) : toDouble(m['minimo']) * 2;
  return alvo > q ? alvo - q : 0;
}

class _Itens extends StatefulWidget {
  const _Itens();
  @override
  State<_Itens> createState() => _ItensState();
}

class _ItensState extends State<_Itens> {
  String _filtro = 'todos'; // todos | comprar

  void _menu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.add_box_outlined),
            title: const Text('Cadastrar material'),
            onTap: () {
              Navigator.pop(c);
              editarItem(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long, color: Colors.lightBlueAccent),
            title: const Text('Entrada por nota fiscal'),
            subtitle: const Text('Digite a nota ou importe o XML da NF-e'),
            onTap: () {
              Navigator.pop(c);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const EntradaNotaPage()));
            },
          ),
          ListTile(
            leading: const Icon(Icons.call_received, color: Colors.greenAccent),
            title: const Text('Entrada manual'),
            onTap: () {
              Navigator.pop(c);
              movimentoManual(context, entrada: true);
            },
          ),
          ListTile(
            leading: const Icon(Icons.call_made, color: Colors.orangeAccent),
            title: const Text('Baixa de consumo'),
            onTap: () {
              Navigator.pop(c);
              movimentoManual(context, entrada: false);
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'estoqueMenu',
        icon: const Icon(Icons.swap_vert),
        label: const Text('Movimentar'),
        onPressed: () => _menu(context),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('estoque_itens').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs;
          if (docs.isEmpty) return const Vazio('Cadastre seus materiais: lâminas, pomadas, toalhas, shampoo...', icone: Icons.inventory_2);
          final valor = docs.fold<double>(0, (a, d) => a + toDouble(d.data()['quantidade']) * toDouble(d.data()['custoUnit']));
          return ListView(padding: const EdgeInsets.only(bottom: 90, top: 6), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2FAE5D), minimumSize: const Size(40, 44)),
                    onPressed: () => movimentoManual(context, entrada: true),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Entrada'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD8453B), minimumSize: const Size(40, 44)),
                    onPressed: () => movimentoManual(context, entrada: false),
                    icon: const Icon(Icons.remove, size: 18),
                    label: const Text('Saída'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(40, 44)),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EntradaNotaPage())),
                    icon: const Icon(Icons.receipt_long, size: 18),
                    label: const Text('Nota fiscal'),
                  ),
                ),
              ]),
            ),
            Indicador(titulo: 'Valor estimado em estoque', valor: brl(valor), icone: Icons.inventory),
            Builder(builder: (context) {
              final cont = <NivelEstoque, int>{for (final n in NivelEstoque.values) n: 0};
              for (final d in docs) {
                cont[nivelEstoque(d.data())] = cont[nivelEstoque(d.data())]! + 1;
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 4),
                child: Wrap(spacing: 8, runSpacing: 6, children: [
                  for (final n in NivelEstoque.values)
                    Chip(
                      avatar: Icon(estiloNivel(n).$3, size: 16, color: estiloNivel(n).$2),
                      label: Text('${estiloNivel(n).$1}: ${cont[n]}'),
                      side: BorderSide(color: estiloNivel(n).$2.withAlpha(120)),
                    ),
                ]),
              );
            }),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'todos', label: Text('Todos')),
                  ButtonSegment(value: 'comprar', label: Text('Precisa comprar')),
                ],
                selected: {_filtro},
                onSelectionChanged: (v) => setState(() => _filtro = v.first),
              ),
            ),
            for (final d in docs.where((d) => _filtro == 'todos' || nivelEstoque(d.data()) != NivelEstoque.normal))
              Builder(builder: (context) {
                final m = d.data();
                final q = toDouble(m['quantidade']);
                final (nomeNivel, cor, icone) = estiloNivel(nivelEstoque(m));
                final comprar = sugestaoCompra(m);
                return Card(
                  child: ListTile(
                    onTap: () => editarItem(context, d),
                    leading: Icon(icone, color: cor),
                    title: Row(children: [
                      Expanded(child: Text(str(m['nome']), style: const TextStyle(fontWeight: FontWeight.w700))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: cor.withAlpha(28), borderRadius: BorderRadius.circular(20)),
                        child: Text(nomeNivel, style: TextStyle(color: cor, fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ]),
                    subtitle: Text([
                      'Mín. ${fmtNum(toDouble(m['minimo']))}${toDouble(m['ideal']) > 0 ? ' • Ideal ${fmtNum(toDouble(m['ideal']))}' : ''}'
                          ' • Custo ${brl(toDouble(m['custoUnit']))}'
                          '${toDouble(m['precoVenda']) > 0 ? ' • Venda ${brl(toDouble(m['precoVenda']))}' : ''}',
                      if (str(m['fornecedor']).isNotEmpty) 'Fornecedor: ${m['fornecedor']}',
                      if (nivelEstoque(m) != NivelEstoque.normal && comprar > 0) 'Comprar: ${fmtNum(comprar)} ${m['unidade'] ?? ''}',
                    ].join('\n')),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Saída',
                        icon: const Icon(Icons.remove_circle_outline, color: Color(0xFFD8453B)),
                        onPressed: () => movimentoManual(context, entrada: false, item: d),
                      ),
                      Text('${fmtNum(q)} ${m['unidade'] ?? ''}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: cor)),
                      IconButton(
                        tooltip: 'Entrada',
                        icon: const Icon(Icons.add_circle_outline, color: Color(0xFF2FAE5D)),
                        onPressed: () => movimentoManual(context, entrada: true, item: d),
                      ),
                      MenuCadastro(
                        nome: str(m['nome']),
                        onEditar: () => editarItem(context, d),
                        onExcluir: () => excluirCadastro(context, d.reference,
                            tipo: 'material', nome: str(m['nome']), detalhe: 'O histórico de entradas e saídas continua guardado.'),
                      ),
                    ]),
                  ),
                );
              }),
          ]);
        },
      ),
    );
  }
}

class _Movimentacoes extends StatelessWidget {
  const _Movimentacoes();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('estoque_movs').orderBy('data', descending: true).limit(300).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs;
        if (docs.isEmpty) return const Vazio('Nenhuma movimentação ainda.', icone: Icons.swap_vert);
        return ListView(children: [
          for (final d in docs)
            Builder(builder: (context) {
              final m = d.data();
              final ent = m['tipo'] == 'entrada';
              final origem = switch (str(m['origem'])) {
                'nf' => 'Nota fiscal ${str(m['nfNumero'])}',
                'manual' => 'Entrada manual',
                'venda' => m['osNumero'] != null ? 'Venda na comanda ${m['osNumero']}' : 'Venda no caixa',
                'estorno' => 'Estorno da comanda ${m['osNumero'] ?? ''}',
                'consumo' when m['osNumero'] != null => 'Usado no serviço (Comanda ${m['osNumero']})',
                _ => 'Baixa de consumo',
              };
              return ListTile(
                leading: Icon(ent ? Icons.call_received : Icons.call_made, color: ent ? Colors.greenAccent : Colors.orangeAccent),
                title: Text(str(m['itemNome'])),
                subtitle: Text('${fmtDataHora(toDate(m['data']) ?? DateTime.now())} • $origem'
                    '${str(m['profissional']).isEmpty ? '' : ' • ${m['profissional']}'}'
                    '${str(m['usuario']).isEmpty ? '' : '\nPor: ${m['usuario']}'}'
                    '${str(m['obs']).isEmpty ? '' : '\n${m['obs']}'}'),
                trailing: Text('${ent ? '+' : '−'}${fmtNum(toDouble(m['qtd']))}',
                    style: TextStyle(fontWeight: FontWeight.bold, color: ent ? Colors.greenAccent : Colors.orangeAccent)),
              );
            }),
        ]);
      },
    );
  }
}

/// Entrada de materiais por nota fiscal — digitada ou importada do XML da NF-e.
class EntradaNotaPage extends StatefulWidget {
  const EntradaNotaPage({super.key});
  @override
  State<EntradaNotaPage> createState() => _EntradaNotaPageState();
}

class _EntradaNotaPageState extends State<EntradaNotaPage> {
  final _numero = TextEditingController();
  final _fornecedor = TextEditingController();
  DateTime _data = inicioDia(DateTime.now());
  final List<NfItem> _itens = [];
  bool _lancarPagar = true;
  DateTime _venc = inicioDia(DateTime.now()).add(const Duration(days: 30));
  String _chave = '';
  String _cnpj = '';
  bool _salvando = false;

  double get _total => _itens.fold(0, (a, i) => a + i.total);

  Future<void> _importarXml() async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xml'], withData: true);
      final bytes = res?.files.single.bytes;
      if (bytes == null) return;
      final nf = lerNfeXml(utf8.decode(bytes, allowMalformed: true));
      setState(() {
        _numero.text = nf.serie.isEmpty ? nf.numero : '${nf.numero}/${nf.serie}';
        _fornecedor.text = nf.fornecedor;
        _data = inicioDia(nf.data);
        _chave = nf.chave;
        _cnpj = nf.cnpjFornecedor;
        _itens
          ..clear()
          ..addAll(nf.itens);
      });
      if (mounted) aviso(context, 'Nota importada: ${nf.itens.length} itens. Confira antes de salvar.');
    } catch (e) {
      if (mounted) aviso(context, 'Não consegui ler este XML: $e');
    }
  }

  Future<void> _editarLinha([int? idx]) async {
    final it = idx == null ? NfItem(nome: '') : _itens[idx];
    final nome = TextEditingController(text: it.nome);
    final un = TextEditingController(text: it.unidade);
    final qtd = TextEditingController(text: fmtNum(it.qtd));
    final custo = TextEditingController(text: it.custoUnit == 0 ? '' : it.custoUnit.toStringAsFixed(2).replaceAll('.', ','));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(idx == null ? 'Item da nota' : 'Editar item'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nome, decoration: rotulo('Produto')),
            espaco,
            TextField(controller: un, decoration: rotulo('Unidade')),
            espaco,
            TextField(controller: qtd, keyboardType: tecladoValor, decoration: rotulo('Quantidade')),
            espaco,
            TextField(controller: custo, keyboardType: tecladoValor, decoration: rotulo('Valor unitário', prefixo: r'R$ ')),
          ]),
        ),
        actions: [
          if (idx != null)
            TextButton(
              onPressed: () {
                setState(() => _itens.removeAt(idx));
                Navigator.pop(c, false);
              },
              child: const Text('Remover', style: TextStyle(color: Colors.redAccent)),
            ),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok != true || nome.text.trim().isEmpty) return;
    setState(() {
      it
        ..nome = nome.text.trim()
        ..unidade = un.text.trim().isEmpty ? 'un' : un.text.trim()
        ..qtd = parseNum(qtd.text)
        ..custoUnit = parseNum(custo.text);
      if (idx == null) _itens.add(it);
    });
  }

  Future<void> _salvar() async {
    if (_itens.isEmpty) return aviso(context, 'Adicione os itens da nota.');
    setState(() => _salvando = true);
    try {
      final existentes = (await col('estoque_itens').get()).docs;
      final porNome = {for (final d in existentes) normalizar(str(d.data()['nome'])): d.reference};
      final batch = db.batch();
      final agora = Timestamp.fromDate(DateTime(_data.year, _data.month, _data.day, 12));
      for (final it in _itens) {
        final k = normalizar(it.nome);
        var ref = porNome[k];
        if (ref == null) {
          ref = col('estoque_itens').doc();
          porNome[k] = ref;
          batch.set(ref, {'nome': it.nome, 'unidade': it.unidade, 'minimo': 0.0, 'quantidade': 0.0, 'custoUnit': it.custoUnit});
        }
        batch.update(ref, {'quantidade': FieldValue.increment(it.qtd), 'custoUnit': it.custoUnit});
        batch.set(col('estoque_movs').doc(), {
          'itemId': ref.id,
          'itemNome': it.nome,
          'tipo': 'entrada',
          'origem': 'nf',
          'qtd': it.qtd,
          'custoUnit': it.custoUnit,
          'nfNumero': _numero.text.trim(),
          'fornecedor': _fornecedor.text.trim(),
          'data': agora,
          'obs': 'NF ${_numero.text.trim()} — ${_fornecedor.text.trim()}',
        });
      }
      final nfRef = col('notas_entrada').doc();
      batch.set(nfRef, {
        'numero': _numero.text.trim(),
        'fornecedor': _fornecedor.text.trim(),
        'cnpjFornecedor': _cnpj,
        'chave': _chave,
        'data': agora,
        'total': _total,
        'itens': [for (final i in _itens) {'nome': i.nome, 'unidade': i.unidade, 'qtd': i.qtd, 'custoUnit': i.custoUnit}],
      });
      if (_lancarPagar) {
        batch.set(col('lancamentos').doc(), {
          'tipo': 'pagar',
          'descricao': 'NF ${_numero.text.trim()} — ${_fornecedor.text.trim()}',
          'categoria': 'Compra de materiais',
          'fornecedor': _fornecedor.text.trim(),
          'valor': _total,
          'vencimento': Timestamp.fromDate(_venc),
          'status': 'aberto',
          'dataPagamento': null,
          'origem': 'nota',
          'refId': nfRef.id,
          'criadoEm': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      if (mounted) {
        aviso(context, 'Entrada da nota registrada.');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) aviso(context, 'Erro ao salvar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Entrada por nota fiscal')),
      body: ListView(padding: paddingFormulario(context), children: [
        OutlinedButton.icon(
          onPressed: _importarXml,
          icon: const Icon(Icons.upload_file),
          label: const Text('Importar XML da NF-e'),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text('Ou preencha manualmente:', style: TextStyle(color: Colors.white60)),
        ),
        TextField(controller: _numero, decoration: rotulo('Número da nota')),
        espaco,
        TextField(controller: _fornecedor, textCapitalization: TextCapitalization.words, decoration: rotulo('Fornecedor')),
        espaco,
        CampoData(rotulo: 'Data de emissão', data: _data, onChanged: (d) => setState(() => _data = inicioDia(d))),
        espaco,
        const Text('Itens', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        for (var i = 0; i < _itens.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_itens[i].nome),
            subtitle: Text('${fmtNum(_itens[i].qtd)} ${_itens[i].unidade} × ${brl(_itens[i].custoUnit)}'),
            trailing: Text(brl(_itens[i].total)),
            onTap: () => _editarLinha(i),
          ),
        TextButton.icon(onPressed: () => _editarLinha(), icon: const Icon(Icons.add), label: const Text('Adicionar item')),
        const Divider(),
        Text('Total da nota: ${brl(_total)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Lançar em Contas a Pagar'),
          value: _lancarPagar,
          onChanged: (v) => setState(() => _lancarPagar = v),
        ),
        if (_lancarPagar)
          CampoData(rotulo: 'Vencimento', data: _venc, onChanged: (d) => setState(() => _venc = inicioDia(d))),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _salvando ? null : _salvar,
          icon: const Icon(Icons.save),
          label: const Text('Salvar entrada'),
        ),
      ]),
    );
  }
}

/// Aviso no Início quando há produtos com estoque baixo, crítico ou zerado.
class AlertaEstoque extends StatelessWidget {
  final VoidCallback onTap;
  const AlertaEstoque({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('estoque_itens').snapshots(),
      builder: (c, s) {
        final faltando = (s.data?.docs ?? <Doc>[])
            .where((d) => const [NivelEstoque.critico, NivelEstoque.semEstoque].contains(nivelEstoque(d.data())))
            .toList();
        if (faltando.isEmpty) return const SizedBox();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Material(
            color: tintVermelho,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ListTile(
              onTap: onTap,
              leading: const CircleAvatar(backgroundColor: vermelho, child: Icon(Icons.inventory_2_outlined, color: Colors.white)),
              title: Text('${faltando.length} produto(s) para repor', style: const TextStyle(fontWeight: FontWeight.w800, color: vermelho)),
              subtitle: Text(faltando.take(4).map((d) => str(d.data()['nome'])).join(', ') + (faltando.length > 4 ? '...' : '')),
            ),
          ),
        );
      },
    );
  }
}
