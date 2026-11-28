import 'package:cloud_firestore/cloud_firestore.dart';

import 'config.dart';
import 'util.dart';

/// Períodos de trabalho de um profissional num dia da semana (1 = segunda ... 7 = domingo).
/// Se o profissional não tiver jornada cadastrada, vale o horário da barbearia.
List<(int, int)> periodosDoDia(Map<String, dynamic>? prof, AppConfig cfg, int weekday) {
  final j = prof?['jornada'];
  if (j is Map) {
    final lista = j['$weekday'];
    if (lista is! List) return [];
    return [
      for (final p in lista)
        if (p is Map) (hhmmParaMin(str(p['ini'])), hhmmParaMin(str(p['fim']))),
    ];
  }
  if (!cfg.dias.contains(weekday)) return [];
  return [(hhmmParaMin(cfg.abre), hhmmParaMin(cfg.fecha))];
}

/// Regras de agenda, comanda e caixa compartilhadas entre o app Pro e o app do cliente.
class AgendaService {
  /// Horários livres de um profissional num dia, respeitando a jornada e os horários já ocupados.
  static Future<List<DateTime>> horariosLivres({
    required AppConfig cfg,
    required String profissionalId,
    required DateTime dia,
    required int duracaoMin,
  }) async {
    final prof = (await col('profissionais').doc(profissionalId).get()).data();
    final periodos = periodosDoDia(prof, cfg, dia.weekday);
    if (periodos.isEmpty) return [];
    final ini = inicioDia(dia);
    final fim = ini.add(const Duration(days: 1));
    final snap = await col('ocupados')
        .where('inicio', isGreaterThanOrEqualTo: Timestamp.fromDate(ini))
        .where('inicio', isLessThan: Timestamp.fromDate(fim))
        .get();
    final ocupados = snap.docs
        .where((d) => d.data()['profissionalId'] == profissionalId)
        .map((d) => (toDate(d.data()['inicio'])!, toDate(d.data()['fim'])!))
        .toList();
    final agora = DateTime.now();
    final livres = <DateTime>[];
    for (final (a, b) in periodos) {
      for (var m = a; m + duracaoMin <= b; m += cfg.intervalo) {
        final s = ini.add(Duration(minutes: m));
        final e = s.add(Duration(minutes: duracaoMin));
        if (s.isBefore(agora)) continue;
        if (!ocupados.any((o) => s.isBefore(o.$2) && e.isAfter(o.$1))) livres.add(s);
      }
    }
    return livres;
  }

  /// Cria o agendamento (ou um bloqueio de agenda) e reserva o horário.
  static Future<void> criar({
    required String? clienteUid,
    required String clienteNome,
    required String clienteTelefone,
    required Map<String, dynamic>? servico,
    required String servicoId,
    required Map<String, dynamic> profissional,
    required String profissionalId,
    required DateTime inicio,
    double? valor,
    int? duracaoMin,
    String obs = '',
    String origem = 'app',
    bool bloqueio = false,
    String? ignorarId, // ao remarcar, o horário antigo não conta como conflito
  }) async {
    final duracao = duracaoMin ?? (toInt(servico?['duracaoMin']) <= 0 ? 30 : toInt(servico?['duracaoMin']));
    final fim = inicio.add(Duration(minutes: duracao));
    // Evita dois atendimentos no mesmo horário para o mesmo barbeiro.
    if (!bloqueio) {
      final dia = inicioDia(inicio);
      final snap = await col('ocupados')
          .where('inicio', isGreaterThanOrEqualTo: Timestamp.fromDate(dia))
          .where('inicio', isLessThan: Timestamp.fromDate(dia.add(const Duration(days: 1))))
          .get();
      final conflito = snap.docs.any((o) {
        if (o.id == ignorarId || o.data()['profissionalId'] != profissionalId) return false;
        final a = toDate(o.data()['inicio'])!, b = toDate(o.data()['fim'])!;
        return inicio.isBefore(b) && fim.isAfter(a);
      });
      if (conflito) throw 'Este horário já está ocupado para ${str(profissional['nome'])}. Escolha outro.';
    }
    final ref = col('agendamentos').doc();
    final batch = db.batch();
    batch.set(ref, {
      'data': Timestamp.fromDate(inicio),
      'fim': Timestamp.fromDate(fim),
      'tipo': bloqueio ? 'bloqueio' : 'atendimento',
      'clienteUid': clienteUid,
      'clienteNome': bloqueio ? 'Agenda bloqueada' : clienteNome,
      'clienteTelefone': clienteTelefone,
      'servicoId': servicoId,
      'servicoNome': bloqueio ? 'Agenda bloqueada' : str(servico?['nome']),
      'duracaoMin': duracao,
      'valor': valor ?? toDouble(servico?['preco']),
      'profissionalId': profissionalId,
      'profissionalNome': str(profissional['nome']),
      'status': 'agendado',
      'obs': obs,
      'origem': origem,
      'criadoEm': FieldValue.serverTimestamp(),
    });
    batch.set(col('ocupados').doc(ref.id), {
      'inicio': Timestamp.fromDate(inicio),
      'fim': Timestamp.fromDate(fim),
      'profissionalId': profissionalId,
      'clienteUid': clienteUid,
    });
    await batch.commit();
  }

  static Future<void> cancelar(String id) async {
    final batch = db.batch();
    batch.update(col('agendamentos').doc(id), {'status': 'cancelado'});
    batch.delete(col('ocupados').doc(id));
    await batch.commit();
  }

