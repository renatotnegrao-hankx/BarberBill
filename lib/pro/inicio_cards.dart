import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Caixa de hoje no Início: o que entrou, o que saiu e o saldo do dia.
class CaixaHojeCard extends StatelessWidget {
  final VoidCallback onTap;
  const CaixaHojeCard({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('lancamentos').where('dataPagamento', isGreaterThanOrEqualTo: Timestamp.fromDate(inicioDia(DateTime.now()))).snapshots(),
      builder: (c, s) {
        final amanha = inicioDia(DateTime.now()).add(const Duration(days: 1));
        var entradas = 0.0, saidas = 0.0;
        for (final d in s.data?.docs ?? <Doc>[]) {
          final m = d.data();
          final quando = toDate(m['dataPagamento']);
          if (m['status'] != 'pago' || quando == null || !quando.isBefore(amanha)) continue;
          if (m['tipo'] == 'receber') {
            entradas += toDouble(m['valor']);
          } else {
            saidas += toDouble(m['valor']);
          }
        }
        return _Cartao(
          icone: Icons.attach_money,
          cor: verdeOk,
          titulo: 'Caixa de hoje: ${brl(entradas - saidas)}',
          texto: 'Entradas ${brl(entradas)} • Saídas ${brl(saidas)}',
          onTap: onTap,
        );
      },
    );
  }
}

/// Aviso de contas em aberto (a pagar ou a receber) vencidas ou que vencem em até 7 dias.
class ContasVencendoCard extends StatelessWidget {
  final bool receber;
  final VoidCallback onTap;
  const ContasVencendoCard({super.key, required this.receber, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('lancamentos').where('status', isEqualTo: 'aberto').snapshots(),
      builder: (c, s) {
        final hoje = inicioDia(DateTime.now());
        final limite = hoje.add(const Duration(days: 8));
        var total = 0.0, qtd = 0, vencidas = 0;
        for (final d in s.data?.docs ?? <Doc>[]) {
          final m = d.data();
          final venc = toDate(m['vencimento']);
          if (m['tipo'] != (receber ? 'receber' : 'pagar') || venc == null || !venc.isBefore(limite)) continue;
          qtd++;
          total += toDouble(m['valor']);
          if (venc.isBefore(hoje)) vencidas++;
        }
        final nome = receber ? 'a receber' : 'a pagar';
        return _Cartao(
          icone: receber ? Icons.call_received : Icons.call_made,
          cor: vencidas > 0 ? vermelho : (receber ? azulAcao : laranja),
          titulo: qtd == 0 ? 'Nada $nome nos próximos 7 dias' : '${brl(total)} $nome',
          texto: qtd == 0 ? 'Tudo em dia' : '$qtd conta(s) em até 7 dias${vencidas > 0 ? ' • $vencidas vencida(s)' : ''}',
          onTap: onTap,
        );
      },
    );
  }
}

class _Cartao extends StatelessWidget {
  final IconData icone;
  final Color cor;
  final String titulo;
  final String texto;
  final VoidCallback onTap;
  const _Cartao({required this.icone, required this.cor, required this.titulo, required this.texto, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Material(
          color: superficie,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: linhaCor)),
          child: ListTile(
            onTap: onTap,
            leading: CircleAvatar(backgroundColor: cor, child: Icon(icone, color: Colors.white)),
            title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(texto),
            trailing: const Icon(Icons.chevron_right),
          ),
        ),
      );
}
