import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/util.dart';
import '../core/widgets.dart';

/// Cadastro de serviços (tabela de preços) e pacotes de serviços.
/// Página só de serviços (menu "Serviços").
class ServicosSoPage extends StatelessWidget {
  const ServicosSoPage({super.key});
  @override
  Widget build(BuildContext context) => _ListaServicos();
}

/// Página só de pacotes (menu "Pacotes").
class PacotesPage extends StatelessWidget {
  const PacotesPage({super.key});
  @override
  Widget build(BuildContext context) => _ListaPacotes();
}

class ServicosPage extends StatelessWidget {
  const ServicosPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(children: [
        const TabBar(tabs: [Tab(text: 'Serviços e preços'), Tab(text: 'Pacotes')]),
        Expanded(
          child: TabBarView(children: [_ListaServicos(), _ListaPacotes()]),
        ),
      ]),
    );
  }
}

class _ListaServicos extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novoServico',
        icon: const Icon(Icons.add),
        label: const Text('Serviço'),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ServicoForm())),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('servicos').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs;
          if (docs.isEmpty) return const Vazio('Cadastre seus serviços: corte, barba, sobrancelha...', icone: Icons.content_cut);
          return ListView(padding: const EdgeInsets.only(bottom: 90, top: 6), children: [
            for (final d in docs)
              Card(
                child: ListTile(
                  title: Text(str(d.data()['nome'])),
                  subtitle: Text('${toInt(d.data()['duracaoMin'])} min'
                      '${(d.data()['consumos'] as List?)?.isNotEmpty == true ? ' • baixa automática de materiais' : ''}'
                      '${d.data()['ativo'] == false ? ' • INATIVO' : ''}'
                      '${toDouble(d.data()['preco']) <= 0 ? ' • R\$ 0: não aparece para o cliente agendar (o crédito do pacote já é usado no serviço normal)' : ''}'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(brl(toDouble(d.data()['preco'])), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    MenuCadastro(
                      nome: str(d.data()['nome']),
                      onEditar: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ServicoForm(doc: d))),
                      onExcluir: () => excluirCadastro(context, d.reference,
                          tipo: 'serviço', nome: str(d.data()['nome']), detalhe: 'Os atendimentos já feitos continuam no histórico.'),
                    ),
                  ]),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ServicoForm(doc: d))),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class ServicoForm extends StatefulWidget {
  final Doc? doc;
  const ServicoForm({super.key, this.doc});
  @override
  State<ServicoForm> createState() => _ServicoFormState();
}

class _ServicoFormState extends State<ServicoForm> {
  late final m = widget.doc?.data() ?? <String, dynamic>{};
  late final _nome = TextEditingController(text: str(m['nome']));
  late final _preco = TextEditingController(text: m['preco'] == null ? '' : toDouble(m['preco']).toStringAsFixed(2).replaceAll('.', ','));
  late final _duracao = TextEditingController(text: m['duracaoMin'] == null ? '30' : '${toInt(m['duracaoMin'])}');
  late final _descServ = TextEditingController(text: str(m['descricao']));
  late final _categoria = TextEditingController(text: str(m['categoria']));
  late bool _ativo = m['ativo'] != false;
  late final List<Map<String, dynamic>> _consumos =
      ((m['consumos'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _addConsumo() async {
    final itens = (await col('estoque_itens').orderBy('nome').get()).docs;
    if (!mounted) return;
    if (itens.isEmpty) {
      aviso(context, 'Cadastre os materiais no Estoque primeiro.');
      return;
    }
    String? itemId;
    final qtd = TextEditingController(text: '1');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Material usado neste serviço'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: rotulo('Material'),
            items: [
              for (final i in itens)
                DropdownMenuItem(value: i.id, child: Text('${i.data()['nome']} (${i.data()['unidade'] ?? 'un'})')),
            ],
            onChanged: (v) => itemId = v,
          ),
          espaco,
          TextField(controller: qtd, keyboardType: tecladoValor, decoration: rotulo('Quantidade por atendimento')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Adicionar')),
        ],
      ),
    );
    if (ok == true && itemId != null) {
      final it = itens.firstWhere((e) => e.id == itemId);
      setState(() => _consumos.add({'itemId': it.id, 'nome': it.data()['nome'], 'qtd': parseNum(qtd.text)}));
    }
  }

