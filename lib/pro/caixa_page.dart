import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../admin/faturamento_page.dart';
import '../admin/lancamento_detalhe.dart';
import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

String _chaveDia(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Caixa do dia: movimentações (comandas, entradas e saídas), valor inicial e saldo.
class CaixaPage extends StatefulWidget {
  const CaixaPage({super.key});
  @override
  State<CaixaPage> createState() => _CaixaPageState();
}

class _CaixaPageState extends State<CaixaPage> {
  DateTime _dia = inicioDia(DateTime.now());

  DocumentReference<Map<String, dynamic>> get _caixaRef => col('caixas').doc(_chaveDia(_dia));

  Future<void> _movimento(bool entrada) async {
    final desc = TextEditingController();
    final valor = TextEditingController();
    String forma = 'Dinheiro';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(entrada ? 'Entrada no caixa' : 'Saída do caixa'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: desc,
                textCapitalization: TextCapitalization.sentences,
                decoration: rotulo(entrada ? 'Descrição (ex.: venda avulsa)' : 'Descrição (ex.: vale, compra de café)'),
              ),
              espaco,
              TextField(controller: valor, keyboardType: tecladoValor, decoration: rotulo('Valor', prefixo: r'R$ ')),
              espaco,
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
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Lançar')),
          ],
        ),
      ),
    );
    if (ok != true || parseNum(valor.text) <= 0) return;
    final agora = DateTime.now();
    final quando = Timestamp.fromDate(DateTime(_dia.year, _dia.month, _dia.day, agora.hour, agora.minute));
    await col('lancamentos').add({
      'tipo': entrada ? 'receber' : 'pagar',
      'descricao': desc.text.trim().isEmpty ? (entrada ? 'Entrada no caixa' : 'Saída do caixa') : desc.text.trim(),
      'categoria': entrada ? 'Outras receitas' : 'Outras despesas',
      'valor': parseNum(valor.text),
      'vencimento': quando,
      'status': 'pago',
      'dataPagamento': quando,
      'formaPagamento': forma,
      'origem': 'caixa',
      'criadoEm': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _valorInicial(double atual) async {
    final ctl = TextEditingController(text: atual.toStringAsFixed(2).replaceAll('.', ','));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Valor inicial (troco)'),
        content: TextField(controller: ctl, keyboardType: tecladoValor, decoration: rotulo('Valor', prefixo: r'R$ ')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok == true) {
      await _caixaRef.set({'valorInicial': parseNum(ctl.text), 'abertoEm': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    }
  }

  Future<void> _encerrar(double saldo, Map<String, double> porForma) async {
    if (!await confirmar(context, 'Encerrar o caixa de ${fmtData(_dia)} com saldo de ${brl(saldo)}?', ok: 'Encerrar')) return;
    await _caixaRef.set({
      'status': 'fechado',
      'saldoFinal': saldo,
      'porForma': porForma,
      'fechadoEm': FieldValue.serverTimestamp(),
      'fechadoPor': auth.currentUser?.email,
    }, SetOptions(merge: true));
    if (mounted) aviso(context, 'Caixa encerrado.');
  }

  /// Reabre um caixa encerrado (para corrigir ou lançar algo esquecido). Fica registrado quem reabriu e quando;
  /// ao encerrar de novo, o saldo final é recalculado.
  Future<void> _reabrir(Map<String, dynamic> caixa) async {
    final fechadoEm = toDate(caixa['fechadoEm']);
    if (!await confirmar(
      context,
      'Reabrir o caixa de ${fmtData(_dia)}?${fechadoEm != null ? '\nEle foi encerrado em ${fmtDataHora(fechadoEm)}${str(caixa['fechadoPor']).isNotEmpty ? ' por ${caixa['fechadoPor']}' : ''}.' : ''}'
      '\nVocê poderá lançar entradas e saídas de novo. Depois, é só encerrar outra vez.',
      ok: 'Reabrir caixa',
    )) return;
    try {
      await _caixaRef.set({
        'status': 'aberto',
        'reabertoEm': FieldValue.serverTimestamp(),
        'reabertoPor': auth.currentUser?.email,
        'reaberturas': FieldValue.arrayUnion([
          {'em': Timestamp.now(), 'por': auth.currentUser?.email, 'saldoAnterior': caixa['saldoFinal']}
        ]),
      }, SetOptions(merge: true));
      if (mounted) aviso(context, 'Caixa reaberto.');
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível reabrir o caixa: $e');
    }
  }

  Widget _botaoRedondo(IconData icone, Color fundo, Color cor, String dica, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(left: 14),
        child: Tooltip(
          message: dica,
          child: Material(
            color: fundo,
            shape: const CircleBorder(),
            elevation: 2,
            child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 54, height: 54, child: Icon(icone, color: cor))),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final fim = _dia.add(const Duration(days: 1));
    final nome = str(auth.currentUser?.displayName).isNotEmpty ? auth.currentUser!.displayName! : 'Caixa';
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _caixaRef.snapshots(),
      builder: (c, cs) {
        final caixa = cs.data?.data() ?? {};
        final inicial = toDouble(caixa['valorInicial']);
        final fechado = caixa['status'] == 'fechado';
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: col('lancamentos')
              .where('dataPagamento', isGreaterThanOrEqualTo: Timestamp.fromDate(_dia))
              .where('dataPagamento', isLessThan: Timestamp.fromDate(fim))
              .snapshots(),
          builder: (c, s) {
            final todos = (s.data?.docs ?? <Doc>[]).toList()
              ..sort((a, b) => toDate(a.data()['dataPagamento'])!.compareTo(toDate(b.data()['dataPagamento'])!));
            final docs = todos.where((d) => d.data()['status'] == 'pago').toList();
            final cancelados = todos.where((d) => d.data()['status'] == 'cancelado').toList();
            double saldo = inicial, entradas = 0, saidas = 0;
            final porForma = <String, double>{};
            for (final d in docs) {
              final v = toDouble(d.data()['valor']);
              final ent = d.data()['tipo'] == 'receber';
              saldo += ent ? v : -v;
              if (ent) {
                entradas += v;
              } else {
                saidas += v;
              }
              final f = str(d.data()['formaPagamento']).isEmpty ? 'Outro' : str(d.data()['formaPagamento']);
              porForma[f] = (porForma[f] ?? 0) + (ent ? v : -v);
            }
            return Scaffold(
              appBar: AppBar(
                title: Text('Caixa: $nome'),
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: fechado
                        ? FilledButton.tonalIcon(
                            onPressed: () => _reabrir(caixa),
                            icon: const Icon(Icons.lock_open, size: 18),
                            label: const Text('Reabrir caixa'),
                          )
                        : FilledButton.tonal(
                            onPressed: () => _encerrar(saldo, porForma),
                            child: const Text('Encerrar'),
                          ),
                  ),
                ],
              ),
              body: Column(children: [
                SeletorDia(dia: _dia, onChanged: (d) => setState(() => _dia = d)),
                const Secao('Movimentações'),
                _ResumoCaixa(dia: _dia, entradas: entradas, saidas: saidas, cancelados: cancelados.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']))),
                Expanded(
                  child: s.hasError
                      ? ErroTela(s.error)
                      : todos.isEmpty
                          ? const Vazio('Nenhuma movimentação neste dia. As O.S. fechadas aparecem aqui.', icone: Icons.point_of_sale)
                          : ListView(children: [for (final d in todos) LinhaLancamento(doc: d)]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    _botaoRedondo(Icons.description_outlined, superficie2, const Color(0xFF6EA8FE), 'Relatório',
                        () => abrirTela(context, 'Relatório do contador', const FaturamentoPage())),
                    if (!fechado)
                      _botaoRedondo(Icons.local_bar_outlined, tintAmarelo, const Color(0xFFB5651D), 'Venda de consumíveis',
                          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VendaConsumiveisPage()))),
                    if (!fechado) _botaoRedondo(Icons.add, tintVerde, verdeOk, 'Entrada', () => _movimento(true)),
                    if (!fechado) _botaoRedondo(Icons.remove, tintVermelho, vermelho, 'Saída', () => _movimento(false)),
                    if (!fechado)
                      _botaoRedondo(Icons.edit_outlined, const Color(0xFF26292E), Colors.white, 'Valor inicial', () => _valorInicial(inicial)),
                  ]),
                ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  decoration: BoxDecoration(
                    color: superficie,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                    boxShadow: [BoxShadow(color: azulMarinho.withAlpha(20), blurRadius: 16, offset: const Offset(0, -4))],
                  ),
                  child: Column(children: [
                    _linha('Data', fmtData(_dia)),
                    _linha('Valor inicial', brl(inicial)),
                    Row(children: [
                      Expanded(child: Text('Saldo', style: TextStyle(color: textoSuave))),
                      Text(brl(saldo), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: corSaldo(saldo))),
                    ]),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => showModalBottomSheet(
                          context: context,
                          showDragHandle: true,
                          builder: (c) => SafeArea(
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              const ListTile(title: Text('Saldo por forma de pagamento', style: TextStyle(fontWeight: FontWeight.w700))),
                              for (final e in porForma.entries) ListTile(title: Text(e.key), trailing: Text(brl(e.value), style: TextStyle(fontWeight: FontWeight.w800, color: corSaldo(e.value)))),
                              if (porForma.isEmpty) const ListTile(title: Text('Sem movimentos.')),
                            ]),
                          ),
                        ),
                        child: const Text('Detalhes →'),
                      ),
                    ),
                  ]),
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _linha(String a, String b) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(color: textoSuave))),
          Text(b, style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );
}