  /// Número sequencial da comanda (contador no documento da barbearia).
  static Future<int> proximoNumeroComanda() async {
    return db.runTransaction((t) async {
      final s = await t.get(configRef);
      final n = toInt(s.data()?['proximaComanda']) <= 0 ? 1001 : toInt(s.data()?['proximaComanda']);
      t.update(configRef, {'proximaComanda': n + 1});
      return n;
    });
  }

  /// Abre uma comanda, opcionalmente a partir de um agendamento (já com o serviço).
  static Future<String> abrirComanda({String? agendamentoId, Map<String, dynamic>? ag, String clienteNome = 'Sem cadastro'}) async {
    final numero = await proximoNumeroComanda();
    final itens = <Map<String, dynamic>>[];
    if (ag != null) {
      itens.add({
        'tipo': 'servico',
        'nome': str(ag['servicoNome']),
        'valor': toDouble(ag['valor']),
        'qtd': 1,
        'servicoId': str(ag['servicoId']),
        'profissionalId': str(ag['profissionalId']),
        'profissionalNome': str(ag['profissionalNome']),
      });
    }
    final ref = await col('comandas').add({
      'numero': numero,
      'clienteNome': ag != null ? str(ag['clienteNome']) : clienteNome,
      'clienteUid': ag?['clienteUid'],
      'agendamentoId': agendamentoId,
      'itens': itens,
      'status': 'aberta',
      'formaPagamento': 'Pix',
      'criadaEm': FieldValue.serverTimestamp(),
    });
    if (agendamentoId != null) {
      await col('agendamentos').doc(agendamentoId).update({'comandaId': ref.id});
    }
    return ref.id;
  }

  /// Finaliza a comanda: entra no caixa (contas recebidas), gera a comissão de cada profissional,
  /// dá baixa nos materiais do serviço e nos produtos vendidos, e conclui o agendamento.
  static Future<double> finalizarComanda(String id, Map<String, dynamic> c, String forma) async {
    final itens = ((c['itens'] as List?) ?? []).whereType<Map>().toList();
    final total = itens.fold<double>(0, (a, i) => a + toDouble(i['valor']) * (toDouble(i['qtd']) <= 0 ? 1 : toDouble(i['qtd'])));
    final profs = {for (final d in (await col('profissionais').get()).docs) d.id: d.data()};
    final servs = {for (final d in (await col('servicos').get()).docs) d.id: d.data()};
    final agora = DateTime.now();
    final ts = Timestamp.fromDate(agora);
    final batch = db.batch();
    final lanc = col('lancamentos').doc();
    batch.update(col('comandas').doc(id), {
      'status': 'fechada',
      'total': total,
      'formaPagamento': forma,
      'fechadaEm': ts,
      'lancamentoId': lanc.id,
    });
    batch.set(lanc, {
      'tipo': 'receber',
      'descricao': 'O.S. nº ${c['numero']} — ${str(c['clienteNome'])}',
      'categoria': 'Serviços',
      'cliente': str(c['clienteNome']),
      'valor': total,
      'vencimento': ts,
      'status': 'pago',
      'dataPagamento': ts,
      'formaPagamento': forma,
      'origem': 'comanda',
      'refId': id,
      'criadoEm': FieldValue.serverTimestamp(),
    });
    for (final i in itens) {
      final tipo = str(i['tipo']);
      final qtd = toDouble(i['qtd']) <= 0 ? 1.0 : toDouble(i['qtd']);
      final valor = toDouble(i['valor']) * qtd;
      final profId = str(i['profissionalId']);
      if ((tipo == 'servico' || tipo == 'gorjeta') && profId.isNotEmpty) {
        final pct = tipo == 'gorjeta' ? 100.0 : toDouble(profs[profId]?['comissaoPct']);
        batch.set(col('comissoes').doc(), {
          'profissionalId': profId,
          'profissionalNome': str(i['profissionalNome']),
          'descricao': '${str(i['nome'])} — ${str(c['clienteNome'])}',
          'valorBase': valor,
          'pct': pct,
          'valor': double.parse((valor * pct / 100).toStringAsFixed(2)),
          'data': ts,
          'comandaId': id,
          'fechamentoId': null,
        });
      }
      if (tipo == 'servico') {
        final consumos = (servs[str(i['servicoId'])]?['consumos'] as List?) ?? const [];
        for (final cons in consumos.whereType<Map>()) {
          final itemId = str(cons['itemId']);
          final q = toDouble(cons['qtd']) * qtd;
          if (itemId.isEmpty || q <= 0) continue;
          batch.update(col('estoque_itens').doc(itemId), {'quantidade': FieldValue.increment(-q)});
          batch.set(col('estoque_movs').doc(), {
            'itemId': itemId,
            'itemNome': str(cons['nome']),
            'tipo': 'saida',
            'origem': 'consumo',
            'qtd': q,
            'data': ts,
            'obs': 'Baixa automática: ${str(i['nome'])} (O.S. ${c['numero']})',
          });
        }
      }
      if (tipo == 'produto' && str(i['estoqueItemId']).isNotEmpty) {
        batch.update(col('estoque_itens').doc(str(i['estoqueItemId'])), {'quantidade': FieldValue.increment(-qtd)});
        batch.set(col('estoque_movs').doc(), {
          'itemId': str(i['estoqueItemId']),
          'itemNome': str(i['nome']),
          'tipo': 'saida',
          'origem': 'venda',
          'qtd': qtd,
          'data': ts,
          'obs': 'Venda na O.S. ${c['numero']}',
        });
      }
    }
    final agId = str(c['agendamentoId']);
    if (agId.isNotEmpty) {
      batch.update(col('agendamentos').doc(agId), {'status': 'concluido', 'valor': total, 'formaPagamento': forma});
    }
    await batch.commit();
    return total;
  }
}
