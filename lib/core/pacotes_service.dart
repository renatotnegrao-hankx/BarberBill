import 'package:cloud_firestore/cloud_firestore.dart';

import 'util.dart';

/// Pacotes por créditos.
///
/// VENDA (na comanda, item tipo "pacote"): ao fechar a comanda, o valor entra no caixa da barbearia e nasce
/// `pacotes_vendidos/os_<comanda>_<item>` com os créditos de cada serviço do pacote. O valor de cada crédito
/// fica gravado na venda (não muda se o pacote for editado depois):
///   valor do crédito do serviço = preço de venda × (preço avulso do serviço ÷ soma dos preços avulsos do pacote)
///   (pacote com um só serviço: preço de venda ÷ quantidade de créditos).
///
/// USO (na comanda, serviço "com crédito de pacote", valor cobrado R$ 0): o crédito só é consumido ao FECHAR a comanda
/// (atendimento concluído), numa transação que confere o saldo. Nesse momento:
///   comissão do barbeiro = valor do crédito × % de comissão para pacotes do barbeiro;
///   valor da barbearia   = valor do crédito − comissão.
/// O consumo fica em `pacote_movs/os_<comanda>_<item>` (id fixo: não consome duas vezes) e a comissão em
/// `comissoes/os_<comanda>_<item>` (origem "pacote"), com o % e os valores do momento.
/// Cancelar a comanda (ou tirar o item) antes de fechar não consome nada. Estornar uma comanda fechada devolve
/// os créditos e lança comissões negativas, mantendo o histórico original.
class PacotesService {
  static CollectionReference<Map<String, dynamic>> get vendas => col('pacotes_vendidos');
  static CollectionReference<Map<String, dynamic>> get movs => col('pacote_movs');