/// Resumo do dia no caixa: recebido, saídas, pendentes (a receber com vencimento no dia) e cancelados.
class _ResumoCaixa extends StatelessWidget {
  final DateTime dia;
  final double entradas, saidas, cancelados;
  const _ResumoCaixa({required this.dia, required this.entradas, required this.saidas, required this.cancelados});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('lancamentos')
          .where('vencimento', isGreaterThanOrEqualTo: Timestamp.fromDate(dia))
          .where('vencimento', isLessThan: Timestamp.fromDate(dia.add(const Duration(days: 1))))
          .snapshots(),
      builder: (c, s) {
        final pend = (s.data?.docs ?? <Doc>[])
            .where((d) => d.data()['status'] == 'aberto' && d.data()['tipo'] == 'receber')
            .fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        Widget bloco(String t, double v, Color cor) => Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                decoration: BoxDecoration(color: cor.withAlpha(22), borderRadius: BorderRadius.circular(10)),
                child: Column(children: [
                  Text(t, style: TextStyle(color: textoSuave, fontSize: 12)),
                  FittedBox(child: Text(brl(v), style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 15))),
                ]),
              ),
            );
        return Padding(
          padding: const EdgeInsets.fromLTRB(9, 4, 9, 4),
          child: Row(children: [
            bloco('Entradas', entradas, corEntrada),
            bloco('Saídas', saidas, corSaida),
            bloco('Pendente', pend, laranja),
            bloco('Cancelado', cancelados, textoSuave),
          ]),
        );
      },
    );
  }
}

