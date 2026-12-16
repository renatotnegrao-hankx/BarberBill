import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/os_service.dart';
import '../core/pacotes_service.dart';
import '../core/pix_qr.dart';
import '../core/pagamento_app.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Total da comanda (com descontos).
double totalComanda(Map<String, dynamic> c) => OsService.total(c);

const _statusOs = {
  'aberta': ('Aberta', Color(0xFF3B82F6)),
  'fechada': ('Fechada', verdeOk),
  'estornada': ('Estornada', vermelho),
};

Widget seloStatusOs(String status) {
  final (nome, cor) = _statusOs[status] ?? ('—', Colors.grey);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: cor.withAlpha(30), borderRadius: BorderRadius.circular(20), border: Border.all(color: cor)),
    child: Text(nome, style: TextStyle(color: cor, fontWeight: FontWeight.w700, fontSize: 11)),
  );
}

/// Lista das ordens de serviço: abertas e as fechadas/estornadas dos últimos 30 dias.
class ComandasPage extends StatefulWidget {
  const ComandasPage({super.key});
  @override
  State<ComandasPage> createState() => _ComandasPageState();
}

class _ComandasPageState extends State<ComandasPage> {
  String _busca = '';
  String _modo = 'dia'; // dia | mes | ano
  DateTime _ref = inicioDia(DateTime.now());
  String _status = 'todas'; // todas | aberta | fechada | estornada

  Future<void> _nova(BuildContext context) async {
    final id = await AgendaService.abrirComanda();
    if (context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: id)));
  }

  (DateTime, DateTime) get _faixa => switch (_modo) {
        'mes' => (DateTime(_ref.year, _ref.month), DateTime(_ref.year, _ref.month + 1)),
        'ano' => (DateTime(_ref.year), DateTime(_ref.year + 1)),
        _ => (inicioDia(_ref), inicioDia(_ref).add(const Duration(days: 1))),
      };

  String get _rotuloPeriodo => switch (_modo) {
        'mes' => fmtMes(_ref),
        'ano' => '${_ref.year}',
        _ => mesmoDia(_ref, DateTime.now()) ? 'Hoje, ${fmtData(_ref)}' : '${fmtDiaSemana(_ref)}, ${fmtData(_ref)}',
      };

  void _andar(int passo) => setState(() {
        _ref = switch (_modo) {
          'mes' => DateTime(_ref.year, _ref.month + passo),
          'ano' => DateTime(_ref.year + passo),
          _ => _ref.add(Duration(days: passo)),
        };
      });

  @override
  Widget build(BuildContext context) {
    final (ini, fim) = _faixa;
    return Scaffold(
      appBar: AppBar(title: const Text('Comandas')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novaComanda',
        shape: const StadiumBorder(),
        onPressed: () => _nova(context),
        icon: const Icon(Icons.add),
        label: const Text('Nova comanda'),
      ),
      // Abertas: todas, de qualquer dia (para não esquecer nenhuma). Fechadas/estornadas: pelo dia do fechamento, no período.
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('comandas').where('status', isEqualTo: 'aberta').snapshots(),
        builder: (c, sa) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          key: ValueKey('cmd_${_modo}_${ini.millisecondsSinceEpoch}'),
          stream: col('comandas')
              .where('fechadaEm', isGreaterThanOrEqualTo: Timestamp.fromDate(ini))
              .where('fechadaEm', isLessThan: Timestamp.fromDate(fim))
              .snapshots(),
          builder: (c, sf) {
            if (sa.hasError) return ErroTela(sa.error);
            if (sf.hasError) return ErroTela(sf.error);
            if (!sa.hasData || !sf.hasData) return const Center(child: CircularProgressIndicator());
            bool casa(Doc d) {
              if (_busca.isEmpty) return true;
              final m = d.data();
              return '${m['numero']} ${m['clienteNome']} ${m['profissionalNome']}'.toLowerCase().contains(_busca);
            }

            // sem duplicar: uma comanda só aparece uma vez (pelo id)
            final porId = <String, Doc>{for (final d in sa.data!.docs) d.id: d, for (final d in sf.data!.docs) d.id: d};
            final docs = porId.values.where(casa).toList()..sort((a, b) => toInt(b.data()['numero']).compareTo(toInt(a.data()['numero'])));
            final abertas = docs.where((d) => d.data()['status'] == 'aberta').toList();
            final fechadas = docs.where((d) => d.data()['status'] == 'fechada').toList();
            final estornadas = docs.where((d) => d.data()['status'] == 'estornada').toList();
            final totalFechado = fechadas.fold<double>(0, (a, d) => a + toDouble(d.data()['total']));
            final totalAberto = abertas.fold<double>(0, (a, d) => a + OsService.total(d.data()));
            final totalEstornado = estornadas.fold<double>(0, (a, d) => a + toDouble(d.data()['total']));

            Widget linha(Doc d) {
              final m = d.data();
              final aberta = m['status'] == 'aberta';
              final quando = toDate(aberta ? m['criadaEm'] : m['fechadaEm']);
              return LinhaBorda(
                cor: (_statusOs[str(m['status'])] ?? ('', Colors.grey)).$2,
                titulo: 'Comanda nº ${m['numero']} — ${str(m['clienteNome'])}',
                subtitulo: [
                  if (str(m['profissionalNome']).isNotEmpty) str(m['profissionalNome']),
                  '${OsService.itensDe(m).length} item(ns)',
                  if (quando != null) fmtDataHora(quando),
                  if (!aberta && str(m['formaPagamento']).isNotEmpty) str(m['formaPagamento']),
                ].join(' • '),
                trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(brl(aberta ? OsService.total(m) : toDouble(m['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  seloStatusOs(str(m['status'])),
                ]),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: d.id))),
              );
            }

            Widget resumo(String t, String v, Color cor) => Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(10), border: Border.all(color: cor.withAlpha(90))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 11.5)),
                      FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 15))),
                    ]),
                  ),
                );

            return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
              // período: Dia | Mês | Ano (abre sempre no dia de hoje)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'dia', label: Text('Dia')),
                      ButtonSegment(value: 'mes', label: Text('Mês')),
                      ButtonSegment(value: 'ano', label: Text('Ano')),
                    ],
                    selected: {_modo},
                    onSelectionChanged: (v) => setState(() => _modo = v.first),
                  ),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Anterior', onPressed: () => _andar(-1), icon: const Icon(Icons.chevron_left)),
                    InkWell(
                      onTap: _modo != 'dia'
                          ? null
                          : () async {
                              final d = await showDatePicker(context: context, initialDate: _ref, firstDate: DateTime(2020), lastDate: DateTime(2100));
                              if (d != null) setState(() => _ref = inicioDia(d));
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Text(_rotuloPeriodo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      ),
                    ),
                    IconButton(tooltip: 'Próximo', onPressed: () => _andar(1), icon: const Icon(Icons.chevron_right)),
                    if (!(_modo == 'dia' && mesmoDia(_ref, DateTime.now())))
                      TextButton(
                        onPressed: () => setState(() {
                          _modo = 'dia';
                          _ref = inicioDia(DateTime.now());
                        }),
                        child: const Text('Hoje'),
                      ),
                  ]),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 0),
                child: Row(children: [
                  resumo('Fechadas (${fechadas.length})', brl(totalFechado), verdeOk),
                  resumo('Abertas (${abertas.length})', brl(totalAberto), const Color(0xFF3B82F6)),
                  resumo('Estornadas (${estornadas.length})', brl(totalEstornado), vermelho),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final st in const [('todas', 'Todas'), ('aberta', 'Abertas'), ('fechada', 'Fechadas'), ('estornada', 'Estornadas')])
                    ChoiceChip(
                      label: Text(st.$2),
                      visualDensity: VisualDensity.compact,
                      selected: _status == st.$1,
                      onSelected: (_) => setState(() => _status = st.$1),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: TextField(
                  decoration: rotulo('Buscar por número, cliente ou barbeiro').copyWith(prefixIcon: const Icon(Icons.search)),
                  onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
                ),
              ),
              if (_status == 'todas' || _status == 'aberta') ...[
                const Secao('Abertas (de qualquer dia)'),
                if (abertas.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('Nenhuma comanda aberta.', style: TextStyle(color: textoSuave))),
                for (final d in abertas) linha(d),
              ],
              if (_status == 'todas' || _status == 'fechada') ...[
                Secao('Fechadas — $_rotuloPeriodo'),
                if (fechadas.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('Nenhuma comanda fechada neste período.', style: TextStyle(color: textoSuave))),
                for (final d in fechadas) linha(d),
              ],
              if ((_status == 'todas' && estornadas.isNotEmpty) || _status == 'estornada') ...[
                Secao('Estornadas — $_rotuloPeriodo'),
                if (estornadas.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('Nenhuma comanda estornada neste período.', style: TextStyle(color: textoSuave))),
                for (final d in estornadas) linha(d),
              ],
            ]);
          },
        ),
      ),
    );
  }
}

