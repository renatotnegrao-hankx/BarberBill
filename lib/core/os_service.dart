import 'package:cloud_firestore/cloud_firestore.dart';

import 'util.dart';

/// Regras das Ordens de Serviço (O.S.).
///
/// Uma O.S. aberta recebe serviços e produtos ("Lançar consumo"). Ao fechar, numa única transação:
/// - a O.S. passa para "fechada" (uma O.S. fechada nunca é fechada de novo);
/// - entra UMA movimentação no caixa (lançamento "os_<id>", ligado à O.S.);
/// - sai do estoque cada produto vendido e cada material ligado ao serviço (movimentos "os_<id>_...");
/// - gera a comissão de cada barbeiro (comissões "os_<id>_...").
/// Os IDs fixos impedem lançamentos em dobro mesmo se o botão for tocado duas vezes.
class OsService {
  /// Quantidade de um item (mínimo 1).
  static double qtdItem(Map i) => toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd']);

  /// Valor bruto de um item (quantidade × preço unitário).
  static double brutoItem(Map i) => r2(toDouble(i['valor']) * qtdItem(i));

  /// Desconto do item, limitado ao valor bruto.
  static double descontoItem(Map i) {
    final d = toDouble(i['desconto']);
    if (d <= 0) return 0;
    return d > brutoItem(i) ? brutoItem(i) : r2(d);
  }

  /// Valor final de um item (bruto − desconto).
  static double totalItem(Map i) => r2(brutoItem(i) - descontoItem(i));

  static List<Map<String, dynamic>> itensDe(Map<String, dynamic> c) {
    final l = ((c['itens'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    for (var i = 0; i < l.length; i++) {
      l[i]['k'] ??= 'i$i'; // O.S. antigas não tinham chave por item
    }
    return l;
  }

  static double subtotal(Map<String, dynamic> c) => r2(itensDe(c).fold<double>(0, (a, i) => a + brutoItem(i)));
  static double desconto(Map<String, dynamic> c) => r2(itensDe(c).fold<double>(0, (a, i) => a + descontoItem(i)));
  static double total(Map<String, dynamic> c) => r2(subtotal(c) - desconto(c));

  static String usuarioAtual() => str(auth.currentUser?.email).isNotEmpty ? auth.currentUser!.email! : str(auth.currentUser?.uid);

  /// Inclui ou altera um item da O.S. (só enquanto estiver aberta).
  static Future<void> salvarItem(String comandaId, Map<String, dynamic> item) async {
    final ref = col('comandas').doc(comandaId);
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null) throw Exception('O.S. não encontrada.');
      if (c['status'] != 'aberta') throw Exception('Esta O.S. já foi fechada e não pode ser alterada.');
      final itens = itensDe(c);
      item['k'] ??= DateTime.now().microsecondsSinceEpoch;
      final pos = itens.indexWhere((i) => i['k'] == item['k']);
      if (pos >= 0) {
        itens[pos] = item;
      } else {
        itens.add(item);
      }
      t.update(ref, {'itens': itens, 'subtotal': subtotal({'itens': itens}), 'total': total({'itens': itens})});
    });
  }