  /// Itens do pacote com o valor de cada crédito, a partir do preço de venda.
  static List<Map<String, dynamic>> itensComValor(Map<String, dynamic> pacote, double precoVenda) {
    final itens = ((pacote['itens'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final totalCreditos = itens.fold<int>(0, (a, i) => a + toInt(i['qtd']));
    final somaAvulso = itens.fold<double>(0, (a, i) => a + toInt(i['qtd']) * toDouble(i['precoUnit']));
    return [
      for (final i in itens)
        {
          'servicoId': str(i['servicoId']),
          'nome': str(i['nome']),
          'qtd': toInt(i['qtd']),
          'usados': 0,
          'valorCredito': somaAvulso > 0
              ? r2(precoVenda * toDouble(i['precoUnit']) / somaAvulso)
              : (totalCreditos > 0 ? r2(precoVenda / totalCreditos) : 0.0),
        },
    ];
  }

  static List<Map<String, dynamic>> itensDe(Map<String, dynamic> venda) =>
      ((venda['itens'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

  static int creditosTotais(Map<String, dynamic> v) => itensDe(v).fold<int>(0, (a, i) => a + toInt(i['qtd']));
  static int creditosUsados(Map<String, dynamic> v) => itensDe(v).fold<int>(0, (a, i) => a + toInt(i['usados']));
  static int saldo(Map<String, dynamic> v) => creditosTotais(v) - creditosUsados(v);

  static bool vencido(Map<String, dynamic> v) {
    final ate = toDate(v['validadeAte']);
    return ate != null && ate.isBefore(DateTime.now());
  }

  /// Pode ser usada: ativa, com saldo e dentro da validade.
  static bool utilizavel(Map<String, dynamic> v) => v['status'] == 'ativo' && saldo(v) > 0 && !vencido(v);

  /// Valor (proporcional) dos créditos ainda não usados.
  static double valorEmAberto(Map<String, dynamic> v) =>
      r2(itensDe(v).fold<double>(0, (a, i) => a + (toInt(i['qtd']) - toInt(i['usados'])) * toDouble(i['valorCredito'])));

  static String resumoSaldo(Map<String, dynamic> v) =>
      itensDe(v).map((i) => '${i['nome']}: ${toInt(i['qtd']) - toInt(i['usados'])} de ${toInt(i['qtd'])}').join(' • ');

  /// Status que o pacote mostra para as pessoas.
  static String statusTexto(Map<String, dynamic> v) {
    final st = str(v['status']);
    if (st == 'pendente') return 'Aguardando pagamento';
    if (st == 'cancelado') return 'Pedido cancelado';
    if (st == 'estornado') return 'Estornado';
    if (st == 'ativo' && saldo(v) <= 0) return 'Encerrado (créditos usados)';
    if (st == 'ativo' && vencido(v)) return 'Expirado';
    if (st == 'esgotado') return 'Encerrado (créditos usados)';
    return 'Ativo';
  }

  /// Pacote encerrado: créditos usados, vencido, estornado ou pedido cancelado.
  static bool encerrado(Map<String, dynamic> v) {
    final st = str(v['status']);
    if (st == 'pendente') return false;
    return st != 'ativo' || saldo(v) <= 0 || vencido(v);
  }

  /// PEDIDO DO CLIENTE (no app, ao agendar ou na vitrine): nasce "pendente", com pagamento na barbearia.
  /// Os créditos só ficam disponíveis quando a barbearia marca como pago ([confirmarPagamento]).
  static Future<String> pedirPeloApp({
    required String bid,
    required Doc pacote,
    required String clienteUid,
    required String clienteNome,
    String clienteTelefone = '',
    String? agendamentoId,
  }) async {
    final m = pacote.data();
    final preco = toDouble(m['preco']);
    final ref = db.collection('barbearias').doc(bid).collection('pacotes_vendidos').doc();
    await ref.set({
      'status': 'pendente',
      'origem': 'app',
      'pacoteId': pacote.id,
      'pacoteNome': str(m['nome']),
      'valorVenda': preco,
      'itens': itensComValor(m, preco),
      'creditosTotal': itensComValor(m, preco).fold<int>(0, (a, i) => a + toInt(i['qtd'])),
      'validadeDias': toInt(m['validadeDias']),
      'clienteUid': clienteUid,
      'clienteId': clienteUid,
      'clienteNome': clienteNome,
      'clienteTelefone': clienteTelefone,
      'agendamentoId': agendamentoId,
      'pedidoEm': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  /// A barbearia recebeu o pagamento do pedido: o valor entra no financeiro (receita "Venda de pacotes", já paga)
  /// e os créditos ficam disponíveis para o cliente (validade conta a partir de agora).
  /// Usa o preço e os serviços do pacote cadastrados hoje.
  static Future<void> confirmarPagamento(String vendaId, {required String formaPagamento}) async {
    final ref = vendas.doc(vendaId);
    final lancRef = col('lancamentos').doc('pac_$vendaId');
    final usuario = str(auth.currentUser?.email).isNotEmpty ? auth.currentUser!.email! : str(auth.currentUser?.uid);
    await db.runTransaction((t) async {
      final s = await t.get(ref);
      final v = s.data();
      if (v == null) throw Exception('Pedido não encontrado.');
      if (v['status'] != 'pendente') throw Exception('Este pacote já foi ${v['status'] == 'cancelado' ? 'cancelado' : 'pago'}.');
      if ((await t.get(lancRef)).exists) throw Exception('Este pagamento já foi lançado.');
      final pac = await t.get(col('pacotes').doc(str(v['pacoteId'])));
      final pm = pac.data();
      final preco = pm == null ? toDouble(v['valorVenda']) : toDouble(pm['preco']);
      final itens = pm == null ? itensDe(v) : itensComValor(pm, preco);
      if (itens.isEmpty) throw Exception('O pacote não tem serviços cadastrados.');
      final dias = pm == null ? toInt(v['validadeDias']) : toInt(pm['validadeDias']);
      final agora = Timestamp.now();
      final cliente = str(v['clienteNome']);
      t.set(lancRef, {
        'tipo': 'receber',
        'descricao': 'Venda de pacote — ${str(v['pacoteNome'])} — $cliente',
        'categoria': 'Venda de pacotes',
        'cliente': cliente,
        'clienteUid': v['clienteUid'],
        'valor': preco,
        'subtotal': preco,
        'desconto': 0.0,
        'vencimento': agora,
        'status': 'pago',
        'dataPagamento': agora,
        'formaPagamento': formaPagamento,
        'origem': 'venda_pacote',
        'refId': vendaId,
        'pacoteVendaId': vendaId,
        'criadoPor': usuario,
        'criadoEm': FieldValue.serverTimestamp(),
      });
      t.update(ref, {
        'status': 'ativo',
        'itens': itens,
        'creditosTotal': itens.fold<int>(0, (a, i) => a + toInt(i['qtd'])),
        'creditosUsados': 0,
        'valorVenda': preco,
        'validadeAte': dias > 0 ? Timestamp.fromDate(DateTime.now().add(Duration(days: dias))) : null,
        'vendidoEm': agora,
        'pagoEm': agora,
        'formaPagamento': formaPagamento,
        'lancamentoId': lancRef.id,
        'usuario': usuario,
      });
      t.set(movs.doc('venda_$vendaId'), {
        'tipo': 'venda',
        'vendaId': vendaId,
        'pacoteId': str(v['pacoteId']),
        'pacoteNome': str(v['pacoteNome']),
        'clienteId': str(v['clienteId']),
        'clienteNome': cliente,
        'creditos': itens.fold<int>(0, (a, i) => a + toInt(i['qtd'])),
        'valorVenda': preco,
        'origem': 'app',
        'data': agora,
        'usuario': usuario,
      });
    });
  }

  /// Cancela um pedido ainda não pago (barbearia ou o próprio cliente).
  static Future<void> cancelarPedido(DocumentReference<Map<String, dynamic>> ref) =>
      ref.update({'status': 'cancelado', 'canceladoEm': FieldValue.serverTimestamp()});

  /// Crédito do cliente que cobre o serviço (o que vence primeiro), descontando os já lançados em [jaLancados]
  /// (chave "vendaId|servicoId"). Procura pelo uid do app e, se não houver, pelo nome do cliente.
  static Future<(Doc, Map<String, dynamic>)?> creditoPara({
    String? clienteUid,
    String clienteNome = '',
    required String servicoId,
    Map<String, int> jaLancados = const {},
    String? excetoComanda,
  }) async {
    if (servicoId.isEmpty) return null;
    // créditos já separados em outras comandas abertas também contam (não deixa usar o mesmo crédito duas vezes)
    final reservados = await reservadosEmComandas(exceto: excetoComanda).catchError((_) => <String, int>{});
    for (final e in jaLancados.entries) {
      reservados[e.key] = (reservados[e.key] ?? 0) + e.value;
    }
    var docs = <Doc>[];
    if (str(clienteUid).isNotEmpty) {
      docs = (await vendas.where('clienteUid', isEqualTo: clienteUid).get()).docs;
    }
    if (docs.isEmpty && clienteNome.trim().isNotEmpty && clienteNome != 'Sem cadastro') {
      docs = (await vendas.where('clienteNome', isEqualTo: clienteNome.trim()).get()).docs;
    }
    final ok = docs.where((d) => utilizavel(d.data())).toList()
      ..sort((a, b) => (toDate(a.data()['validadeAte']) ?? DateTime(2999)).compareTo(toDate(b.data()['validadeAte']) ?? DateTime(2999)));
    for (final d in ok) {
      for (final it in itensDe(d.data())) {
        if (str(it['servicoId']) != servicoId) continue;
        final resta = toInt(it['qtd']) - toInt(it['usados']) - (reservados['${d.id}|$servicoId'] ?? 0);
        if (resta > 0) return (d, it);
      }
    }
    return null;
  }

  /// Créditos já lançados em comandas ABERTAS (ainda não consumidos), por "vendaId|servicoId".
  /// [exceto]: a comanda que está sendo editada (os itens dela são contados à parte).
  static Future<Map<String, int>> reservadosEmComandas({String? exceto}) async {
    final out = <String, int>{};
    final abertas = await col('comandas').where('status', isEqualTo: 'aberta').get();
    for (final c in abertas.docs) {
      if (c.id == exceto) continue;
      for (final i in ((c.data()['itens'] as List?) ?? const []).whereType<Map>()) {
        if (str(i['pacoteVendaId']).isEmpty) continue;
        final k = '${i['pacoteVendaId']}|${i['servicoId']}';
        final q = toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd']).round();
        out[k] = (out[k] ?? 0) + q;
      }
    }
    return out;
  }

  /// Item de comanda pago com crédito de pacote (aparece como "Crédito de pacote — serviço", R$ 0).
  static Map<String, dynamic> itemCredito(Doc venda, Map<String, dynamic> it, {required String profissionalId, required String profissionalNome}) => {
        'tipo': 'servico',
        'nome': 'Crédito de pacote — ${str(it['nome'])}',
        'servicoId': str(it['servicoId']),
        'servicoNome': str(it['nome']),
        'pacoteVendaId': venda.id,
        'pacoteNome': str(venda.data()['pacoteNome']),
        'valorCredito': toDouble(it['valorCredito']),
        'valor': 0.0,
        'qtd': 1,
        'desconto': 0.0,
        'profissionalId': profissionalId,
        'profissionalNome': profissionalNome,
      };

  /// Histórico com os ajustes de comissão aplicados: cada 'ajuste_comissao' substitui a comissão do
  /// consumo a que se refere (o histórico original não muda). Os ajustes não aparecem como linhas próprias.
  static List<Map<String, dynamic>> movsComAjustes(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final ajustes = <String, Map<String, dynamic>>{};
    for (final d in docs) {
      if (d.data()['tipo'] == 'ajuste_comissao') ajustes[str(d.data()['movId'])] = d.data();
    }
    return [
      for (final d in docs)
        if (d.data()['tipo'] != 'ajuste_comissao')
          {
            ...d.data(),
            'id': d.id,
            if (ajustes[d.id] != null) ...{
              'comissao': ajustes[d.id]!['comissao'],
              'pctComissao': ajustes[d.id]!['pctComissao'],
              'valorBarbearia': ajustes[d.id]!['valorBarbearia'],
              'lancamentoComissaoId': ajustes[d.id]!['lancamentoComissaoId'],
              'ajustada': true,
            },
          },
    ];
  }

  /// Comissões de pacote que saíram zeradas (o barbeiro estava com 0% quando a comanda foi fechada):
  /// recalcula com a comissão atual de cada barbeiro e lança a conta a pagar. Devolve (quantas, valor total).
  /// Ids fixos: rodar de novo não duplica nada.
  static Future<(int, double)> recalcularComissoesZeradas() async {
    final profs = {for (final d in (await col('profissionais').get()).docs) d.id: d.data()};
    final todos = (await movs.get()).docs;
    final ajustados = {for (final d in todos) if (d.data()['tipo'] == 'ajuste_comissao') str(d.data()['movId'])};
    final usuario = auth.currentUser?.email ?? auth.currentUser?.uid ?? '';
    var qtd = 0;
    var soma = 0.0;
    for (final d in todos) {
      final m = d.data();
      if (m['tipo'] != 'consumo' || toDouble(m['comissao']) > 0 || ajustados.contains(d.id)) continue;
      final profId = str(m['profissionalId']);
      final p = profs[profId];
      if (p == null) continue;
      final base = toDouble(m['valorConsumido']);
      if (base <= 0) continue;
      final fixo = p['comissaoPacoteValor'] != null ? toDouble(p['comissaoPacoteValor']) : null;
      final pctCfg = p['comissaoPacotePct'] != null ? toDouble(p['comissaoPacotePct']) : toDouble(p['comissaoPct']);
      final com = fixo != null ? r2(fixo * (toInt(m['creditos']) == 0 ? 1 : toInt(m['creditos']))) : r2(base * pctCfg / 100);
      if (com <= 0) continue;
      final pct = fixo != null ? r2(com / base * 100) : pctCfg;
      final comId = d.id; // os_<comanda>_<item>, o mesmo id que o fechamento usaria
      final lancRef = col('lancamentos').doc('compac_$comId');
      final comRef = col('comissoes').doc(comId);
      final ajRef = movs.doc('ajuste_$comId');
      final feito = await db.runTransaction<bool>((t) async {
        if ((await t.get(lancRef)).exists || (await t.get(ajRef)).exists) return false;
        final jaCom = (await t.get(comRef)).exists;
        final agora = Timestamp.now();
        final quando = m['data'] ?? agora;
        final servico = str(m['servicoNome']);
        final cliente = str(m['clienteNome']);
        if (!jaCom) {
          t.set(comRef, {
            'profissionalId': profId,
            'profissionalNome': str(m['profissionalNome']),
            'descricao': '$servico — $cliente (Comanda ${m['osNumero'] ?? ''}) — recalculada',
            'valorBase': base,
            'pct': pct,
            'valor': com,
            'origem': 'pacote',
            'pacoteVendaId': str(m['vendaId']),
            'pacoteNome': str(m['pacoteNome']),
            if (fixo != null) 'valorFixo': fixo,
            'data': quando,
            'comandaId': str(m['comandaId']),
            'osNumero': m['osNumero'],
            'fechamentoId': lancRef.id,
            'lancamentoId': lancRef.id,
            'recalculadaEm': agora,
          });
        }
        t.set(lancRef, {
          'tipo': 'pagar',
          'descricao': 'Comissão de pacote — ${str(m['profissionalNome'])} — $servico — $cliente (Comanda ${m['osNumero'] ?? ''})',
          'categoria': 'Comissões de pacote',
          'fornecedor': str(m['profissionalNome']),
          'profissionalId': profId,
          'profissionalNome': str(m['profissionalNome']),
          'cliente': cliente,
          'servicoId': str(m['servicoId']),
          'servicoNome': servico,
          'pacoteVendaId': str(m['vendaId']),
          'pacoteNome': str(m['pacoteNome']),
          'comandaId': str(m['comandaId']),
          'osNumero': m['osNumero'],
          'concluidoEm': quando,
          'valorBase': base,
          'pctComissao': pct,
          if (fixo != null) 'valorFixo': fixo,
          'valor': com,
          'vencimento': agora,
          'status': 'aberto',
          'dataPagamento': null,
          'origem': 'comissao_pacote',
          'refId': comId,
          'recalculada': true,
          'criadoPor': usuario,
          'criadoEm': FieldValue.serverTimestamp(),
        });
        t.set(ajRef, {
          'tipo': 'ajuste_comissao',
          'movId': d.id,
          'vendaId': str(m['vendaId']),
          'pacoteNome': str(m['pacoteNome']),
          'clienteNome': cliente,
          'servicoNome': servico,
          'profissionalId': profId,
          'profissionalNome': str(m['profissionalNome']),
          'comissaoAnterior': toDouble(m['comissao']),
          'comissao': com,
          'pctComissao': pct,
          'valorBarbearia': r2(base - com),
          'lancamentoComissaoId': lancRef.id,
          'data': agora,
          'usuario': usuario,
        });
        return true;
      });
      if (feito) {
        qtd++;
        soma = r2(soma + com);
      }
    }
    return (qtd, soma);
  }
}