/// Ordem de serviço: cliente, barbeiro, itens consumidos, totais e os dois botões principais
/// ("Lançar consumo" e "Fechar comanda").
class ComandaPage extends StatefulWidget {
  final String id;
  const ComandaPage({super.key, required this.id});
  @override
  State<ComandaPage> createState() => _ComandaPageState();
}

class _ComandaPageState extends State<ComandaPage> {
  bool _salvando = false;
  DocumentReference<Map<String, dynamic>> get _ref => col('comandas').doc(widget.id);

  @override
  void initState() {
    super.initState();
    // comanda já aberta com serviço cobrado de quem tem crédito: corrige ao abrir a tela
    WidgetsBinding.instance.addPostFrameCallback((_) => _aplicarCreditos());
  }


  Future<void> _seguro(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<List<Doc>> _profs() async => (await col('profissionais').orderBy('nome').get()).docs.where((d) => d.data()['ativo'] != false).toList();

  /// Cliente escolhido no cadastro: a comanda fica ligada a ele e os créditos de pacote já entram.
  Future<void> _trocarCliente(String atual) async {
    final cli = await _escolherCliente(atual, titulo: 'Cliente da comanda');
    if (cli == null || !mounted) return;
    await _seguro(() async {
      final email = str((await col('clientes').doc(cli.$1).get()).data()?['email']).trim().toLowerCase();
      // créditos separados para o cliente anterior voltam a ser cobrados antes de procurar os do novo
      if (cli.$2 != atual) await OsService.retirarCreditos(widget.id);
      await _ref.update({'clienteNome': cli.$2, 'clienteId': cli.$1, 'clienteUid': null, 'clienteEmail': email});
    });
    await _aplicarCreditos();
  }

  /// Serviço de quem tem crédito de pacote entra como "Crédito de pacote" (R$ 0). O crédito só é gasto ao fechar.
  Future<void> _aplicarCreditos() => _seguro(() async {
        final cobertos = await OsService.aplicarCreditos(widget.id);
        if (cobertos.isNotEmpty && mounted) aviso(context, 'Usando crédito de pacote: ${cobertos.join(', ')}.');
      });

  Future<void> _trocarBarbeiro() async {
    final profs = await _profs();
    if (!mounted) return;
    final pid = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Barbeiro responsável', style: TextStyle(fontWeight: FontWeight.w700))),
          for (final p in profs) ListTile(leading: AvatarProf(p.data(), raio: 16), title: Text(str(p.data()['nome'])), onTap: () => Navigator.pop(c, p.id)),
        ]),
      ),
    );
    if (pid == null) return;
    final p = profs.firstWhere((e) => e.id == pid);
    await _ref.update({'profissionalId': pid, 'profissionalNome': str(p.data()['nome'])});
  }

  /// Botão 1 — Lançar consumo: escolhe serviço, produto, gorjeta ou item avulso.
  Future<void> _lancarConsumo(Map<String, dynamic> c) async {
    final tipo = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('Lançar consumo', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
          ListTile(leading: const Icon(Icons.content_cut, color: Color(0xFFC38BD8)), title: const Text('Serviço'), onTap: () => Navigator.pop(ctx, 'servico')),
          ListTile(
              leading: const Icon(Icons.confirmation_number_outlined, color: Color(0xFF2FAE5D)),
              title: const Text('Serviço com crédito de pacote'),
              subtitle: const Text('Cliente já tem pacote: usa um crédito (R\$ 0 na comanda)'),
              onTap: () => Navigator.pop(ctx, 'credito')),
          ListTile(
              leading: const Icon(Icons.card_giftcard, color: Color(0xFFE69A1C)),
              title: const Text('Vender pacote'),
              subtitle: const Text('Os créditos ficam no cadastro do cliente'),
              onTap: () => Navigator.pop(ctx, 'pacote')),
          ListTile(leading: const Icon(Icons.shopping_bag_outlined, color: Color(0xFF6EA8FE)), title: const Text('Produto do estoque'), onTap: () => Navigator.pop(ctx, 'produto')),
          ListTile(leading: const Icon(Icons.volunteer_activism_outlined, color: verdeOk), title: const Text('Gorjeta'), onTap: () => Navigator.pop(ctx, 'gorjeta')),
          ListTile(leading: const Icon(Icons.edit_note), title: const Text('Item avulso (digitar)'), onTap: () => Navigator.pop(ctx, 'avulso')),
        ]),
      ),
    );
    if (tipo == null || !mounted) return;
    if (tipo == 'pacote') return _venderPacote(c);
    if (tipo == 'credito') return _usarCredito(c);
    Map<String, dynamic>? base;
    if (tipo == 'servico') {
      final servs = (await col('servicos').orderBy('nome').get()).docs.where((d) => d.data()['ativo'] != false).toList();
      if (!mounted) return;
      final s = await _escolher(servs, 'Serviço', (m) => brl(toDouble(m['preco'])));
      if (s == null) return;
      base = {'tipo': 'servico', 'nome': str(s.data()['nome']), 'valor': toDouble(s.data()['preco']), 'servicoId': s.id};
    } else if (tipo == 'produto') {
      final itens = (await col('estoque_itens').orderBy('nome').get()).docs.where((d) => toDouble(d.data()['precoVenda']) > 0).toList();
      if (!mounted) return;
      if (itens.isEmpty) return aviso(context, 'Para vender produtos, informe o "preço de venda" no cadastro do item em Estoque.');
      final p = await _escolher(itens, 'Produto', (m) => '${brl(toDouble(m['precoVenda']))} • estoque ${fmtNum(toDouble(m['quantidade']))}');
      if (p == null) return;
      base = {'tipo': 'produto', 'nome': str(p.data()['nome']), 'valor': toDouble(p.data()['precoVenda']), 'estoqueItemId': p.id};
    } else if (tipo == 'gorjeta') {
      base = {'tipo': 'gorjeta', 'nome': 'Gorjeta', 'valor': 0.0};
    } else {
      base = {'tipo': 'produto', 'nome': '', 'valor': 0.0};
    }
    base['qtd'] = 1;
    base['desconto'] = 0.0;
    if (tipo != 'produto' && tipo != 'avulso') {
      base['profissionalId'] = str(c['profissionalId']);
      base['profissionalNome'] = str(c['profissionalNome']);
    }
    if (!mounted) return;
    await _editarItem(base, novo: true, avulso: tipo == 'avulso');
  }

  /// Vender pacote: escolhe o pacote e o cliente (cadastro). Os créditos nascem ao fechar a comanda
  Future<void> _venderPacote(Map<String, dynamic> c) async {
    final pacotes = (await col('pacotes').orderBy('nome').get()).docs.where((d) => d.data()['ativo'] != false).toList();
    if (!mounted) return;
    if (pacotes.isEmpty) return aviso(context, 'Cadastre os pacotes em Menu › Serviços e pacotes.');
    final pac = await _escolher(pacotes, 'Pacote', (m) => brl(toDouble(m['preco'])));
    if (pac == null || !mounted) return;
    final cli = await _escolherCliente(str(c['clienteNome']));
    if (cli == null || !mounted) return;
    final preco = toDouble(pac.data()['preco']);
    final itensPac = PacotesService.itensComValor(pac.data(), preco);
    final creditos = itensPac.fold<int>(0, (a, i) => a + toInt(i['qtd']));
    final ok = await confirmar(
        context,
        'Vender "${pac.data()['nome']}" para ${cli.$2} por ${brl(preco)}?\n'
        '$creditos crédito(s): ${itensPac.map((i) => '${i['qtd']}× ${i['nome']} (${brl(toDouble(i['valorCredito']))} cada)').join(', ')}.\n'
        'O valor entra no caixa da barbearia ao fechar a comanda, e os créditos ficam no cadastro do cliente.',
        ok: 'Lançar venda');
    if (!ok) return;
    // e-mail do cadastro: é por ele que os créditos ficam ligados ao cliente (agendamento e comanda)
    var emailCli = '';
    try {
      emailCli = str((await col('clientes').doc(cli.$1).get()).data()?['email']).trim().toLowerCase();
    } catch (_) {}
    await _seguro(() => OsService.salvarItem(widget.id, {
          'tipo': 'pacote',
          'clienteVendaEmail': emailCli,
          'nome': 'Pacote ${pac.data()['nome']}',
          'pacoteId': pac.id,
          'pacoteNome': str(pac.data()['nome']),
          'pacoteItens': itensPac,
          'validadeDias': toInt(pac.data()['validadeDias']),
          'clienteVendaId': cli.$1,
          'clienteVendaNome': cli.$2,
          'clienteVendaTelefone': cli.$3,
          'valor': preco,
          'qtd': 1,
          'desconto': 0.0,
        }));
    // se a comanda ainda está "Sem cadastro", passa a ser do cliente escolhido
    if (str(c['clienteNome']).isEmpty || c['clienteNome'] == 'Sem cadastro') await _ref.update({'clienteNome': cli.$2, 'clienteId': cli.$1});
  }

  /// Escolhe um cliente do cadastro (id, nome, telefone) ou cadastra na hora.
  Future<(String, String, String)?> _escolherCliente(String sugestao, {String titulo = 'Cliente do pacote'}) async {
    final docs = (await col('clientes').orderBy('nome').get()).docs;
    if (!mounted) return null;
    var busca = sugestao == 'Sem cadastro' ? '' : sugestao;
    return showModalBottomSheet<(String, String, String)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final f = docs.where((d) => busca.isEmpty || str(d.data()['nome']).toLowerCase().contains(busca.toLowerCase())).take(40).toList();
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
              child: ListView(shrinkWrap: true, children: [
                ListTile(title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w700))),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextFormField(
                    initialValue: busca,
                    decoration: rotulo('Buscar ou digitar o nome').copyWith(prefixIcon: const Icon(Icons.search)),
                    onChanged: (v) => setS(() => busca = v.trim()),
                  ),
                ),
                for (final d in f)
                  ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: Text(str(d.data()['nome'])),
                    subtitle: '${d.data()['telefone'] ?? ''} ${d.data()['email'] ?? ''}'.trim().isEmpty
                        ? null
                        : Text([str(d.data()['telefone']), str(d.data()['email'])].where((x) => x.isNotEmpty).join(' • ')),
                    onTap: () => Navigator.pop(ctx, (d.id, str(d.data()['nome']), str(d.data()['telefone']))),
                  ),
                if (busca.isNotEmpty && !docs.any((d) => str(d.data()['nome']).toLowerCase() == busca.toLowerCase()))
                  ListTile(
                    leading: const Icon(Icons.person_add_alt),
                    title: Text('Cadastrar "$busca"'),
                    onTap: () async {
                      final r = await col('clientes').add({'nome': busca, 'telefone': '', 'criadoEm': FieldValue.serverTimestamp()});
                      if (ctx.mounted) Navigator.pop(ctx, (r.id, busca, ''));
                    },
                  ),
              ]),
            ),
          ),
        );
      }),
    );
  }

  /// Usar crédito de pacote: lista os pacotes com saldo (os do cliente da comanda primeiro).
  Future<void> _usarCredito(Map<String, dynamic> c) async {
    final vendas = (await PacotesService.vendas.where('status', isEqualTo: 'ativo').get()).docs.where((d) => PacotesService.utilizavel(d.data())).toList();
    if (!mounted) return;
    if (vendas.isEmpty) return aviso(context, 'Nenhum cliente com crédito de pacote disponível.');
    // créditos já lançados nesta comanda (ainda não consumidos) contam no saldo
    final lancados = await PacotesService.reservadosEmComandas(exceto: widget.id).catchError((_) => <String, int>{});
    if (!mounted) return;
    for (final i in OsService.itensDe(c).where(OsService.usaCredito)) {
      final k = '${i['pacoteVendaId']}|${i['servicoId']}';
      lancados[k] = (lancados[k] ?? 0) + OsService.qtdItem(i).round();
    }
    final nomeOs = str(c['clienteNome']).toLowerCase();
    vendas.sort((a, b) {
      final x = (str(a.data()['clienteNome']).toLowerCase() == nomeOs ? 0 : 1) - (str(b.data()['clienteNome']).toLowerCase() == nomeOs ? 0 : 1);
      return x != 0 ? x : str(a.data()['clienteNome']).compareTo(str(b.data()['clienteNome']));
    });
    final opcoes = <(Doc, Map<String, dynamic>, int)>[];
    for (final v in vendas) {
      for (final it in PacotesService.itensDe(v.data())) {
        final resta = toInt(it['qtd']) - toInt(it['usados']) - (lancados['${v.id}|${it['servicoId']}'] ?? 0);
        if (resta > 0) opcoes.add((v, it, resta));
      }
    }
    if (opcoes.isEmpty) return aviso(context, 'Os créditos disponíveis já foram lançados nesta ou em outra comanda aberta.');
    var busca = '';
    final esc = await showModalBottomSheet<(Doc, Map<String, dynamic>, int)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final f = opcoes.where((o) => busca.isEmpty || '${o.$1.data()['clienteNome']} ${o.$1.data()['pacoteNome']}'.toLowerCase().contains(busca.toLowerCase())).toList();
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
              child: ListView(shrinkWrap: true, children: [
                const ListTile(title: Text('Crédito de pacote', style: TextStyle(fontWeight: FontWeight.w700))),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    decoration: rotulo('Buscar cliente ou pacote').copyWith(prefixIcon: const Icon(Icons.search)),
                    onChanged: (v) => setS(() => busca = v.trim()),
                  ),
                ),
                for (final o in f)
                  ListTile(
                    leading: const Icon(Icons.confirmation_number_outlined, color: verdeOk),
                    title: Text('${o.$1.data()['clienteNome']} — ${o.$2['nome']}'),
                    subtitle: Text('${o.$1.data()['pacoteNome']} • restam ${o.$3} crédito(s)'
                        '${toDate(o.$1.data()['validadeAte']) != null ? ' • vale até ${fmtData(toDate(o.$1.data()['validadeAte'])!)}' : ''}'),
                    trailing: Text(brl(toDouble(o.$2['valorCredito']))),
                    onTap: () => Navigator.pop(ctx, o),
                  ),
              ]),
            ),
          ),
        );
      }),
    );
    if (esc == null || !mounted) return;
    final (venda, it, _) = esc;
    final item = PacotesService.itemCredito(venda, it, profissionalId: str(c['profissionalId']), profissionalNome: str(c['profissionalNome']));
    await _editarItem(item, novo: true);
    if (str(c['clienteNome']).isEmpty || c['clienteNome'] == 'Sem cadastro') await _ref.update({'clienteNome': str(venda.data()['clienteNome']), 'clienteId': str(venda.data()['clienteId'])});
  }

  Future<Doc?> _escolher(List<Doc> docs, String titulo, String Function(Map<String, dynamic>) detalhe) => showModalBottomSheet<Doc>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
            child: ListView(shrinkWrap: true, children: [
              ListTile(title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w700))),
              if (docs.isEmpty) const ListTile(title: Text('Nada cadastrado.')),
              for (final d in docs)
                ListTile(title: Text(str(d.data()['nome'])), trailing: Text(detalhe(d.data())), onTap: () => Navigator.pop(c, d)),
            ]),
          ),
        ),
      );

  /// Quantidade, preço unitário, desconto e barbeiro do item; mostra o subtotal na hora.
  Future<void> _editarItem(Map<String, dynamic> item, {bool novo = false, bool avulso = false}) async {
    if (item['tipo'] == 'pacote') {
      // venda de pacote: só dá para tirar da comanda (o preço é o do pacote)
      if (await confirmar(context, 'Tirar "${item['nome']}" desta comanda?', ok: 'Tirar')) {
        await _seguro(() => OsService.removerItem(widget.id, item['k']));
      }
      return;
    }
    final credito = OsService.usaCredito(item);
    final profs = (item['tipo'] == 'servico' || item['tipo'] == 'gorjeta') ? await _profs() : <Doc>[];
    if (!mounted) return;
    final nome = TextEditingController(text: str(item['nome']));
    final qtd = TextEditingController(text: fmtNum(OsService.qtdItem(item)));
    final preco = TextEditingController(text: toDouble(item['valor']) == 0 ? '' : toDouble(item['valor']).toStringAsFixed(2).replaceAll('.', ','));
    final desc = TextEditingController(text: toDouble(item['desconto']) == 0 ? '' : toDouble(item['desconto']).toStringAsFixed(2).replaceAll('.', ','));
    String profId = str(item['profissionalId']);
    if (profs.isNotEmpty && !profs.any((p) => p.id == profId)) profId = profs.first.id;
    final res = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, setS) {
        final it = {'valor': parseNum(preco.text), 'qtd': parseNum(qtd.text), 'desconto': parseNum(desc.text)};
        return AlertDialog(
          title: Text(novo ? 'Lançar ${item['tipo'] == 'servico' ? 'serviço' : item['tipo'] == 'gorjeta' ? 'gorjeta' : 'produto'}' : 'Alterar item'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (avulso || item['tipo'] == 'gorjeta' && !novo || str(item['nome']).isEmpty)
                TextField(controller: nome, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Descrição'))
              else
                Align(alignment: Alignment.centerLeft, child: Text(str(item['nome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              espaco,
              if (credito)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: tintVerde, borderRadius: BorderRadius.circular(10)),
                  child: Text('Pago com 1 crédito do pacote "${item['pacoteNome']}" (valor do crédito ${brl(toDouble(item['valorCredito']))}). '
                      'Cobrado R\$ 0,00 na comanda. O crédito só é usado quando a comanda for fechada.'),
                )
              else ...[
                Row(children: [
                  Expanded(
                    child: TextField(controller: qtd, keyboardType: tecladoValor, decoration: rotulo('Quantidade'), onChanged: (_) => setS(() {})),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                        controller: preco, keyboardType: tecladoValor, decoration: rotulo('Preço unitário', prefixo: r'R$ '), onChanged: (_) => setS(() {})),
                  ),
                ]),
                espaco,
                TextField(controller: desc, keyboardType: tecladoValor, decoration: rotulo('Desconto (opcional)', prefixo: r'R$ '), onChanged: (_) => setS(() {})),
              ],
              if (profs.isNotEmpty) ...[
                espaco,
                DropdownButtonFormField<String>(
                  initialValue: profId,
                  isExpanded: true,
                  decoration: rotulo('Barbeiro'),
                  items: [for (final p in profs) DropdownMenuItem(value: p.id, child: Text(str(p.data()['nome'])))],
                  onChanged: (v) => profId = v ?? profId,
                ),
              ],
              espaco,
              Row(children: [
                Expanded(child: Text('Subtotal do item', style: TextStyle(color: textoSuave))),
                Text(brl(OsService.totalItem(it)), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
              ]),
            ]),
          ),
          actions: [
            if (!novo) TextButton(onPressed: () => Navigator.pop(c, 'remover'), child: const Text('Remover', style: TextStyle(color: vermelho))),
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.pop(c, 'ok'), child: Text(novo ? 'Lançar' : 'Salvar')),
          ],
        );
      }),
    );
    if (res == 'remover') return _seguro(() => OsService.removerItem(widget.id, item['k']));
    if (res != 'ok') return;
    final q = credito ? 1.0 : parseNum(qtd.text);
    final v = credito ? 0.0 : parseNum(preco.text);
    if (!credito && (q <= 0 || v <= 0)) {
      if (mounted) aviso(context, 'Informe quantidade e preço maiores que zero.');
      return;
    }
    final novoItem = Map<String, dynamic>.from(item)
      ..['nome'] = nome.text.trim().isEmpty ? (str(item['nome']).isEmpty ? 'Item avulso' : str(item['nome'])) : nome.text.trim()
      ..['qtd'] = q
      ..['valor'] = v
      ..['desconto'] = credito ? 0.0 : parseNum(desc.text).clamp(0, q * v).toDouble();
    if (profs.isNotEmpty) {
      novoItem['profissionalId'] = profId;
      novoItem['profissionalNome'] = str(profs.firstWhere((p) => p.id == profId).data()['nome']);
    }
    await _seguro(() => OsService.salvarItem(widget.id, novoItem));
    if (novo && !credito && novoItem['tipo'] == 'servico') await _aplicarCreditos();
  }

  /// Botão 2 — Fechar comanda
  Future<void> _fechar(Map<String, dynamic> c) async {
    if (OsService.itensDe(c).isEmpty) return aviso(context, 'Lance pelo menos um serviço ou produto antes de fechar.');
    // créditos de pacote: o que passar do saldo vira serviço cobrado (nunca usa crédito a mais, nunca deixa de cobrar)
    List<String> mudou = [];
    Map<String, Map<String, dynamic>> profs = {};
    List<String> cobertos = [];
    try {
      // 1) o que o cliente tem em crédito de pacote não é cobrado (busca pelo e-mail/cadastro do cliente)
      cobertos = await OsService.aplicarCreditos(widget.id);
      // 2) o que passar do saldo vira serviço cobrado
      mudou = await OsService.conferirCreditos(widget.id);
      if (mudou.isNotEmpty || cobertos.isNotEmpty) c = (await _ref.get()).data() ?? c;
      profs = {for (final d in (await col('profissionais').get()).docs) d.id: d.data()};
    } catch (e) {
      if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    // créditos de pacote que vão gerar comissão R$ 0 (barbeiro sem % configurado)
    final semComissao = <String>{
      for (final i in OsService.itensDe(c).where(OsService.usaCredito))
        if ((OsService.pctPacote(profs[str(i['profissionalId'])] ??
                    profs.values.where((p) => str(p['nome']).trim().toLowerCase() == str(i['profissionalNome']).trim().toLowerCase()).firstOrNull) ??
                0) <=
            0)
          str(i['profissionalNome']).isEmpty ? 'sem barbeiro escolhido' : str(i['profissionalNome']),
    };
    String forma = formasPagamento.contains(str(c['formaPagamento'])) ? str(c['formaPagamento']) : 'Pix';
    final cfg = ConfigScope.of(context);
    final total = OsService.total(c);
    final codigoPix = codigoPixBarbearia(cfg, total, txid: 'OS${c['numero'] ?? ''}');
    // Atendimento já pago pelo app (Mercado Pago)?
    Map<String, dynamic>? agPago;
    final agIdOs = str(c['agendamentoId']);
    if (agIdOs.isNotEmpty) {
      try {
        final a = await col('agendamentos').doc(agIdOs).get();
        if (a.exists && agendamentoPago(a.data()!)) agPago = a.data();
      } catch (_) {}
    }
    if (agPago != null) forma = 'Pago pelo app';
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Fechar comanda nº ${c['numero']}'),
          content: SingleChildScrollView(
           child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Total: ${brl(total)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            if (cobertos.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: verdeOk.withAlpha(28), borderRadius: BorderRadius.circular(10), border: Border.all(color: verdeOk)),
                child: Text('Usando crédito de pacote do cliente (não cobrado):\n${cobertos.map((m) => '• $m').join('\n')}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
            if (mudou.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: laranja.withAlpha(30), borderRadius: BorderRadius.circular(10), border: Border.all(color: laranja)),
                child: Text('Créditos do pacote acabaram:\n${mudou.map((m) => '• $m').join('\n')}', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
            if (OsService.itensDe(c).any((i) => i['tipo'] == 'servico' && !OsService.usaCredito(i) && OsService.totalItem(i) <= 0)) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: vermelho.withAlpha(25), borderRadius: BorderRadius.circular(10), border: Border.all(color: vermelho)),
                child: Text(
                    'Atenção: ${OsService.itensDe(c).where((i) => i['tipo'] == 'servico' && !OsService.usaCredito(i) && OsService.totalItem(i) <= 0).map((i) => str(i['nome'])).join(', ')} '
                    'está com R\$ 0,00 e não é crédito de pacote. Volte e ajuste o preço se o cliente deve pagar.',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
            if (semComissao.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: vermelho.withAlpha(25), borderRadius: BorderRadius.circular(10), border: Border.all(color: vermelho)),
                child: Text('Atenção: comissão do pacote vai sair R\$ 0,00 para ${semComissao.join(', ')}. '
                    'Configure o % de comissão em Menu › Equipe antes de fechar.',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
            if (agPago != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: verdeOk.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
                child: Text('✅ ${rotuloPagamento(agPago)} (Mercado Pago). '
                    '${toDouble((agPago['pagamento'] as Map)['valor']) < total - 0.009 ? 'Falta receber ${brl(total - toDouble((agPago['pagamento'] as Map)['valor']))} na barbearia.' : 'Nada a receber do cliente.'}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
            espaco,
            DropdownButtonFormField<String>(
              initialValue: forma,
              decoration: rotulo('Forma de pagamento'),
              items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
              onChanged: (v) => setS(() => forma = v ?? forma),
            ),
            espaco,
            if (forma == 'Pix' && codigoPix != null) ...[
              Center(child: PixQrCard(codigo: codigoPix, valor: total, chave: cfg.chavePix)),
              const SizedBox(height: 6),
              Text('Mostre o QR code ao cliente. Feche a comanda depois de conferir o Pix na sua conta.',
                  style: TextStyle(color: textoSuave, fontSize: 13)),
              espaco,
            ],
            if (forma == 'Pix' && codigoPix == null) ...[
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.qr_code_2),
                  title: const Text('Cadastre a chave Pix'),
                  subtitle: const Text('Em Menu › Empresa › Pix da barbearia, para o QR code aparecer aqui.'),
                ),
              ),
              espaco,
            ],
            Text('Ao fechar, o valor entra no caixa, os produtos saem do estoque e as comissões são lançadas. '
                'Depois de fechada, a comanda não pode ser alterada (só estornada).',
                style: TextStyle(color: textoSuave, fontSize: 13)),
           ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Fechar comanda')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _salvando = true);
    try {
      final lancado = await OsService.fechar(widget.id, formaPagamento: forma);
      if (!mounted) return;
      aviso(context, 'Comanda fechada: ${brl(lancado)} lançado no caixa.');
    } catch (e) {
      if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _estornar(Map<String, dynamic> c) async {
    final motivo = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Estornar comanda nº ${c['numero']}?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Será lançada uma saída de ${brl(toDouble(c['total']))} no caixa, os produtos voltam ao estoque e as comissões são descontadas. '
              'O lançamento original continua no histórico.'),
          espaco,
          TextField(controller: motivo, decoration: rotulo('Motivo do estorno')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Voltar')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: vermelho), onPressed: () => Navigator.pop(ctx, true), child: const Text('Estornar')),
        ],
      ),
    );
    if (ok != true) return;
    await _seguro(() async {
      await OsService.estornar(widget.id, motivo: motivo.text.trim());
      if (mounted) aviso(context, 'Comanda estornada.');
    });
  }

  Widget _info(String rotuloTxt, String valor, {VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            SizedBox(width: 130, child: Text(rotuloTxt, style: TextStyle(color: textoSuave))),
            Expanded(child: Text(valor, style: const TextStyle(fontWeight: FontWeight.w600))),
            if (onTap != null) Icon(Icons.chevron_right, color: textoSuave, size: 20),
          ]),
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
            title: Text(c == null ? 'Comandas' : 'Comanda nº ${c['numero']}'),
            actions: [
              if (aberta && OsService.itensDe(c!).isEmpty)
                IconButton(
                  tooltip: 'Excluir comanda vazia',
                  icon: const Icon(Icons.delete_outline, color: vermelho),
                  onPressed: () async {
                    if (await confirmar(context, 'Excluir esta comanda?', ok: 'Excluir')) {
                      final ag = str(c['agendamentoId']);
                      await _ref.delete();
                      if (ag.isNotEmpty) await col('agendamentos').doc(ag).update({'comandaId': null});
                      if (context.mounted) Navigator.pop(context);
                    }
                  },
                ),
            ],
          ),
          body: c == null
              ? (s.hasData ? const Vazio('Comanda não encontrada.') : const Center(child: CircularProgressIndicator()))
              : _corpo(c, aberta),
        );
      },
    );
  }

  Widget _corpo(Map<String, dynamic> c, bool aberta) {
    final itens = OsService.itensDe(c);
    final servicos = itens.where((i) => i['tipo'] == 'servico' || i['tipo'] == 'gorjeta').toList();
    final produtos = itens.where((i) => i['tipo'] == 'produto').toList();
    final pacotes = itens.where((i) => i['tipo'] == 'pacote').toList();
    final sub = aberta ? OsService.subtotal(c) : toDouble(c['subtotal'] ?? OsService.subtotal(c));
    final desc = aberta ? OsService.desconto(c) : toDouble(c['desconto'] ?? OsService.desconto(c));
    final tot = aberta ? OsService.total(c) : toDouble(c['total']);
    final criada = toDate(c['criadaEm']);
    final fechada = toDate(c['fechadaEm']);

    Widget tabela(String titulo, List<Map<String, dynamic>> lista) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Secao(titulo),
          if (lista.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 10), child: Text('Nenhum.', style: TextStyle(color: textoSuave))),
          for (final i in lista)
            InkWell(
              onTap: aberta ? () => _editarItem(i) : null,
              child: Container(
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: linhaCor))),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(str(i['nome']), style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(
                        [
                          if (OsService.usaCredito(i)) 'crédito do pacote ${str(i['pacoteNome'])} (vale ${brl(toDouble(i['valorCredito']))})'
                          else if (i['tipo'] == 'pacote') 'para ${str(i['clienteVendaNome'])} • ${toInt(((i['pacoteItens'] as List?) ?? []).fold<int>(0, (a, x) => a + toInt((x as Map)['qtd'])))} crédito(s)'
                          else '${fmtNum(OsService.qtdItem(i))} × ${brl(toDouble(i['valor']))}',
                          if (OsService.descontoItem(i) > 0) 'desconto ${brl(OsService.descontoItem(i))}',
                          if (str(i['profissionalNome']).isNotEmpty) str(i['profissionalNome']),
                        ].join(' • '),
                        style: TextStyle(color: textoSuave, fontSize: 13),
                      ),
                    ]),
                  ),
                  Text(brl(OsService.totalItem(i)), style: const TextStyle(fontWeight: FontWeight.w800)),
                  if (aberta) Icon(Icons.edit_outlined, size: 18, color: textoSuave),
                ]),
              ),
            ),
        ]);

    return Column(children: [
      Expanded(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
              Container(
                margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(14), border: Border.all(color: linhaCor)),
                child: Column(children: [
                  Row(children: [
                    Expanded(child: Text('Comanda nº ${c['numero']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
                    seloStatusOs(str(c['status'])),
                  ]),
                  const SizedBox(height: 4),
                  _info('Cliente', str(c['clienteNome']), onTap: aberta ? () => _trocarCliente(str(c['clienteNome'])) : null),
                  _info('Barbeiro', str(c['profissionalNome']).isEmpty ? 'Escolher' : str(c['profissionalNome']), onTap: aberta ? _trocarBarbeiro : null),
                  _info('Barbearia', ConfigScope.of(context).nome),
                  if (criada != null) _info('Aberta em', fmtDataHora(criada)),
                  if (fechada != null) _info('Fechada em', '${fmtDataHora(fechada)}${str(c['fechadaPor']).isEmpty ? '' : ' por ${c['fechadaPor']}'}'),
                  if (!aberta) _info('Pagamento', str(c['formaPagamento'])),
                  if (c['status'] == 'estornada') _info('Estorno', '${fmtDataHora(toDate(c['estornadaEm'])!)} — ${str(c['motivoEstorno']).isEmpty ? 'sem motivo' : c['motivoEstorno']}'),
                ]),
              ),
              if (aberta) _SugestaoCredito(comandaId: widget.id, c: c),
              tabela('Serviços realizados', servicos),
              tabela('Produtos consumidos', produtos),
              if (pacotes.isNotEmpty) tabela('Pacotes vendidos', pacotes),
            ]),
          ),
        ),
      ),
      // Rodapé sempre acima da barra do sistema (tablets com barra de tarefas/navegação).
      SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Container(
          decoration: BoxDecoration(color: superficie, border: Border(top: BorderSide(color: linhaCor))),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(children: [
                Row(children: [Expanded(child: Text('Subtotal', style: TextStyle(color: textoSuave))), Text(brl(sub))]),
                if (desc > 0)
                  Row(children: [Expanded(child: Text('Descontos', style: TextStyle(color: textoSuave))), Text('− ${brl(desc)}', style: const TextStyle(color: vermelho))]),
                Row(children: [
                  Expanded(child: Text('Valor total', style: TextStyle(color: textoSuave, fontSize: 18))),
                  Text(brl(tot), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 10),
                if (aberta)
                  Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('btnLancarConsumo'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: _salvando ? null : () => _lancarConsumo(c),
                        icon: const Icon(Icons.add_shopping_cart),
                        label: const Text('Lançar consumo'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('btnFecharOs'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: _salvando ? null : () => _fechar(c),
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Fechar comanda'),
                      ),
                    ),
                  ])
                else if (c['status'] == 'fechada')
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: vermelho),
                      onPressed: () => _estornar(c),
                      icon: const Icon(Icons.undo),
                      label: const Text('Estornar comanda'),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Comanda aberta com serviço cobrado normalmente, mas o cliente tem crédito de pacote para ele:
/// oferece trocar por "Crédito de pacote — serviço" (R$ 0). Sem crédito, nada aparece e cobra normal.
class _SugestaoCredito extends StatefulWidget {
  final String comandaId;
  final Map<String, dynamic> c;
  const _SugestaoCredito({required this.comandaId, required this.c});
  @override
  State<_SugestaoCredito> createState() => _SugestaoCreditoState();
}

class _SugestaoCreditoState extends State<_SugestaoCredito> {
  Future<List<(Map<String, dynamic>, Doc, Map<String, dynamic>)>>? _f;
  Future<List<Doc>>? _pend;
  String _chave = '';

  /// Pacotes que o cliente comprou pelo app e ainda vai pagar aqui.
  Future<List<Doc>> _pendentes() async {
    final uid = str(widget.c['clienteUid']);
    if (uid.isEmpty) return [];
    return (await PacotesService.vendas.where('clienteUid', isEqualTo: uid).get()).docs.where((d) => d.data()['status'] == 'pendente').toList();
  }

  Future<void> _receber(Doc d) async {
    final formas = formasPagamento.where((f) => f != 'Pacote' && f != 'Pago pelo app').toList();
    final forma = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('Receber ${brl(toDouble(d.data()['valorVenda']))} do pacote "${d.data()['pacoteNome']}"', style: const TextStyle(fontWeight: FontWeight.w800))),
          for (final f in formas) ListTile(leading: const Icon(Icons.payments_outlined), title: Text(f), onTap: () => Navigator.pop(c, f)),
        ]),
      ),
    );
    if (forma == null || !mounted) return;
    try {
      await PacotesService.confirmarPagamento(d.id, formaPagamento: forma);
      // créditos liberados: os serviços desta comanda cobertos pelo pacote já passam a usar o crédito
      for (final (item, venda, it) in await _buscar()) {
        await OsService.salvarItem(widget.comandaId, {
          ...PacotesService.itemCredito(venda, it, profissionalId: str(item['profissionalId']), profissionalNome: str(item['profissionalNome'])),
          'k': item['k'],
        });
      }
      if (mounted) aviso(context, 'Pacote pago: valor no financeiro e créditos liberados.');
    } catch (e) {
      if (mounted) aviso(context, '$e');
    }
    if (mounted) setState(() => _chave = '');
  }

  Future<List<(Map<String, dynamic>, Doc, Map<String, dynamic>)>> _buscar() async {
    final c = widget.c;
    final itens = OsService.itensDe(c);
    final lancados = <String, int>{};
    for (final i in itens.where(OsService.usaCredito)) {
      final k = '${i['pacoteVendaId']}|${i['servicoId']}';
      lancados[k] = (lancados[k] ?? 0) + OsService.qtdItem(i).round();
    }
    final out = <(Map<String, dynamic>, Doc, Map<String, dynamic>)>[];
    for (final i in itens.where((i) => i['tipo'] == 'servico' && !OsService.usaCredito(i) && str(i['servicoId']).isNotEmpty)) {
      final cr = await PacotesService.creditoPara(
        clienteUid: str(c['clienteUid']),
        clienteEmail: str(c['clienteEmail']),
        clienteId: str(c['clienteId']),
        clienteNome: str(c['clienteNome']),
        servicoId: str(i['servicoId']),
        servicoNome: str(i['servicoNome']).isEmpty ? str(i['nome']) : str(i['servicoNome']),
        jaLancados: lancados,
        excetoComanda: widget.comandaId,
      );
      if (cr == null) continue;
      final k = '${cr.$1.id}|${i['servicoId']}';
      lancados[k] = (lancados[k] ?? 0) + 1;
      out.add((i, cr.$1, cr.$2));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final itens = OsService.itensDe(widget.c);
    final chave = '${widget.c['clienteUid']}|${widget.c['clienteNome']}|${itens.map((i) => '${i['k']}:${i['servicoId']}:${i['pacoteVendaId']}').join(',')}';
    if (chave != _chave) {
      _chave = chave;
      _f = _buscar().catchError((_) => <(Map<String, dynamic>, Doc, Map<String, dynamic>)>[]);
      _pend = _pendentes().catchError((_) => <Doc>[]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FutureBuilder<List<Doc>>(
        future: _pend,
        builder: (c, s) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final d in s.data ?? const <Doc>[])
            Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: laranja.withAlpha(25), borderRadius: BorderRadius.circular(14), border: Border.all(color: laranja)),
              child: Row(children: [
                const Icon(Icons.card_giftcard, color: laranja),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Pacote "${d.data()['pacoteNome']}" comprado pelo app — receber ${brl(toDouble(d.data()['valorVenda']))}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                FilledButton(onPressed: () => _receber(d), child: const Text('Recebi')),
              ]),
            ),
        ]),
      ),
      _sugestoes(),
    ]);
  }

  Widget _sugestoes() {
    return FutureBuilder<List<(Map<String, dynamic>, Doc, Map<String, dynamic>)>>(
      future: _f,
      builder: (c, s) {
        final l = s.data ?? const [];
        if (l.isEmpty) return const SizedBox();
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: verdeOk.withAlpha(25), borderRadius: BorderRadius.circular(14), border: Border.all(color: verdeOk)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Row(children: [
              Icon(Icons.confirmation_number_outlined, color: verdeOk),
              SizedBox(width: 8),
              Expanded(child: Text('O cliente tem crédito de pacote', style: TextStyle(fontWeight: FontWeight.w800))),
            ]),
            for (final (item, venda, it) in l)
              Row(children: [
                Expanded(
                  child: Text('${item['nome']}: usar 1 crédito do pacote "${venda.data()['pacoteNome']}" '
                      '(restam ${toInt(it['qtd']) - toInt(it['usados'])})'),
                ),
                TextButton(
                  onPressed: () async {
                    final novo = {
                      ...PacotesService.itemCredito(venda, it,
                          profissionalId: str(item['profissionalId']), profissionalNome: str(item['profissionalNome'])),
                      'k': item['k'],
                    };
                    try {
                      await OsService.salvarItem(widget.comandaId, novo);
                    } catch (e) {
                      if (context.mounted) aviso(context, '$e');
                    }
                  },
                  child: const Text('Usar crédito'),
                ),
              ]),
          ]),
        );
      },
    );
  }
}