  Future<void> _salvar() async {
    if (_nome.text.trim().isEmpty) return aviso(context, 'Informe o nome do serviço.');
    final dados = {
      'nome': _nome.text.trim(),
      'preco': parseNum(_preco.text),
      'duracaoMin': int.tryParse(_duracao.text.trim()) ?? 30,
      'ativo': _ativo,
      'descricao': _descServ.text.trim(),
      'categoria': _categoria.text.trim(),
      'consumos': _consumos,
    };
    if (widget.doc == null) {
      await col('servicos').add(dados);
    } else {
      await widget.doc!.reference.update(dados);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.doc == null ? 'Novo serviço' : 'Editar serviço'),
        actions: [
          if (widget.doc != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirmar(context, 'Excluir este serviço?', ok: 'Excluir')) {
                  await widget.doc!.reference.delete();
                  if (context.mounted) Navigator.pop(context);
                }
              },
            ),
        ],
      ),
      body: ListView(padding: paddingFormulario(context), children: [
        TextField(controller: _nome, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Nome do serviço')),
        espaco,
        TextField(controller: _preco, keyboardType: tecladoValor, decoration: rotulo('Preço', prefixo: r'R$ ')),
        espaco,
        TextField(controller: _duracao, keyboardType: TextInputType.number, decoration: rotulo('Duração (minutos)')),
        espaco,
        TextField(controller: _descServ, maxLines: 3, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Descrição (aparece para o cliente)')),
        espaco,
        TextField(controller: _categoria, textCapitalization: TextCapitalization.words, decoration: rotulo('Categoria (opcional) — ex.: Cortes, Barbas e Detalhes, Coloração')),
        SwitchListTile(title: const Text('Ativo (aparece para agendar)'), value: _ativo, onChanged: (v) => setState(() => _ativo = v)),
        const Divider(),
        const Text('Materiais consumidos (baixa automática ao concluir)', style: TextStyle(fontWeight: FontWeight.bold)),
        for (var i = 0; i < _consumos.length; i++)
          ListTile(
            dense: true,
            title: Text(str(_consumos[i]['nome'])),
            subtitle: Text('Quantidade: ${fmtNum(toDouble(_consumos[i]['qtd']))}'),
            trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _consumos.removeAt(i))),
          ),
        TextButton.icon(onPressed: _addConsumo, icon: const Icon(Icons.add), label: const Text('Adicionar material')),
        const SizedBox(height: 20),
        FilledButton(onPressed: _salvar, child: const Text('Salvar')),
      ]),
    );
  }
}

class _ListaPacotes extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novoPacote',
        icon: const Icon(Icons.add),
        label: const Text('Pacote'),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PacoteForm())),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('pacotes').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs;
          if (docs.isEmpty) return const Vazio('Monte pacotes como "4 cortes no mês" ou "Corte + barba".', icone: Icons.card_giftcard);
          return ListView(padding: const EdgeInsets.only(bottom: 90, top: 6), children: [
            for (final d in docs)
              Card(
                child: ListTile(
                  title: Text(str(d.data()['nome'])),
                  subtitle: Text(resumoPacote(d.data())),
                  isThreeLine: true,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(brl(toDouble(d.data()['preco'])), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    MenuCadastro(
                      nome: str(d.data()['nome']),
                      onEditar: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PacoteForm(doc: d))),
                      onExcluir: () => excluirCadastro(context, d.reference,
                          tipo: 'pacote', nome: str(d.data()['nome']), detalhe: 'Pacotes já vendidos aos clientes continuam valendo.'),
                    ),
                  ]),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PacoteForm(doc: d))),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

String resumoPacote(Map<String, dynamic> m) {
  final itens = ((m['itens'] as List?) ?? []).whereType<Map>().map((e) => '${toInt(e['qtd'])}x ${e['nome']}').join(' + ');
  final dias = toInt(m['validadeDias']);
  return '$itens${dias > 0 ? '\nValidade: $dias dias' : ''}${m['ativo'] == false ? ' • INATIVO' : ''}';
}

class PacoteForm extends StatefulWidget {
  final Doc? doc;
  const PacoteForm({super.key, this.doc});
  @override
  State<PacoteForm> createState() => _PacoteFormState();
}

