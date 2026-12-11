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
  }) async {
    if (servicoId.isEmpty) return null;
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
        final resta = toInt(it['qtd']) - toInt(it['usados']) - (jaLancados['${d.id}|$servicoId'] ?? 0);
        if (resta > 0) return (d, it);
      }
    }
    return null;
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
}