/// Seletor de dia com setas (‹ hoje ›).
class SeletorDia extends StatelessWidget {
  final DateTime dia;
  final ValueChanged<DateTime> onChanged;
  const SeletorDia({super.key, required this.dia, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final hoje = mesmoDia(dia, DateTime.now());
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      IconButton(icon: const Icon(Icons.chevron_left, color: azulAcao), onPressed: () => onChanged(dia.subtract(const Duration(days: 1)))),
      TextButton(
        onPressed: () async {
          final d = await escolherData(context, dia);
          if (d != null) onChanged(inicioDia(d));
        },
        child: Text(hoje ? 'Hoje, ${fmtData(dia)}' : fmtData(dia), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ),
      IconButton(icon: const Icon(Icons.chevron_right, color: azulAcao), onPressed: () => onChanged(dia.add(const Duration(days: 1)))),
    ]);
  }
}

/// Venda de consumíveis no caixa (cervejas, refrigerantes, salgadinhos...).
/// Os produtos são os itens do Estoque com "preço de venda". A venda entra no caixa,
/// no fluxo de caixa e no faturamento, e dá baixa no estoque.
class VendaConsumiveisPage extends StatefulWidget {
  const VendaConsumiveisPage({super.key});
  @override
  State<VendaConsumiveisPage> createState() => _VendaConsumiveisPageState();
}

class _VendaConsumiveisPageState extends State<VendaConsumiveisPage> {
  final Map<String, int> _qtd = {};
  final _cliente = TextEditingController();
  String _forma = 'Dinheiro';
  bool _salvando = false;

