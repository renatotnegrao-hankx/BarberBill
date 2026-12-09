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
}
