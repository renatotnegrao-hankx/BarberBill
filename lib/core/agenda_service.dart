import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'config.dart';
import 'pacotes_service.dart';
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

/// Travas de horário: um documento por barbeiro a cada 5 minutos ocupados.
/// O banco recusa criar uma trava que já existe, então dois agendamentos não
/// conseguem ocupar o mesmo horário do mesmo barbeiro — nem em gravações simultâneas.
const minutosTrava = 5;
List<String> travasDe(String profissionalId, DateTime inicio, DateTime fim) {
  final passo = minutosTrava * 60000;
  final a = inicio.millisecondsSinceEpoch ~/ passo;
  final b = (fim.millisecondsSinceEpoch - 1) ~/ passo;
  return [for (var i = a; i <= b; i++) '${profissionalId}_$i'];
}

/// Situações de um agendamento.
const statusAgendamento = {
  'agendado': 'Aguardando confirmação',
  'confirmado': 'Confirmado',
  'em_atendimento': 'Em atendimento',
  'concluido': 'Concluído',
  'cancelado': 'Cancelado',
  'recusado': 'Recusado pelo barbeiro',
  'faltou': 'Não compareceu',
};

/// Regras de agenda, comanda e caixa compartilhadas entre o app Pro e o app do cliente.
class AgendaService {
  static String erroAmigavel(Object e) {
    final t = e.toString();
    if (t.contains('permission-denied') || t.contains('PERMISSION_DENIED')) {
      return 'Esse horário acabou de ser ocupado ou não pode ser alterado. Escolha outro horário.';
    }
    return t;
  }

  /// Horários livres de um profissional num dia, respeitando a jornada e os horários já ocupados.
  static Future<List<DateTime>> horariosLivres({
    required AppConfig cfg,
    required String profissionalId,
    required DateTime dia,
    required int duracaoMin,
    String? ignorarId, // reagendamento: o próprio horário antigo não conta como ocupado
  }) async =>
      [
        for (final (h, livre) in await gradeHorarios(cfg: cfg, profissionalId: profissionalId, dia: dia, duracaoMin: duracaoMin, ignorarId: ignorarId))
          if (livre) h
      ];