class _PacoteFormState extends State<PacoteForm> {
  late final m = widget.doc?.data() ?? <String, dynamic>{};
  late final _nome = TextEditingController(text: str(m['nome']));
  late final _desc = TextEditingController(text: str(m['descricao']));
  late final _preco = TextEditingController(text: m['preco'] == null ? '' : toDouble(m['preco']).toStringAsFixed(2).replaceAll('.', ','));
  late final _validade = TextEditingController(text: m['validadeDias'] == null ? '30' : '${toInt(m['validadeDias'])}');
  late final _condicoes = TextEditingController(text: str(m['condicoes']));
  late bool _ativo = m['ativo'] != false;
  late final Map<String, int> _qtd = {
    for (final e in ((m['itens'] as List?) ?? []).whereType<Map>()) str(e['servicoId']): toInt(e['qtd']),
  };

  Future<void> _salvar(List<Doc> servicos) async {
    if (_nome.text.trim().isEmpty) return aviso(context, 'Informe o nome do pacote.');
    final itens = [
      for (final s in servicos)
        if ((_qtd[s.id] ?? 0) > 0)
          {'servicoId': s.id, 'nome': s.data()['nome'], 'qtd': _qtd[s.id], 'precoUnit': toDouble(s.data()['preco'])},
    ];
    if (itens.isEmpty) return aviso(context, 'Inclua pelo menos um serviço no pacote.');
    final dados = {
      'nome': _nome.text.trim(),
      'descricao': _desc.text.trim(),
      'condicoes': _condicoes.text.trim(),
      'preco': parseNum(_preco.text),
      'validadeDias': int.tryParse(_validade.text.trim()) ?? 30,
      'ativo': _ativo,
      'itens': itens,
    };
    if (widget.doc == null) {
      await col('pacotes').add(dados);
    } else {
      await widget.doc!.reference.update(dados);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.doc == null ? 'Novo pacote' : 'Editar pacote'),
        actions: [
          if (widget.doc != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirmar(context, 'Excluir este pacote?', ok: 'Excluir')) {
                  await widget.doc!.reference.delete();
                  if (context.mounted) Navigator.pop(context);
                }
              },
            ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('servicos').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final servicos = s.data!.docs;
          final avulso = servicos.fold<double>(0, (a, sv) => a + (_qtd[sv.id] ?? 0) * toDouble(sv.data()['preco']));
          final preco = parseNum(_preco.text);
          return ListView(padding: paddingFormulario(context), children: [
            TextField(controller: _nome, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Nome do pacote')),
            espaco,
            TextField(controller: _desc, maxLines: 2, decoration: rotulo('Descrição para o cliente')),
            espaco,
            const Text('Serviços incluídos', style: TextStyle(fontWeight: FontWeight.bold)),
            if (servicos.isEmpty) const Text('Cadastre os serviços primeiro.'),
            for (final sv in servicos)
              ListTile(
                dense: true,
                title: Text(str(sv.data()['nome'])),
                subtitle: Text(brl(toDouble(sv.data()['preco']))),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () => setState(() {
                      final v = (_qtd[sv.id] ?? 0) - 1;
                      _qtd[sv.id] = v < 0 ? 0 : v;
                    }),
                  ),
                  Text('${_qtd[sv.id] ?? 0}', style: const TextStyle(fontSize: 16)),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: () => setState(() => _qtd[sv.id] = (_qtd[sv.id] ?? 0) + 1),
                  ),
                ]),
              ),
            espaco,
            Text('Valor avulso: ${brl(avulso)}${preco > 0 && avulso > preco ? '  •  Economia: ${brl(avulso - preco)}' : ''}',
                style: const TextStyle(color: Colors.white70)),
            espaco,
            TextField(
              controller: _preco,
              keyboardType: tecladoValor,
              decoration: rotulo('Preço do pacote', prefixo: r'R$ '),
              onChanged: (_) => setState(() {}),
            ),
            espaco,
            TextField(controller: _validade, keyboardType: TextInputType.number, decoration: rotulo('Validade (dias)')),
            espaco,
            TextField(controller: _condicoes, maxLines: 2, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Condições de uso (ex.: não cumulativo, agendar com 1 dia)')),
            SwitchListTile(title: const Text('Ativo (visível para clientes)'), value: _ativo, onChanged: (v) => setState(() => _ativo = v)),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => _salvar(servicos), child: const Text('Salvar')),
          ]);
        },
      ),
    );
  }
}
