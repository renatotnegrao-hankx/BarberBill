import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Produtos da barbearia (mesma base do estoque: estoque_itens).
/// Produto "à venda" = tem preço de venda; aparece na comanda e no caixa.
class ProdutosPage extends StatefulWidget {
  const ProdutosPage({super.key});
  @override
  State<ProdutosPage> createState() => _ProdutosPageState();
}

class _ProdutosPageState extends State<ProdutosPage> {
  String _filtro = 'todos';
  String _busca = '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novoProduto',
        onPressed: () => editarProduto(context),
        icon: const Icon(Icons.add),
        label: const Text('Produto'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('estoque_itens').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final todos = s.data!.docs;
          final lista = todos.where((d) {
            final m = d.data();
            final venda = toDouble(m['precoVenda']) > 0;
            if (_filtro == 'venda' && !venda) return false;
            if (_filtro == 'uso' && venda) return false;
            if (_filtro == 'inativos' && m['ativo'] != false) return false;
            if (_busca.isNotEmpty && !'${m['nome']} ${m['descricao'] ?? ''}'.toLowerCase().contains(_busca)) return false;
            return true;
          }).toList();
          return ListView(padding: const EdgeInsets.fromLTRB(0, 8, 0, 96), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar produto'),
                onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (final (k, t) in const [('todos', 'Todos'), ('venda', 'À venda'), ('uso', 'Uso interno'), ('inativos', 'Indisponíveis')])
                  ChoiceChip(label: Text(t), selected: _filtro == k, onSelected: (_) => setState(() => _filtro = k)),
              ]),
            ),
            if (lista.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Vazio('Nenhum produto aqui. Toque em "+ Produto" para cadastrar.', icone: Icons.inventory_2_outlined)),
            for (final d in lista) _cartao(d),
          ]);
        },
      ),
    );
  }

  Widget _cartao(Doc d) {
    final m = d.data();
    final qtd = toDouble(m['quantidade']);
    final minimo = toDouble(m['minimo']);
    final preco = toDouble(m['precoVenda']);
    final ativo = m['ativo'] != false;
    final baixo = qtd <= minimo;
    return Card(
      child: ListTile(
        onTap: () => editarProduto(context, d),
        leading: CircleAvatar(
          backgroundColor: ativo ? dourado : superficie2,
          child: Icon(preco > 0 ? Icons.sell_outlined : Icons.inventory_2_outlined, color: ativo ? corSobreAcao : textoSuave),
        ),
        title: Text(str(m['nome']), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([
          if (str(m['descricao']).isNotEmpty) str(m['descricao']),
          'Estoque: ${fmtNum(qtd)} ${str(m['unidade'])}${baixo ? ' · abaixo do mínimo' : ''}',
          if (!ativo) 'Indisponível',
        ].join('\n')),
        isThreeLine: str(m['descricao']).isNotEmpty,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(preco > 0 ? brl(preco) : 'uso interno',
              style: TextStyle(fontWeight: FontWeight.w800, color: preco > 0 ? textoApp : textoSuave)),
          MenuCadastro(
            nome: str(m['nome']),
            onEditar: () => editarProduto(context, d),
            onExcluir: () => excluirCadastro(context, d.reference,
                tipo: 'produto', nome: str(m['nome']), detalhe: 'As vendas e movimentações já feitas continuam no histórico.'),
          ),
        ]),
      ),
    );
  }
}

/// Cadastro/edição de produto. A exclusão é bloqueada se o produto for usado em algum serviço.
Future<void> editarProduto(BuildContext context, [Doc? d]) async {
  final m = d?.data() ?? {};
  final nome = TextEditingController(text: str(m['nome']));
  final desc = TextEditingController(text: str(m['descricao']));
  final un = TextEditingController(text: str(m['unidade']).isEmpty ? 'un' : str(m['unidade']));
  final min = TextEditingController(text: m['minimo'] == null ? '0' : fmtNum(toDouble(m['minimo'])));
  final qtd = TextEditingController(text: '0');
  final venda = TextEditingController(text: toDouble(m['precoVenda']) > 0 ? toDouble(m['precoVenda']).toStringAsFixed(2).replaceAll('.', ',') : '');
  var ativo = m['ativo'] != false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setD) => AlertDialog(
        title: Text(d == null ? 'Novo produto' : 'Editar produto'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nome, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Nome')),
            espaco,
            TextField(controller: desc, maxLines: 2, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Descrição')),
            espaco,
            TextField(
              controller: venda,
              keyboardType: tecladoValor,
              decoration: rotulo('Preço de venda', prefixo: r'R$ ', ajuda: 'Deixe vazio para material de uso interno'),
            ),
            espaco,
            TextField(controller: un, decoration: rotulo('Unidade (un, ml, g, cx...)')),
            espaco,
            TextField(controller: min, keyboardType: tecladoValor, decoration: rotulo('Estoque mínimo (alerta)')),
            if (d == null) ...[
              espaco,
              TextField(controller: qtd, keyboardType: tecladoValor, decoration: rotulo('Quantidade em estoque')),
            ] else
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('Estoque atual: ${fmtNum(toDouble(m['quantidade']))}. Para mudar, use Estoque › entrada ou saída.',
                    style: TextStyle(color: textoSuave, fontSize: 12)),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Disponível'),
              value: ativo,
              onChanged: (v) => setD(() => ativo = v),
            ),
          ]),
        ),
        actions: [
          if (d != null)
            TextButton(
              onPressed: () async {
                final servs = (await col('servicos').get()).docs;
                final usado = servs.where((s) => ((s.data()['consumos'] as List?) ?? const [])
                    .whereType<Map>()
                    .any((x) => str(x['itemId']) == d.id || str(x['id']) == d.id));
                if (!c.mounted) return;
                if (usado.isNotEmpty) {
                  aviso(c, 'Não dá para excluir: usado em ${usado.map((s) => s.data()['nome']).join(', ')}. Marque como indisponível.');
                  return;
                }
                if (await confirmar(c, 'Excluir este produto?', ok: 'Excluir')) {
                  await d.reference.delete();
                  if (c.mounted) Navigator.pop(c, false);
                }
              },
              child: const Text('Excluir', style: TextStyle(color: vermelho)),
            ),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  if (nome.text.trim().isEmpty) {
    if (context.mounted) aviso(context, 'Informe o nome do produto.');
    return;
  }
  final dados = {
    'nome': nome.text.trim(),
    'descricao': desc.text.trim(),
    'unidade': un.text.trim(),
    'minimo': parseNum(min.text),
    'precoVenda': parseNum(venda.text),
    'ativo': ativo,
  };
  if (d == null) {
    await col('estoque_itens').add({...dados, 'quantidade': parseNum(qtd.text), 'custoUnit': 0.0});
  } else {
    await d.reference.update(dados);
  }
}
