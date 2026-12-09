import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Situação de um lançamento financeiro para exibição.
(String, Color) situacaoLancamento(Map<String, dynamic> m) {
  if (m['status'] == 'cancelado') return ('Cancelado', textoSuave);
  if (m['estornado'] == true) return ('Estornado', vermelho);
  if (m['origem'] == 'estorno') return ('Estorno', vermelho);
  final receber = m['tipo'] == 'receber';
  if (m['status'] == 'pago') return (receber ? 'Recebido' : 'Pago', verdeOk);
  final venc = toDate(m['vencimento']);
  if (venc != null && venc.isBefore(inicioDia(DateTime.now()))) return ('Atrasado', vermelho);
  return ('Pendente', laranja);
}

Widget seloSituacao(Map<String, dynamic> m) {
  final (t, cor) = situacaoLancamento(m);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: cor.withAlpha(28), borderRadius: BorderRadius.circular(20), border: Border.all(color: cor)),
    child: Text(t, style: TextStyle(color: cor, fontWeight: FontWeight.w700, fontSize: 11)),
  );
}

/// Linha resumida de um lançamento (caixa e financeiro).
class LinhaLancamento extends StatelessWidget {
  final Doc doc;
  final bool mostrarData;
  const LinhaLancamento({super.key, required this.doc, this.mostrarData = false});

  @override
  Widget build(BuildContext context) {
    final m = doc.data();
    final entrada = m['tipo'] == 'receber';
    final quando = toDate(m['dataPagamento']) ?? toDate(m['vencimento']);
    final itens = ((m['itens'] as List?) ?? []).whereType<Map>().toList();
    final servicos = itens.where((i) => i['tipo'] != 'produto').map((i) => str(i['nome'])).toList();
    final produtos = itens.where((i) => i['tipo'] == 'produto').map((i) => '${fmtNum(toDouble(i['qtd']))}× ${str(i['nome'])}').toList();
    final cancelado = m['status'] == 'cancelado';
    return LinhaBorda(
      cor: cancelado ? textoSuave : (entrada ? corEntrada : corSaida),
      titulo: str(m['descricao']),
      subtitulo: [
        [
          if (quando != null) mostrarData ? fmtDataHora(quando) : fmtHora(quando),
          if (str(m['profissionalNome']).isNotEmpty) str(m['profissionalNome']),
          if (str(m['formaPagamento']).isNotEmpty) str(m['formaPagamento']),
        ].join(' • '),
        if (servicos.isNotEmpty) 'Serviços: ${servicos.join(', ')}',
        if (produtos.isNotEmpty) 'Produtos: ${produtos.join(', ')}',
      ].join('\n'),
      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('${entrada ? '+' : '−'} ${brl(toDouble(m['valor']))}',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: cancelado ? textoSuave : (entrada ? corEntrada : corSaida),
              decoration: cancelado ? TextDecoration.lineThrough : null,
            )),
        const SizedBox(height: 3),
        seloSituacao(m),
      ]),
      onTap: () => detalheLancamento(context, doc),
    );
  }
}

/// Todos os detalhes de uma movimentação: cliente, barbeiro, Comanda, itens, descontos, forma e situação.
Future<void> detalheLancamento(BuildContext context, Doc doc, {List<Widget> acoes = const []}) {
  final m = doc.data();
  final itens = ((m['itens'] as List?) ?? []).whereType<Map>().toList();
  final entrada = m['tipo'] == 'receber';
  Widget linha(String a, String b) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(a, style: TextStyle(color: textoSuave))),
          Expanded(child: Text(b, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );
  final venc = toDate(m['vencimento']);
  final pago = toDate(m['dataPagamento']);
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(18, 0, 18, 18), children: [
          Row(children: [
            Expanded(child: Text(str(m['descricao']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            seloSituacao(m),
          ]),
          const SizedBox(height: 8),
          linha('Tipo', entrada ? 'Entrada (a receber)' : 'Saída (a pagar)'),
          if (str(m['categoria']).isNotEmpty) linha('Categoria', str(m['categoria'])),
          if (m['osNumero'] != null) linha('Comanda', 'nº ${m['osNumero']}'),
          if (str(m['cliente']).isNotEmpty) linha('Cliente', str(m['cliente'])),
          if (str(m['fornecedor']).isNotEmpty) linha('Fornecedor', str(m['fornecedor'])),
          if (str(m['profissionalNome']).isNotEmpty) linha('Barbeiro', str(m['profissionalNome'])),
          if (venc != null) linha('Vencimento', fmtData(venc)),
          if (pago != null && m['status'] == 'pago') linha(entrada ? 'Recebido em' : 'Pago em', fmtDataHora(pago)),
          if (str(m['formaPagamento']).isNotEmpty) linha('Forma', str(m['formaPagamento'])),
          if (str(m['criadoPor']).isNotEmpty) linha('Lançado por', str(m['criadoPor'])),
          if (str(m['motivo']).isNotEmpty) linha('Motivo', str(m['motivo'])),
          if (itens.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Itens', style: TextStyle(fontWeight: FontWeight.w800)),
            const Divider(),
            for (final i in itens)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${str(i['nome'])}${i['tipo'] == 'produto' ? ' (produto)' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        [
                          '${fmtNum(toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd']))} × ${brl(toDouble(i['valorUnit'] ?? i['preco'] ?? i['valor']))}',
                          if (toDouble(i['desconto']) > 0) 'desconto ${brl(toDouble(i['desconto']))}',
                          if (str(i['profissionalNome']).isNotEmpty) str(i['profissionalNome']),
                        ].join(' • '),
                        style: TextStyle(color: textoSuave, fontSize: 13),
                      ),
                    ]),
                  ),
                  Text(brl(toDouble(i['total'] ?? (toDouble(i['qtd'] ?? 1) * toDouble(i['valorUnit'] ?? i['preco'] ?? i['valor']))))),
                ]),
              ),
            const Divider(),
            if (m['subtotal'] != null) linha('Subtotal', brl(toDouble(m['subtotal']))),
            if (toDouble(m['desconto']) > 0) linha('Descontos', '− ${brl(toDouble(m['desconto']))}'),
          ],
          Row(children: [
            Expanded(child: Text('Valor total', style: TextStyle(color: textoSuave, fontSize: 16))),
            Text(brl(toDouble(m['valor'])), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          ]),
          if (acoes.isNotEmpty) ...[const SizedBox(height: 8), ...acoes],
        ]),
      ),
    ),
  );
}
