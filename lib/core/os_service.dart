import 'package:cloud_firestore/cloud_firestore.dart';

import 'pacotes_service.dart';
import 'util.dart';

/// Regras das Ordens de Serviço (Comanda).
///
/// Uma comanda aberta recebe serviços e produtos ("Lançar consumo"). Ao fechar, numa única transação:
/// - a comanda passa para "fechada" (uma comanda fechada nunca é fechada de novo);
/// - entra UMA movimentação no caixa (lançamento "os_<id>", ligado à comanda);
/// - sai do estoque cada produto vendido e cada material ligado ao serviço (movimentos "os_<id>_...");
/// - gera a comissão de cada barbeiro (comissões "os_<id>_...");
/// - pacotes: cria os créditos do pacote vendido e consome os créditos usados (veja pacotes_service.dart).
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
      l[i]['k'] ??= 'i$i'; // Comandas antigas não tinham chave por item
    }
    return l;
  }

  /// Item pago com crédito de pacote (cobrado R$ 0 na comanda).
  static bool usaCredito(Map i) => str(i['pacoteVendaId']).isNotEmpty;

  /// Base da comissão: o valor do item ou, se pago com crédito, o valor proporcional do crédito.
  static double baseComissao(Map i) => usaCredito(i) ? r2(toDouble(i['valorCredito']) * qtdItem(i)) : totalItem(i);

  static double subtotal(Map<String, dynamic> c) => r2(itensDe(c).fold<double>(0, (a, i) => a + brutoItem(i)));
  static double desconto(Map<String, dynamic> c) => r2(itensDe(c).fold<double>(0, (a, i) => a + descontoItem(i)));
  static double total(Map<String, dynamic> c) => r2(subtotal(c) - desconto(c));

  static String usuarioAtual() => str(auth.currentUser?.email).isNotEmpty ? auth.currentUser!.email! : str(auth.currentUser?.uid);

  /// Inclui ou altera um item da comanda (só enquanto estiver aberta).
  static Future<void> salvarItem(String comandaId, Map<String, dynamic> item) async {
    final ref = col('comandas').doc(comandaId);
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null) throw Exception('Comanda não encontrada.');
      if (c['status'] != 'aberta') throw Exception('Esta comanda já foi fechada e não pode ser alterada.');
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

  /// Remove um item da comanda aberta.
  static Future<void> removerItem(String comandaId, dynamic k) async {
    final ref = col('comandas').doc(comandaId);
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null || c['status'] != 'aberta') throw Exception('Esta comanda já foi fechada e não pode ser alterada.');
      final itens = itensDe(c)..removeWhere((i) => i['k'] == k);
      t.update(ref, {'itens': itens, 'subtotal': subtotal({'itens': itens}), 'total': total({'itens': itens})});
    });
  }

  /// Antes de cobrar: os serviços da comanda que o cliente tem em crédito de pacote (ligado pelo e-mail do cadastro,
  /// pelo login do app ou pelo cadastro na barbearia) passam a usar o crédito e não são cobrados.
  /// Só o que passar do saldo continua cobrado. Devolve o que foi coberto ("Barba — Pacote X").
  static Future<List<String>> aplicarCreditos(String comandaId) async {
    final ref = col('comandas').doc(comandaId);
    final c = (await ref.get()).data();
    if (c == null || c['status'] != 'aberta') return [];
    final semCliente = str(c['clienteUid']).isEmpty && str(c['clienteEmail']).isEmpty && (str(c['clienteNome']).isEmpty || c['clienteNome'] == 'Sem cadastro');
    if (semCliente) return [];
    final itens = itensDe(c);
    final lancados = <String, int>{};
    for (final i in itens.where(usaCredito)) {
      final k = '${i['pacoteVendaId']}|${i['servicoId']}';
      lancados[k] = (lancados[k] ?? 0) + qtdItem(i).round();
    }
    final novos = <Map<String, dynamic>>[];
    final msgs = <String>[];
    for (final i in itens) {
      if (i['tipo'] != 'servico' || usaCredito(i)) {
        novos.add(i);
        continue;
      }
      final nome = str(i['servicoNome']).isEmpty ? str(i['nome']) : str(i['servicoNome']);
      final q = qtdItem(i).round() < 1 ? 1 : qtdItem(i).round();
      var cobertos = 0;
      for (var n = 0; n < q; n++) {
        final cr = await PacotesService.creditoPara(
          clienteUid: str(c['clienteUid']),
          clienteEmail: str(c['clienteEmail']),
          clienteId: str(c['clienteId']),
          clienteNome: str(c['clienteNome']),
          servicoId: str(i['servicoId']),
          servicoNome: nome,
          jaLancados: lancados,
          excetoComanda: comandaId,
        );
        if (cr == null) break;
        final k = '${cr.$1.id}|${cr.$2['servicoId']}';
        lancados[k] = (lancados[k] ?? 0) + 1;
        novos.add({
          ...PacotesService.itemCredito(cr.$1, cr.$2, profissionalId: str(i['profissionalId']), profissionalNome: str(i['profissionalNome'])),
          'k': n == 0 ? i['k'] : '${i['k']}_c$n',
        });
        msgs.add('$nome — ${cr.$1.data()['pacoteNome']}');
        cobertos++;
      }
      if (cobertos < q) novos.add({...i, 'qtd': q - cobertos, if (cobertos > 0) 'k': '${i['k']}_r'});
    }
    if (msgs.isEmpty) return [];
    await db.runTransaction((t) async {
      final s2 = await t.get(ref);
      if (s2.data()?['status'] != 'aberta') throw Exception('Esta comanda já foi fechada.');
      t.update(ref, {'itens': novos, 'subtotal': subtotal({'itens': novos}), 'total': total({'itens': novos})});
    });
    return msgs;
  }

  /// Devolve ao preço normal os serviços marcados com crédito (usado ao trocar o cliente da comanda).
  static Future<void> retirarCreditos(String comandaId) async {
    final ref = col('comandas').doc(comandaId);
    final servs = {for (final d in (await col('servicos').get()).docs) d.id: d.data()};
    await db.runTransaction((t) async {
      final c = (await t.get(ref)).data();
      if (c == null || c['status'] != 'aberta') return;
      final itens = itensDe(c);
      if (!itens.any(usaCredito)) return;
      final novos = [
        for (final i in itens)
          if (!usaCredito(i))
            i
          else
            {
              'tipo': 'servico',
              'nome': str(i['servicoNome']),
              'servicoId': str(i['servicoId']),
              'valor': servs[str(i['servicoId'])] != null ? toDouble(servs[str(i['servicoId'])]!['preco']) : toDouble(i['valorCredito']),
              'qtd': qtdItem(i),
              'desconto': 0.0,
              'profissionalId': str(i['profissionalId']),
              'profissionalNome': str(i['profissionalNome']),
              'k': i['k'],
            },
      ];
      t.update(ref, {'itens': novos, 'subtotal': subtotal({'itens': novos}), 'total': total({'itens': novos})});
    });
  }

  /// Confere os créditos de pacote da comanda aberta ANTES de fechar. O que passar do saldo (ou de pacote vencido,
  /// esgotado ou cancelado) vira serviço cobrado pelo preço normal, para nunca usar mais créditos do que o cliente tem
  /// e nunca deixar de cobrar. Devolve as mensagens do que mudou (vazio = nada mudou).
  static Future<List<String>> conferirCreditos(String comandaId) async {
    final ref = col('comandas').doc(comandaId);
    final c = (await ref.get()).data();
    if (c == null || c['status'] != 'aberta') return [];
    final itens = itensDe(c);
    if (!itens.any(usaCredito)) return [];
    final vendas = <String, Map<String, dynamic>?>{};
    for (final id in itens.where(usaCredito).map((i) => str(i['pacoteVendaId'])).toSet()) {
      vendas[id] = (await PacotesService.vendas.doc(id).get()).data();
    }
    final servs = {for (final d in (await col('servicos').get()).docs) d.id: d.data()};
    final resta = <String, int>{};
    for (final e in vendas.entries) {
      final v = e.value;
      if (v == null || v['status'] != 'ativo' || PacotesService.vencido(v)) continue;
      for (final it in PacotesService.itensDe(v)) {
        final k = '${e.key}|${it['servicoId']}';
        resta[k] = (resta[k] ?? 0) + toInt(it['qtd']) - toInt(it['usados']);
      }
    }
    final msgs = <String>[];
    final novos = <Map<String, dynamic>>[];
    for (final i in itens) {
      if (!usaCredito(i)) {
        novos.add(i);
        continue;
      }
      final k = '${i['pacoteVendaId']}|${i['servicoId']}';
      final q = qtdItem(i).round();
      final usa = (resta[k] ?? 0).clamp(0, q);
      resta[k] = (resta[k] ?? 0) - usa;
      if (usa > 0) novos.add({...i, 'qtd': usa});
      final sobra = q - usa;
      if (sobra > 0) {
        final nome = str(i['servicoNome']).isEmpty ? str(i['nome']).replaceFirst('Crédito de pacote — ', '') : str(i['servicoNome']);
        final preco = servs[str(i['servicoId'])] != null ? toDouble(servs[str(i['servicoId'])]!['preco']) : toDouble(i['valorCredito']);
        novos.add({
          'tipo': 'servico',
          'nome': nome,
          'servicoId': str(i['servicoId']),
          'valor': preco,
          'qtd': sobra,
          'desconto': 0.0,
          'profissionalId': str(i['profissionalId']),
          'profissionalNome': str(i['profissionalNome']),
          'k': usa > 0 ? '${i['k']}c' : i['k'],
        });
        final v = vendas[str(i['pacoteVendaId'])];
        final motivo = v == null
            ? 'o pacote não existe mais'
            : v['status'] == 'esgotado'
                ? 'o pacote "${v['pacoteNome']}" já foi todo usado'
                : v['status'] != 'ativo'
                    ? 'o pacote "${v['pacoteNome']}" não está ativo'
                    : PacotesService.vencido(v)
                        ? 'o pacote "${v['pacoteNome']}" venceu'
                        : 'não há mais crédito de $nome no pacote "${v['pacoteNome']}"';
        msgs.add('$sobra× $nome passou a ser cobrado (${brl(r2(preco * sobra))}): $motivo.');
      }
    }
    if (msgs.isEmpty) return [];
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      if (s.data()?['status'] != 'aberta') throw Exception('Esta comanda já foi fechada.');
      t.update(ref, {'itens': novos, 'subtotal': subtotal({'itens': novos}), 'total': total({'itens': novos})});
    });
    return msgs;
  }

  /// % de comissão que vai valer para um item com crédito de pacote (null = barbeiro não encontrado).
  static double? pctPacote(Map<String, dynamic>? prof) {
    if (prof == null) return null;
    if (prof['comissaoPacoteValor'] != null) return toDouble(prof['comissaoPacoteValor']) > 0 ? 1 : 0;
    return prof['comissaoPacotePct'] != null ? toDouble(prof['comissaoPacotePct']) : toDouble(prof['comissaoPct']);
  }

  /// Fecha a comanda: caixa, estoque e comissões numa única transação. Devolve o total.
  static Future<double> fechar(String comandaId, {required String formaPagamento}) async {
    // Catálogo (fora da transação): % de comissão dos barbeiros e materiais de cada serviço.
    final profs = {for (final d in (await col('profissionais').get()).docs) d.id: d.data()};
    final servs = {for (final d in (await col('servicos').get()).docs) d.id: d.data()};
    final ref = col('comandas').doc(comandaId);
    final usuario = usuarioAtual();
    return db.runTransaction<double>((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null) throw Exception('Comanda não encontrada.');
      if (c['status'] != 'aberta') throw Exception('Esta comanda já foi fechada (lançada no caixa em ${fmtDataHora(toDate(c['fechadaEm']) ?? DateTime.now())}).');
      final itens = itensDe(c);
      if (itens.isEmpty) throw Exception('Lance pelo menos um serviço ou produto.');
      // Crédito de pacote sempre gera a comissão de quem fez o serviço: sem barbeiro no item, usa o da comanda.
      for (final i in itens.where((i) => i['tipo'] == 'servico' || i['tipo'] == 'gorjeta')) {
        // barbeiro gravado com id antigo/diferente: acha pelo nome para não perder a comissão
        final pid = str(i['profissionalId']);
        if (pid.isNotEmpty && !profs.containsKey(pid) && str(i['profissionalNome']).isNotEmpty) {
          final achado = profs.entries.where((e) => str(e.value['nome']).trim().toLowerCase() == str(i['profissionalNome']).trim().toLowerCase());
          if (achado.isNotEmpty) i['profissionalId'] = achado.first.key;
        }
      }
      for (final i in itens.where(usaCredito)) {
        if (str(i['profissionalId']).isEmpty && str(c['profissionalId']).isNotEmpty) {
          i['profissionalId'] = str(c['profissionalId']);
          i['profissionalNome'] = str(c['profissionalNome']);
        }
        if (str(i['profissionalId']).isEmpty) {
          throw Exception('Escolha o barbeiro que fez "${str(i['nome'])}" (toque no item) para gerar a comissão do pacote.');
        }
      }
      final lancRef = col('lancamentos').doc('os_$comandaId');
      final jaLancado = await t.get(lancRef);
      if (jaLancado.exists) throw Exception('Esta comanda já está no caixa.');

      // Pacotes: todas as leituras antes das gravações (regra das transações).
      final vendasUsadas = <String, Map<String, dynamic>>{};
      for (final id in itens.where(usaCredito).map((i) => str(i['pacoteVendaId'])).toSet()) {
        final v = await t.get(PacotesService.vendas.doc(id));
        if (!v.exists) throw Exception('Pacote do cliente não encontrado.');
        vendasUsadas[id] = v.data()!;
      }
      for (final i in itens.where(usaCredito)) {
        if ((await t.get(PacotesService.movs.doc('os_${comandaId}_${i['k']}'))).exists) {
          throw Exception('Este crédito de pacote já foi consumido.');
        }
      }
      for (final i in itens.where((i) => i['tipo'] == 'pacote')) {
        if ((await t.get(PacotesService.vendas.doc('os_${comandaId}_${i['k']}'))).exists) {
          throw Exception('Este pacote já foi vendido.');
        }
      }
      // Confere o saldo de cada serviço do pacote (nunca fica negativo).
      final usoPorVenda = <String, Map<String, int>>{};
      for (final i in itens.where(usaCredito)) {
        final m = usoPorVenda.putIfAbsent(str(i['pacoteVendaId']), () => {});
        m[str(i['servicoId'])] = (m[str(i['servicoId'])] ?? 0) + qtdItem(i).round();
      }
      for (final e in usoPorVenda.entries) {
        final v = vendasUsadas[e.key]!;
        if (v['status'] != 'ativo') throw Exception('O pacote "${v['pacoteNome']}" não está mais ativo.');
        if (PacotesService.vencido(v)) throw Exception('O pacote "${v['pacoteNome']}" venceu em ${fmtData(toDate(v['validadeAte'])!)}.');
        for (final u in e.value.entries) {
          final it = PacotesService.itensDe(v).where((x) => x['servicoId'] == u.key).toList();
          final resta = it.isEmpty ? 0 : toInt(it.first['qtd']) - toInt(it.first['usados']);
          if (u.value > resta) {
            throw Exception('Créditos insuficientes no pacote "${v['pacoteNome']}" para ${it.isEmpty ? 'este serviço' : it.first['nome']}: restam $resta. Toque em Fechar comanda de novo: o que passar será cobrado.');
          }
        }
      }

      final sub = subtotal(c), desc = desconto(c), tot = total(c);
      final agora = Timestamp.now();
      final numero = c['numero'];
      final cliente = str(c['clienteNome']);
      final temServico = itens.any((i) => i['tipo'] == 'servico' && !usaCredito(i));
      final temProduto = itens.any((i) => i['tipo'] == 'produto');
      final temPacote = itens.any((i) => i['tipo'] == 'pacote');
      final soCredito = itens.every(usaCredito);

      t.set(lancRef, {
        'tipo': 'receber',
        'descricao': 'Comanda nº $numero — $cliente',
        'categoria': temServico
            ? 'Serviços'
            : (temPacote ? 'Venda de pacotes' : (temProduto ? 'Venda de produtos' : (soCredito ? 'Serviços (crédito de pacote)' : 'Outras receitas'))),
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
              if (usaCredito(i)) 'pacote': str(i['pacoteNome']),
              if (usaCredito(i)) 'valorCredito': toDouble(i['valorCredito']),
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
        final credito = usaCredito(i);
        final base = baseComissao(i);
        if ((tipo == 'servico' || tipo == 'gorjeta') && profId.isNotEmpty && base > 0) {
          final pctPacote = profs[profId]?['comissaoPacotePct'];
          final fixoPacote = credito && profs[profId]?['comissaoPacoteValor'] != null ? toDouble(profs[profId]?['comissaoPacoteValor']) : null;
          // valor fixo por serviço de pacote (se configurado) vale no lugar do %; o % equivalente fica registrado
          final com = fixoPacote != null
              ? r2(fixoPacote * qtdItem(i))
              : r2(base * (tipo == 'gorjeta' ? 100.0 : (credito && pctPacote != null ? toDouble(pctPacote) : toDouble(profs[profId]?['comissaoPct']))) / 100);
          final pct = fixoPacote != null
              ? (base > 0 ? r2(com / base * 100) : 0.0)
              : (tipo == 'gorjeta' ? 100.0 : (credito && pctPacote != null ? toDouble(pctPacote) : toDouble(profs[profId]?['comissaoPct'])));
          final comId = 'os_${comandaId}_${i['k']}';
          // comissão de serviço de pacote: entra no fechamento consolidado do barbeiro (igual às demais)
          if (com > 0) {
            t.set(col('comissoes').doc(comId), {
              'profissionalId': profId,
              'profissionalNome': str(i['profissionalNome']),
              'descricao': '${str(i['nome'])} — $cliente (Comanda $numero)',
              'valorBase': base,
              'pct': pct,
              'valor': com,
              'origem': credito ? 'pacote' : tipo,
              if (credito) 'pacoteVendaId': str(i['pacoteVendaId']),
              if (credito) 'pacoteNome': str(i['pacoteNome']),
              if (fixoPacote != null) 'valorFixo': fixoPacote,
              'data': agora,
              'comandaId': comandaId,
              'osNumero': numero,
              'fechamentoId': null,
            });
          }
          if (credito) {
            // consumo do crédito: um movimento por item (id fixo), com o % e os valores do momento
            t.set(PacotesService.movs.doc('os_${comandaId}_${i['k']}'), {
              'tipo': 'consumo',
              'vendaId': str(i['pacoteVendaId']),
              'pacoteId': str(vendasUsadas[str(i['pacoteVendaId'])]?['pacoteId']),
              'pacoteNome': str(i['pacoteNome']),
              'clienteId': str(vendasUsadas[str(i['pacoteVendaId'])]?['clienteId']),
              'clienteNome': str(vendasUsadas[str(i['pacoteVendaId'])]?['clienteNome']),
              'servicoId': str(i['servicoId']),
              'servicoNome': str(i['servicoNome']).isEmpty ? str(i['nome']) : str(i['servicoNome']),
              'creditos': qtdItem(i).round(),
              'valorCredito': toDouble(i['valorCredito']),
              'valorConsumido': base,
              'profissionalId': profId,
              'profissionalNome': str(i['profissionalNome']),
              'pctComissao': pct,
              'comissao': com,
              'valorBarbearia': r2(base - com),
              'comandaId': comandaId,
              'osNumero': numero,
              'data': agora,
              'usuario': usuario,
            });
          }
        } else if (credito) {
          t.set(PacotesService.movs.doc('os_${comandaId}_${i['k']}'), {
            'tipo': 'consumo',
            'vendaId': str(i['pacoteVendaId']),
            'pacoteNome': str(i['pacoteNome']),
            'clienteNome': str(vendasUsadas[str(i['pacoteVendaId'])]?['clienteNome']),
            'servicoId': str(i['servicoId']),
            'servicoNome': str(i['nome']),
            'creditos': qtdItem(i).round(),
            'valorCredito': toDouble(i['valorCredito']),
            'valorConsumido': base,
            'profissionalId': profId,
            'profissionalNome': str(i['profissionalNome']),
            'pctComissao': 0.0,
            'comissao': 0.0,
            'valorBarbearia': base,
            'comandaId': comandaId,
            'osNumero': numero,
            'data': agora,
            'usuario': usuario,
          });
        }
        if (tipo == 'pacote') {
          // venda do pacote: nasce o saldo de créditos do cliente (valor já entrou no caixa acima)
          final vRef = PacotesService.vendas.doc('os_${comandaId}_${i['k']}');
          final dias = toInt(i['validadeDias']);
          final pItens = ((i['pacoteItens'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          t.set(vRef, {
            'pacoteId': str(i['pacoteId']),
            'pacoteNome': str(i['pacoteNome']).isEmpty ? str(i['nome']) : str(i['pacoteNome']),
            'clienteId': str(i['clienteVendaId']),
            'clienteNome': str(i['clienteVendaNome']).isEmpty ? cliente : str(i['clienteVendaNome']),
            'clienteTelefone': str(i['clienteVendaTelefone']),
            // dono dos créditos = o cliente escolhido na venda (não quem está na comanda):
            // login do app (cadastro do app tem o mesmo id do login) e e-mail do cadastro
            'clienteUid': str(i['clienteVendaId']).length == 28
                ? str(i['clienteVendaId'])
                : (str(c['clienteUid']).isNotEmpty && str(c['clienteUid']) == str(i['clienteVendaId']) ? c['clienteUid'] : null),
            if (str(i['clienteVendaEmail']).isNotEmpty) 'clienteEmail': str(i['clienteVendaEmail']).toLowerCase(),
            'valorVenda': valor,
            'itens': pItens,
            'creditosTotal': pItens.fold<int>(0, (a, x) => a + toInt(x['qtd'])),
            'status': 'ativo',
            'validadeAte': dias > 0 ? Timestamp.fromDate(DateTime.now().add(Duration(days: dias))) : null,
            'vendidoEm': agora,
            'comandaId': comandaId,
            'osNumero': numero,
            'lancamentoId': lancRef.id,
            'usuario': usuario,
          });
          t.set(PacotesService.movs.doc('venda_${vRef.id}'), {
            'tipo': 'venda',
            'vendaId': vRef.id,
            'pacoteId': str(i['pacoteId']),
            'pacoteNome': str(i['pacoteNome']).isEmpty ? str(i['nome']) : str(i['pacoteNome']),
            'clienteId': str(i['clienteVendaId']),
            'clienteNome': str(i['clienteVendaNome']).isEmpty ? cliente : str(i['clienteVendaNome']),
            'creditos': pItens.fold<int>(0, (a, x) => a + toInt(x['qtd'])),
            'valorVenda': valor,
            'comandaId': comandaId,
            'osNumero': numero,
            'data': agora,
            'usuario': usuario,
          });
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
          'obs': e.value.$3 == 'consumo' ? 'Material usado no serviço (Comanda $numero)' : 'Venda na comanda $numero',
        });
      }

      for (final e in usoPorVenda.entries) {
        final novos = [
          for (final it in PacotesService.itensDe(vendasUsadas[e.key]!))
            {...it, 'usados': toInt(it['usados']) + (e.value[str(it['servicoId'])] ?? 0)},
        ];
        final usados = novos.fold<int>(0, (a, x) => a + toInt(x['usados']));
        final total = novos.fold<int>(0, (a, x) => a + toInt(x['qtd']));
        t.update(PacotesService.vendas.doc(e.key), {
          'itens': novos,
          'creditosUsados': usados,
          if (usados >= total) 'status': 'esgotado',
          'atualizadoEm': agora,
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

  /// Estorna uma comanda fechada: gera um lançamento de ajuste (saída) no caixa, devolve os itens ao estoque
  /// e cria comissões negativas. O lançamento original continua no histórico, marcado como estornado.
  static Future<void> estornar(String comandaId, {required String motivo}) async {
    final ref = col('comandas').doc(comandaId);
    final usuario = usuarioAtual();
    final movs = (await col('estoque_movs').where('comandaId', isEqualTo: comandaId).get()).docs;
    final coms = (await col('comissoes').where('comandaId', isEqualTo: comandaId).get()).docs;
    final movsPacote = (await PacotesService.movs.where('comandaId', isEqualTo: comandaId).get()).docs;
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final c = s.data();
      if (c == null) throw Exception('Comanda não encontrada.');
      if (c['status'] != 'fechada') throw Exception('Só dá para estornar uma comanda fechada.');
      final lancRef = col('lancamentos').doc(str(c['lancamentoId']).isEmpty ? 'os_$comandaId' : str(c['lancamentoId']));
      final ajusteRef = col('lancamentos').doc('estorno_os_$comandaId');
      if ((await t.get(ajusteRef)).exists) throw Exception('Esta comanda já foi estornada.');
      // Pacotes (leituras antes das gravações): créditos usados nesta comanda e pacotes vendidos nela.
      final consumos = movsPacote.where((m) => m.data()['tipo'] == 'consumo').toList();
      final vendasDaOs = movsPacote.where((m) => m.data()['tipo'] == 'venda').toList();
      final vendas = <String, Map<String, dynamic>>{};
      for (final id in {...consumos.map((m) => str(m.data()['vendaId'])), ...vendasDaOs.map((m) => str(m.data()['vendaId']))}) {
        final v = await t.get(PacotesService.vendas.doc(id));
        if (v.exists) vendas[id] = v.data()!;
      }
      for (final m in vendasDaOs) {
        final v = vendas[str(m.data()['vendaId'])];
        if (v != null && PacotesService.creditosUsados(v) > 0) {
          throw Exception('O pacote "${v['pacoteNome']}" vendido nesta comanda já teve créditos usados. '
              'Estorne antes as comandas em que esses créditos foram usados.');
        }
      }
      // contas a pagar das comissões de pacote desta comanda (lidas antes de gravar)
      final obrigacoes = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final cm in coms.where((x) => toDouble(x.data()['valor']) > 0 && str(x.data()['lancamentoId']).isNotEmpty)) {
        obrigacoes[cm.id] = await t.get(col('lancamentos').doc(str(cm.data()['lancamentoId'])));
      }
      final agora = Timestamp.now();
      final tot = toDouble(c['total']);
      t.set(ajusteRef, {
        'tipo': 'pagar',
        'descricao': 'Estorno da comanda nº ${c['numero']} — ${str(c['clienteNome'])}',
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
          'obs': 'Devolução por estorno da comanda ${c['numero']}',
        });
      }
      for (final cm in coms.where((x) => toDouble(x.data()['valor']) > 0)) {
        // comissão de pacote: a conta a pagar ainda em aberto é cancelada (fica no histórico, riscada);
        // se já foi paga, nasce uma conta a receber do barbeiro (devolução). Nada é apagado.
        String? marca;
        final ob = obrigacoes[cm.id];
        if (ob != null && ob.exists) {
          if (ob.data()!['status'] == 'pago') {
            final dev = col('lancamentos').doc('dev_${ob.id}');
            t.set(dev, {
              'tipo': 'receber',
              'descricao': 'Devolução de comissão de pacote (estorno da comanda nº ${c['numero']}) — ${str(cm.data()['profissionalNome'])}',
              'categoria': 'Comissões de pacote',
              'cliente': str(cm.data()['profissionalNome']),
              'profissionalId': str(cm.data()['profissionalId']),
              'valor': toDouble(cm.data()['valor']),
              'vencimento': agora,
              'status': 'aberto',
              'dataPagamento': null,
              'origem': 'comissao_pacote_estorno',
              'refId': cm.id,
              'refLancamentoId': ob.id,
              'motivo': motivo,
              'comandaId': comandaId,
              'osNumero': c['numero'],
              'criadoPor': usuario,
              'criadoEm': FieldValue.serverTimestamp(),
            });
            marca = dev.id;
          } else if (ob.data()!['status'] != 'cancelado') {
            t.update(ob.reference, {'status': 'cancelado', 'canceladoEm': agora, 'motivoCancelamento': 'Estorno da comanda nº ${c['numero']}: $motivo'});
            marca = ob.id;
          } else {
            marca = ob.id;
          }
        }
        t.set(col('comissoes').doc('estorno_${cm.id}'), {
          ...cm.data(),
          'descricao': 'Estorno: ${str(cm.data()['descricao'])}',
          'valorBase': -toDouble(cm.data()['valorBase']),
          'valor': -toDouble(cm.data()['valor']),
          'data': agora,
          'fechamentoId': marca,
          'estornoDe': cm.id,
        });
      }
      // devolve os créditos usados nesta comanda (o consumo original fica no histórico)
      final devolver = <String, Map<String, int>>{};
      for (final m in consumos) {
        final d = devolver.putIfAbsent(str(m.data()['vendaId']), () => {});
        d[str(m.data()['servicoId'])] = (d[str(m.data()['servicoId'])] ?? 0) + toInt(m.data()['creditos']);
        t.set(PacotesService.movs.doc('estorno_${m.id}'), {
          ...m.data(),
          'tipo': 'estorno',
          'creditos': -toInt(m.data()['creditos']),
          'valorConsumido': -toDouble(m.data()['valorConsumido']),
          'comissao': -toDouble(m.data()['comissao']),
          'valorBarbearia': -toDouble(m.data()['valorBarbearia']),
          'estornoDe': m.id,
          'motivo': motivo,
          'data': agora,
          'usuario': usuario,
        });
      }
      for (final e in devolver.entries) {
        final v = vendas[e.key];
        if (v == null) continue;
        final novos = [
          for (final it in PacotesService.itensDe(v))
            {...it, 'usados': (toInt(it['usados']) - (e.value[str(it['servicoId'])] ?? 0)).clamp(0, toInt(it['qtd']))},
        ];
        t.update(PacotesService.vendas.doc(e.key), {
          'itens': novos,
          'creditosUsados': novos.fold<int>(0, (a, x) => a + toInt(x['usados'])),
          if (v['status'] == 'esgotado') 'status': 'ativo',
          'atualizadoEm': agora,
        });
      }
      // pacote vendido nesta comanda: a venda é cancelada (o valor já sai do caixa pelo estorno acima)
      for (final m in vendasDaOs) {
        final id = str(m.data()['vendaId']);
        if (!vendas.containsKey(id)) continue;
        t.update(PacotesService.vendas.doc(id), {'status': 'estornado', 'estornadoEm': agora, 'motivoEstorno': motivo});
        t.set(PacotesService.movs.doc('estorno_${m.id}'), {
          ...m.data(),
          'tipo': 'estorno_venda',
          'creditos': -toInt(m.data()['creditos']),
          'valorVenda': -toDouble(m.data()['valorVenda']),
          'estornoDe': m.id,
          'motivo': motivo,
          'data': agora,
          'usuario': usuario,
        });
      }
      t.update(ref, {'status': 'estornada', 'estornadaEm': agora, 'estornadaPor': usuario, 'motivoEstorno': motivo});
    });
  }
}