  /// Todos os horários do expediente do barbeiro no dia, com a marca de livre (false = ocupado ou já passou).
  static Future<List<(DateTime, bool)>> gradeHorarios({
    required AppConfig cfg,
    required String profissionalId,
    required DateTime dia,
    required int duracaoMin,
    String? ignorarId,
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
        .where((d) => d.data()['profissionalId'] == profissionalId && d.id != ignorarId)
        .map((d) => (toDate(d.data()['inicio'])!, toDate(d.data()['fim'])!))
        .toList();
    final agora = DateTime.now();
    final grade = <(DateTime, bool)>[];
    for (final (a, b) in periodos) {
      for (var m = a; m + duracaoMin <= b; m += cfg.intervalo) {
        final s = ini.add(Duration(minutes: m));
        final e = s.add(Duration(minutes: duracaoMin));
        grade.add((s, !s.isBefore(agora) && !ocupados.any((o) => s.isBefore(o.$2) && e.isAfter(o.$1))));
      }
    }
    return grade;
  }

  /// O cliente já tem outro atendimento que se sobrepõe a [inicio]–[fim]?
  /// O próprio cliente consulta em TODAS as barbearias (as regras liberam só os agendamentos dele);
  /// a barbearia, ao agendar para um cliente do app, confere os horários dele nela mesma.
  static Future<bool> clienteOcupado(String clienteUid, DateTime inicio, DateTime fim, {String? ignorarId}) async {
    const inativos = {'cancelado', 'recusado', 'nao_compareceu', 'faltou', 'concluido'};
    final Query<Map<String, dynamic>> q = clienteUid == auth.currentUser?.uid
        ? db.collectionGroup('agendamentos').where('clienteUid', isEqualTo: clienteUid)
        : col('agendamentos').where('clienteUid', isEqualTo: clienteUid);
    try {
      final docs = (await q.get()).docs;
      return docs.any((d) {
        final m = d.data();
        if (d.id == ignorarId || m['tipo'] == 'bloqueio' || inativos.contains(str(m['status'])) || m['resposta'] == 'recusado') return false;
        final a = toDate(m['data']), b = toDate(m['fim']) ?? a?.add(Duration(minutes: toInt(m['duracaoMin']) <= 0 ? 30 : toInt(m['duracaoMin'])));
        if (a == null || b == null) return false;
        return inicio.isBefore(b) && fim.isAfter(a);
      });
    } catch (_) {
      return false; // sem permissão/sem conexão: não impede (a trava por barbeiro continua valendo)
    }
  }

  /// Cria o agendamento (ou um bloqueio de agenda) e reserva o horário.
  static Future<String> criar({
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
    bool pagamentoExigido = false, // barbearia exige pagamento antecipado pelo app
    String clienteEmail = '', // e-mail do cadastro: liga o atendimento aos créditos de pacote
    String? clienteId, // cadastro do cliente na barbearia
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
      // O mesmo cliente não pode ter dois horários ao mesmo tempo (com outro barbeiro ou em outra barbearia).
      if (str(clienteUid).isNotEmpty && await clienteOcupado(str(clienteUid), inicio, fim, ignorarId: ignorarId)) {
        throw clienteUid == auth.currentUser?.uid
            ? 'Você já tem um agendamento para esse horário.'
            : 'Este cliente já tem um agendamento nesse horário.';
      }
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
      if (!bloqueio && clienteUid != null && clienteUid == auth.currentUser?.uid && str(auth.currentUser?.email).isNotEmpty)
        'clienteEmail': auth.currentUser!.email!.toLowerCase()
      else if (!bloqueio && clienteEmail.trim().isNotEmpty)
        'clienteEmail': clienteEmail.trim().toLowerCase(),
      if (!bloqueio && clienteId != null) 'clienteId': clienteId,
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
      if (pagamentoExigido) 'pagamentoExigido': true,
    });
    batch.set(col('ocupados').doc(ref.id), {
      'inicio': Timestamp.fromDate(inicio),
      'fim': Timestamp.fromDate(fim),
      'profissionalId': profissionalId,
      'clienteUid': clienteUid,
    });
    for (final t in travasDe(profissionalId, inicio, fim)) {
      batch.set(col('travas').doc(t), {'agendamentoId': ref.id, 'profissionalId': profissionalId, 'clienteUid': clienteUid});
    }
    try {
      await batch.commit();
    } catch (e) {
      throw erroAmigavel(e);
    }
    return ref.id;
  }

  /// O barbeiro (ou a barbearia) responde a um agendamento feito pelo cliente: aceita ou recusa.
  /// O cliente recebe o aviso no app (campo "avisoCliente") e, no Android, uma notificação (servidor).
  /// Recusar libera o horário (ocupados e travas) e o agendamento fica no histórico como "recusado".
  static Future<void> responder(Doc ag, {required bool aceitar, String motivo = '', String por = 'barbeiro'}) async {
    final m = ag.data();
    final barbearia = ag.reference.parent.parent!;
    final agora = Timestamp.now();
    final batch = db.batch();
    if (aceitar) {
      batch.update(ag.reference, {
        'confirmado': true,
        'resposta': 'aceito',
        'respondidoEm': FieldValue.serverTimestamp(),
        'respondidoPor': por,
        'avisoCliente': m['clienteUid'] != null,
        'historico': FieldValue.arrayUnion([
          {'acao': 'aceito', 'por': por, 'em': agora}
        ]),
      });
    } else {
      batch.update(ag.reference, {
        'status': 'recusado',
        'confirmado': false,
        'resposta': 'recusado',
        'motivoRecusa': motivo,
        'respondidoEm': FieldValue.serverTimestamp(),
        'respondidoPor': por,
        'avisoCliente': m['clienteUid'] != null,
        'historico': FieldValue.arrayUnion([
          {'acao': 'recusado', 'por': por, 'motivo': motivo, 'em': agora}
        ]),
      });
      batch.delete(barbearia.collection('ocupados').doc(ag.id));
      final ini = toDate(m['data']), fim = toDate(m['fim']);
      if (ini != null && fim != null) {
        for (final t in travasDe(str(m['profissionalId']), ini, fim)) {
          batch.delete(barbearia.collection('travas').doc(t));
        }
      }
    }
    try {
      await batch.commit();
    } catch (e) {
      throw erroAmigavel(e);
    }
  }