  Future<void> _registrar(List<Doc> itens) async {
    final vendidos = itens.where((d) => (_qtd[d.id] ?? 0) > 0).toList();
    if (vendidos.isEmpty) return aviso(context, 'Escolha pelo menos um produto.');
    setState(() => _salvando = true);
    try {
      final agora = Timestamp.now();
      final total = vendidos.fold<double>(0, (a, d) => a + _qtd[d.id]! * toDouble(d.data()['precoVenda']));
      final descricao = vendidos.map((d) => '${_qtd[d.id]}x ${d.data()['nome']}').join(', ');
      final batch = db.batch();
      final lanc = col('lancamentos').doc();
      batch.set(lanc, {
        'tipo': 'receber',
        'descricao': 'Venda: $descricao',
        'categoria': 'Venda de produtos',
        'cliente': _cliente.text.trim(),
        'valor': total,
        'vencimento': agora,
        'status': 'pago',
        'dataPagamento': agora,
        'formaPagamento': _forma,
        'origem': 'venda',
        'subtotal': total,
        'criadoPor': str(auth.currentUser?.email),
        'itens': [
          for (final d in vendidos)
            {
              'tipo': 'produto',
              'itemId': d.id,
              'nome': d.data()['nome'],
              'qtd': _qtd[d.id],
              'valorUnit': toDouble(d.data()['precoVenda']),
              'desconto': 0.0,
              'total': _qtd[d.id]! * toDouble(d.data()['precoVenda']),
            },
        ],
        'criadoEm': FieldValue.serverTimestamp(),
      });
      for (final d in vendidos) {
        batch.update(d.reference, {'quantidade': FieldValue.increment(-_qtd[d.id]!)});
        batch.set(col('estoque_movs').doc(), {
          'itemId': d.id,
          'itemNome': d.data()['nome'],
          'tipo': 'saida',
          'origem': 'venda',
          'qtd': _qtd[d.id],
          'data': agora,
          'lancamentoId': lanc.id,
          'usuario': str(auth.currentUser?.email),
          'obs': 'Venda no caixa${_cliente.text.trim().isEmpty ? '' : ' — ${_cliente.text.trim()}'}',
        });
      }
      await batch.commit();
      if (!mounted) return;
      aviso(context, 'Venda de ${brl(total)} registrada no caixa.');
      // No computador esta tela é a própria seção do menu (não há para onde voltar): só limpa a venda.
      if (Navigator.of(context).canPop()) {
        Navigator.pop(context);
      } else {
        setState(() {
          _qtd.clear();
          _cliente.clear();
        });
      }
    } catch (e) {
      if (mounted) aviso(context, 'Erro ao registrar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Venda de consumíveis')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('estoque_itens').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final itens = s.data!.docs.where((d) => toDouble(d.data()['precoVenda']) > 0).toList();
          if (itens.isEmpty) {
            return const Vazio(
              'Cadastre os produtos de venda em Estoque (cerveja, refrigerante, salgadinho...) e preencha o "preço de venda".',
              icone: Icons.local_bar_outlined,
            );
          }
          final total = itens.fold<double>(0, (a, d) => a + (_qtd[d.id] ?? 0) * toDouble(d.data()['precoVenda']));
          return Column(children: [
            Expanded(
              child: ListView(children: [
                for (final d in itens)
                  Builder(builder: (context) {
                    final n = _qtd[d.id] ?? 0;
                    final saldo = toDouble(d.data()['quantidade']);
                    return ListTile(
                      title: Text(str(d.data()['nome']), style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${brl(toDouble(d.data()['precoVenda']))} • estoque ${fmtNum(saldo)}',
                          style: TextStyle(color: saldo <= 0 ? vermelho : null)),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: 'Menos 1 ${str(d.data()['nome'])}',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: n == 0 ? null : () => setState(() => _qtd[d.id] = n - 1),
                        ),
                        SizedBox(width: 26, child: Text('$n', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                        IconButton(
                          tooltip: 'Mais 1 ${str(d.data()['nome'])}',
                          icon: const Icon(Icons.add_circle, color: verdeOk),
                          onPressed: () => setState(() => _qtd[d.id] = n + 1),
                        ),
                      ]),
                    );
                  }),
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(children: [
                  TextField(controller: _cliente, decoration: rotulo('Cliente (opcional)')),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(child: Text('Pagamento', style: TextStyle(color: textoSuave))),
                    DropdownButton<String>(
                      value: _forma,
                      underline: const SizedBox(),
                      items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
                      onChanged: (v) => setState(() => _forma = v ?? _forma),
                    ),
                  ]),
                  Row(children: [
                    Expanded(child: Text('Total', style: TextStyle(fontSize: 18, color: textoSuave))),
                    Text(brl(total), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                  ]),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: (_salvando || total <= 0) ? null : () => _registrar(itens),
                      icon: const Icon(Icons.point_of_sale),
                      label: const Text('Registrar venda no caixa'),
                    ),
                  ),
                ]),
              ),
            ),
          ]);
        },
      ),
    );
  }
}