  /// Remove um item da O.S. aberta.
  static Future<void> removerItem(String comandaId, dynamic k) async {
    final ref = col('comandas').doc(comandaId);
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null || c['status'] != 'aberta') throw Exception('Esta O.S. já foi fechada e não pode ser alterada.');
      final itens = itensDe(c)..removeWhere((i) => i['k'] == k);
      t.update(ref, {'itens': itens, 'subtotal': subtotal({'itens': itens}), 'total': total({'itens': itens})});
    });
  }

  /// Fecha a O.S.: caixa, estoque e comissões numa única transação. Devolve o total.
  static Future<double> fechar(String comandaId, {required String formaPagamento}) async {
    // Catálogo (fora da transação): % de comissão dos barbeiros e materiais de cada serviço.
    final profs = {for (final d in (await col('profissionais').get()).docs) d.id: d.data()};
    final servs = {for (final d in (await col('servicos').get()).docs) d.id: d.data()};
    final ref = col('comandas').doc(comandaId);
    final usuario = usuarioAtual();
    return db.runTransaction<double>((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null) throw Exception('O.S. não encontrada.');
      if (c['status'] != 'aberta') throw Exception('Esta O.S. já foi fechada (lançada no caixa em ${fmtDataHora(toDate(c['fechadaEm']) ?? DateTime.now())}).');
      final itens = itensDe(c);
      if (itens.isEmpty) throw Exception('Lance pelo menos um serviço ou produto.');
      final lancRef = col('lancamentos').doc('os_$comandaId');
      final jaLancado = await t.get(lancRef);
      if (jaLancado.exists) throw Exception('Esta O.S. já está no caixa.');

      final sub = subtotal(c), desc = desconto(c), tot = total(c);
      final agora = Timestamp.now();
      final numero = c['numero'];
      final cliente = str(c['clienteNome']);
      final temServico = itens.any((i) => i['tipo'] == 'servico');
      final temProduto = itens.any((i) => i['tipo'] == 'produto');

      t.set(lancRef, {
        'tipo': 'receber',
        'descricao': 'O.S. nº $numero — $cliente',
        'categoria': temServico ? 'Serviços' : (temProduto ? 'Venda de produtos' : 'Outras receitas'),
        'cliente': cliente,
        'clienteUid': c['clienteUid'],
        'profissionalId': str(c['profissionalId']),
        'profissionalNome': str(c['profissionalNome']),
        'osNumero': numero,
        'comandaId': comandaId,
        'itens': [
          for (final i in itens)
            {
              'tipo': str(i['tipo']),
              'nome': str(i['nome']),
              'qtd': qtdItem(i),
              'valorUnit': toDouble(i['valor']),
              'desconto': descontoItem(i),
              'total': totalItem(i),
              'profissionalNome': str(i['profissionalNome']),
            },
        ],
        'subtotal': sub,
        'desconto': desc,
        'valor': tot,
        'vencimento': agora,
        'status': 'pago',
        'dataPagamento': agora,
        'formaPagamento': formaPagamento,
        'origem': 'comanda',
        'refId': comandaId,
        'criadoPor': usuario,
        'criadoEm': FieldValue.serverTimestamp(),
      });

      // Junta as saídas de estoque por item (um movimento por produto/material).
      final saidas = <String, (String nome, double qtd, String origem)>{};
      for (final i in itens) {
        final tipo = str(i['tipo']);
        final q = qtdItem(i);
        final profId = str(i['profissionalId']);
        final valor = totalItem(i);
        if ((tipo == 'servico' || tipo == 'gorjeta') && profId.isNotEmpty && valor > 0) {
          final pct = tipo == 'gorjeta' ? 100.0 : toDouble(profs[profId]?['comissaoPct']);
          if (pct > 0) {
            t.set(col('comissoes').doc('os_${comandaId}_${i['k']}'), {
              'profissionalId': profId,
              'profissionalNome': str(i['profissionalNome']),
              'descricao': '${str(i['nome'])} — $cliente (O.S. $numero)',
              'valorBase': valor,
              'pct': pct,
              'valor': r2(valor * pct / 100),
              'data': agora,
              'comandaId': comandaId,
              'osNumero': numero,
              'fechamentoId': null,
            });
          }
        }
        if (tipo == 'servico') {
          for (final cons in ((servs[str(i['servicoId'])]?['consumos'] as List?) ?? const []).whereType<Map>()) {
            final id = str(cons['itemId']);
            final qc = toDouble(cons['qtd']) * q;
            if (id.isEmpty || qc <= 0) continue;
            final a = saidas[id];
            saidas[id] = (str(cons['nome']), (a?.$2 ?? 0) + qc, 'consumo');
          }
        }
        if (tipo == 'produto' && str(i['estoqueItemId']).isNotEmpty) {
          final id = str(i['estoqueItemId']);
          final a = saidas[id];
          saidas[id] = (str(i['nome']), (a?.$2 ?? 0) + q, a?.$3 ?? 'venda');
        }
      }
      for (final e in saidas.entries) {
        t.update(col('estoque_itens').doc(e.key), {'quantidade': FieldValue.increment(-e.value.$2), 'atualizadoEm': agora});
        t.set(col('estoque_movs').doc('os_${comandaId}_${e.key}'), {
          'itemId': e.key,
          'itemNome': e.value.$1,
          'tipo': 'saida',
          'origem': e.value.$3,
          'qtd': e.value.$2,
          'data': agora,
          'comandaId': comandaId,
          'osNumero': numero,
          'usuario': usuario,
          'obs': e.value.$3 == 'consumo' ? 'Material usado no serviço (O.S. $numero)' : 'Venda na O.S. $numero',
        });
      }

      t.update(ref, {
        'status': 'fechada',
        'subtotal': sub,
        'desconto': desc,
        'total': tot,
        'formaPagamento': formaPagamento,
        'fechadaEm': agora,
        'fechadaPor': usuario,
        'lancamentoId': lancRef.id,
      });
      final agId = str(c['agendamentoId']);
      if (agId.isNotEmpty) {
        t.update(col('agendamentos').doc(agId), {'status': 'concluido', 'valor': tot, 'formaPagamento': formaPagamento});
      }
      return tot;
    });
  }

  /// Estorna uma O.S. fechada: gera um lançamento de ajuste (saída) no caixa, devolve os itens ao estoque
  /// e cria comissões negativas. O lançamento original continua no histórico, marcado como estornado.
  static Future<void> estornar(String comandaId, {required String motivo}) async {
    final ref = col('comandas').doc(comandaId);
    final usuario = usuarioAtual();
    final movs = (await col('estoque_movs').where('comandaId', isEqualTo: comandaId).get()).docs;
    final coms = (await col('comissoes').where('comandaId', isEqualTo: comandaId).get()).docs;
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null) throw Exception('O.S. não encontrada.');
      if (c['status'] != 'fechada') throw Exception('Só dá para estornar uma O.S. fechada.');
      final lancRef = col('lancamentos').doc(str(c['lancamentoId']).isEmpty ? 'os_$comandaId' : str(c['lancamentoId']));
      final ajusteRef = col('lancamentos').doc('estorno_os_$comandaId');
      if ((await t.get(ajusteRef)).exists) throw Exception('Esta O.S. já foi estornada.');
      final agora = Timestamp.now();
      final tot = toDouble(c['total']);
      t.set(ajusteRef, {
        'tipo': 'pagar',
        'descricao': 'Estorno da O.S. nº ${c['numero']} — ${str(c['clienteNome'])}',
        'categoria': 'Estornos',
        'cliente': str(c['clienteNome']),
        'osNumero': c['numero'],
        'comandaId': comandaId,
        'refLancamentoId': lancRef.id,
        'motivo': motivo,
        'valor': tot,
        'vencimento': agora,
        'status': 'pago',
        'dataPagamento': agora,
        'formaPagamento': str(c['formaPagamento']),
        'origem': 'estorno',
        'refId': comandaId,
        'criadoPor': usuario,
        'criadoEm': FieldValue.serverTimestamp(),
      });
      t.update(lancRef, {'estornado': true, 'estornoId': ajusteRef.id});
      for (final m in movs.where((m) => m.data()['tipo'] == 'saida')) {
        final q = toDouble(m.data()['qtd']);
        t.update(col('estoque_itens').doc(str(m.data()['itemId'])), {'quantidade': FieldValue.increment(q), 'atualizadoEm': agora});
        t.set(col('estoque_movs').doc('estorno_${m.id}'), {
          'itemId': m.data()['itemId'],
          'itemNome': m.data()['itemNome'],
          'tipo': 'entrada',
          'origem': 'estorno',
          'qtd': q,
          'data': agora,
          'comandaId': comandaId,
          'osNumero': c['numero'],
          'usuario': usuario,
          'obs': 'Devolução por estorno da O.S. ${c['numero']}',
        });
      }
      for (final cm in coms.where((x) => toDouble(x.data()['valor']) > 0)) {
        t.set(col('comissoes').doc('estorno_${cm.id}'), {
          ...cm.data(),
          'descricao': 'Estorno: ${str(cm.data()['descricao'])}',
          'valorBase': -toDouble(cm.data()['valorBase']),
          'valor': -toDouble(cm.data()['valor']),
          'data': agora,
          'fechamentoId': null,
          'estornoDe': cm.id,
        });
      }
      t.update(ref, {'status': 'estornada', 'estornadaEm': agora, 'estornadaPor': usuario, 'motivoEstorno': motivo});
    });
  }
}

double r2(double v) => (v * 100).roundToDouble() / 100;