  /// Pergunta o motivo e recusa (o motivo aparece para o cliente).
  static Future<bool> recusarComMotivo(BuildContext context, Doc ag, {String por = 'barbeiro'}) async {
    final ctl = TextEditingController();
    String escolha = 'Horário indisponível';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Recusar agendamento'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${ag.data()['clienteNome']} recebe um aviso com o motivo. O horário fica livre.'),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final t in const ['Horário indisponível', 'Imprevisto pessoal', 'Serviço não realizado por mim', 'Outro'])
                ChoiceChip(label: Text(t), selected: escolha == t, onSelected: (_) => setS(() => escolha = t)),
            ]),
            if (escolha == 'Outro') TextField(controller: ctl, decoration: const InputDecoration(labelText: 'Motivo')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Recusar')),
          ],
        ),
      ),
    );
    if (ok != true) return false;
    await responder(ag, aceitar: false, motivo: escolha == 'Outro' ? ctl.text.trim() : escolha, por: por);
    return true;
  }

  /// Cancela: guarda quando e por quem, libera o horário e mantém o registro para a barbearia.
  /// Cancelado pelo próprio cliente: some das telas do cliente, como se nunca tivesse sido agendado
  /// (veja [ocultoDoCliente]); a barbearia continua vendo o cancelamento.
  static Future<void> cancelar(String id, {String por = 'barbearia'}) async {
    final ref = col('agendamentos').doc(id);
    final m = (await ref.get()).data() ?? {};
    final batch = db.batch();
    batch.update(ref, {
      'status': 'cancelado',
      'canceladoEm': FieldValue.serverTimestamp(),
      'canceladoPor': por,
      'historico': FieldValue.arrayUnion([
        {'acao': 'cancelado', 'por': por, 'em': Timestamp.now()}
      ]),
    });
    batch.delete(col('ocupados').doc(id));
    final ini = toDate(m['data']), fim = toDate(m['fim']);
    if (ini != null && fim != null) {
      for (final t in travasDe(str(m['profissionalId']), ini, fim)) {
        batch.delete(col('travas').doc(t));
      }
    }
    try {
      await batch.commit();
    } catch (e) {
      throw erroAmigavel(e);
    }
  }

  /// Reagenda o mesmo atendimento (não cria outro): troca horário e, se for a barbearia, também barbeiro/serviço.
  /// Libera as travas antigas e cria as novas na mesma gravação; se o horário novo estiver ocupado, nada muda.
  static Future<void> reagendar(
    Doc ag, {
    required DateTime inicio,
    String por = 'cliente',
    String? profissionalId,
    String? profissionalNome,
    Map<String, dynamic>? servico,
    String? servicoId,
    String? clienteNome,
    String? clienteTelefone,
    String clienteEmail = '',
    String? clienteId,
  }) async {
    final m = ag.data();
    final antIni = toDate(m['data'])!, antFim = toDate(m['fim'])!;
    final antProf = str(m['profissionalId']);
    final prof = profissionalId ?? antProf;
    final dur = servico != null
        ? (toInt(servico['duracaoMin']) <= 0 ? 30 : toInt(servico['duracaoMin']))
        : antFim.difference(antIni).inMinutes;
    final fim = inicio.add(Duration(minutes: dur));
    if (str(m['clienteUid']).isNotEmpty && await clienteOcupado(str(m['clienteUid']), inicio, fim, ignorarId: ag.id)) {
      throw m['clienteUid'] == auth.currentUser?.uid
          ? 'Você já tem um agendamento para esse horário.'
          : 'Este cliente já tem um agendamento nesse horário.';
    }
    final antigas = travasDe(antProf, antIni, antFim).toSet();
    final novas = travasDe(prof, inicio, fim).toSet();
    final batch = db.batch();
    batch.update(ag.reference, {
      'data': Timestamp.fromDate(inicio),
      'fim': Timestamp.fromDate(fim),
      'reagendadoEm': FieldValue.serverTimestamp(),
      'confirmado': false,
      'historico': FieldValue.arrayUnion([
        {'acao': 'reagendado', 'por': por, 'de': Timestamp.fromDate(antIni), 'para': Timestamp.fromDate(inicio), 'em': Timestamp.now()}
      ]),
      if (prof != antProf) 'profissionalId': prof,
      if (profissionalNome != null) 'profissionalNome': profissionalNome,
      if (servico != null) ...{
        'servicoId': servicoId,
        'servicoNome': str(servico['nome']),
        'duracaoMin': dur,
        'valor': toDouble(servico['preco']),
      },
      if (clienteNome != null) 'clienteNome': clienteNome,
      if (clienteTelefone != null) 'clienteTelefone': clienteTelefone,
      if (clienteEmail.isNotEmpty) 'clienteEmail': clienteEmail,
      if (clienteId != null) 'clienteId': clienteId,
    });
    batch.set(col('ocupados').doc(ag.id), {
      'inicio': Timestamp.fromDate(inicio),
      'fim': Timestamp.fromDate(fim),
      'profissionalId': prof,
      'clienteUid': m['clienteUid'],
    });
    for (final t in antigas.difference(novas)) {
      batch.delete(col('travas').doc(t));
    }
    for (final t in novas.difference(antigas)) {
      batch.set(col('travas').doc(t), {'agendamentoId': ag.id, 'profissionalId': prof, 'clienteUid': m['clienteUid']});
    }
    try {
      await batch.commit();
    } catch (e) {
      throw erroAmigavel(e);
    }
  }

  /// Barbearia/barbeiro mudam a situação: confirmado, em atendimento, não compareceu.
  static Future<void> mudarStatus(Doc ag, String status) async {
    final dados = <String, dynamic>{
      'historico': FieldValue.arrayUnion([
        {'acao': status, 'em': Timestamp.now()}
      ]),
    };
    if (status == 'confirmado') {
      dados['confirmado'] = true;
      dados['confirmadoEm'] = FieldValue.serverTimestamp();
    } else {
      dados['status'] = status;
    }
    await ag.reference.update(dados);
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
    // cliente com crédito de pacote para este serviço: o atendimento já entra como "Crédito de pacote — serviço" (R$ 0);
    // sem crédito (ou créditos acabaram), cobra o preço normal
    final credito = ag == null
        ? null
        : await PacotesService.creditoPara(
            clienteUid: str(ag['clienteUid']),
            clienteEmail: str(ag['clienteEmail']),
            clienteId: str(ag['clienteId']),
            clienteNome: str(ag['clienteNome']),
            servicoId: str(ag['servicoId']),
            servicoNome: str(ag['servicoNome']),
          ).catchError((_) => null);
    if (ag != null && credito != null) {
      itens.add({
        ...PacotesService.itemCredito(credito.$1, credito.$2, profissionalId: str(ag['profissionalId']), profissionalNome: str(ag['profissionalNome'])),
        'k': DateTime.now().microsecondsSinceEpoch,
      });
    } else if (ag != null) {
      itens.add({
        'tipo': 'servico',
        'nome': str(ag['servicoNome']),
        'valor': toDouble(ag['valor']),
        'qtd': 1,
        'servicoId': str(ag['servicoId']),
        'profissionalId': str(ag['profissionalId']),
        'profissionalNome': str(ag['profissionalNome']),
        'desconto': 0.0,
        'k': DateTime.now().microsecondsSinceEpoch,
      });
    }
    final ref = await col('comandas').add({
      'profissionalId': ag != null ? str(ag['profissionalId']) : null,
      'profissionalNome': ag != null ? str(ag['profissionalNome']) : '',
      'criadoPor': str(auth.currentUser?.email),
      'numero': numero,
      'clienteNome': ag != null ? str(ag['clienteNome']) : clienteNome,
      'clienteUid': ag?['clienteUid'],
      if (str(ag?['clienteEmail']).isNotEmpty) 'clienteEmail': str(ag?['clienteEmail']),
      if (str(ag?['clienteId']).isNotEmpty) 'clienteId': str(ag?['clienteId']),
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
}

/// Agendamento que o próprio cliente cancelou: não aparece em nenhuma tela do cliente
/// (nem em "Próximos", nem no histórico, nem nos avisos).
bool ocultoDoCliente(Map<String, dynamic> m) => m['status'] == 'cancelado' && m['canceladoPor'] == 'cliente';
