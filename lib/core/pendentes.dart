import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'agenda_service.dart';
import 'config.dart';
import 'util.dart';
import 'widgets.dart';

/// De onde vêm os agendamentos: uma barbearia (e, para o barbeiro, só os dele).
class FontePendentes {
  final String barbeariaId;
  final String barbeariaNome;
  final String? profissionalId; // null = todos os barbeiros (dono)
  const FontePendentes({required this.barbeariaId, this.barbeariaNome = '', this.profissionalId});
}

/// Agendamento feito pelo cliente que ainda espera o "aceito" ou "recusado".
bool aguardandoResposta(Map<String, dynamic> m, DateTime agora) =>
    m['status'] == 'agendado' &&
    m['confirmado'] != true &&
    str(m['clienteUid']).isNotEmpty &&
    m['origem'] != 'balcao' && // marcado pela própria barbearia: não precisa de aceite

    (toDate(m['data'])?.isAfter(agora) ?? false);

/// Cartão em destaque com os agendamentos aguardando resposta e botões Aceitar / Recusar.
/// Some sozinho quando não há nada pendente.
class PendentesAceite extends StatefulWidget {
  final List<FontePendentes> fontes;
  final String por; // 'barbearia' ou 'barbeiro'
  const PendentesAceite({super.key, required this.fontes, required this.por});

  @override
  State<PendentesAceite> createState() => _PendentesAceiteState();
}

class _PendentesAceiteState extends State<PendentesAceite> {
  final _subs = <StreamSubscription>[];
  final _porFonte = <int, List<(FontePendentes, Doc)>>{};
  final _ocupados = <String>{};
  String _chave = '';

  void _assinar() {
    final chave = widget.fontes.map((f) => '${f.barbeariaId}/${f.profissionalId}').join('|');
    if (chave == _chave) return;
    _chave = chave;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _porFonte.clear();
    final agora = Timestamp.fromDate(DateTime.now());
    for (var i = 0; i < widget.fontes.length; i++) {
      final f = widget.fontes[i];
      Query<Map<String, dynamic>> q = db.collection('barbearias').doc(f.barbeariaId).collection('agendamentos');
      if (f.profissionalId != null) q = q.where('profissionalId', isEqualTo: f.profissionalId);
      q = q.where('data', isGreaterThanOrEqualTo: agora).orderBy('data').limit(300);
      _subs.add(q.snapshots().listen(
            (s) {
              if (mounted) setState(() => _porFonte[i] = [for (final d in s.docs) (f, d)]);
            },
            onError: (_) {},
          ));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _responder(Doc d, bool aceitar) async {
    setState(() => _ocupados.add(d.id));
    try {
      if (aceitar) {
        await AgendaService.responder(d, aceitar: true, por: widget.por);
        if (mounted) aviso(context, 'Agendamento aceito — o cliente foi avisado.');
      } else {
        if (await AgendaService.recusarComMotivo(context, d, por: widget.por) && mounted) {
          aviso(context, 'Agendamento recusado — o cliente foi avisado.');
        }
      }
    } catch (e) {
      if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _ocupados.remove(d.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    _assinar();
    final agora = DateTime.now();
    final itens = [
      for (final l in _porFonte.values)
        for (final (f, d) in l)
          if (aguardandoResposta(d.data(), agora)) (f, d)
    ]..sort((a, b) => toDate(a.$2.data()['data'])!.compareTo(toDate(b.$2.data()['data'])!));
    if (itens.isEmpty) return const SizedBox();
    final variasBarbearias = widget.fontes.map((f) => f.barbeariaId).toSet().length > 1;
    return Padding(
      key: const Key('pendentes-aceite'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Container(
        decoration: BoxDecoration(
          color: tintAmarelo,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: dourado.withValues(alpha: .6)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Row(children: [
              const Icon(Icons.notifications_active, color: dourado),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  itens.length == 1 ? '1 agendamento aguardando sua resposta' : '${itens.length} agendamentos aguardando sua resposta',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                ),
              ),
            ]),
          ),
          for (final (f, d) in itens.take(8)) _linha(f, d, variasBarbearias),
          if (itens.length > 8)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Text('E mais ${itens.length - 8} na agenda.', style: TextStyle(color: textoSuave)),
            ),
          const SizedBox(height: 4),
        ]),
      ),
    );
  }

  Widget _linha(FontePendentes f, Doc d, bool variasBarbearias) {
    final m = d.data();
    final ini = toDate(m['data'])!;
    final ocupado = _ocupados.contains(d.id);
    final detalhes = [
      fmtDataHora(ini),
      if (widget.por == 'barbearia') str(m['profissionalNome']).split(' ').first,
      if (variasBarbearias && f.barbeariaNome.isNotEmpty) f.barbeariaNome,
    ].where((x) => x.isNotEmpty).join(' • ');
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(14)),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 8,
        spacing: 8,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 180, maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('${m['clienteNome']} — ${m['servicoNome']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(detalhes, style: TextStyle(color: textoSuave, fontSize: 13)),
            ]),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: vermelho, side: const BorderSide(color: vermelho)),
              onPressed: ocupado ? null : () => _responder(d, false),
              child: const Text('Recusar'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: verdeOk, foregroundColor: Colors.white),
              onPressed: ocupado ? null : () => _responder(d, true),
              icon: const Icon(Icons.check, size: 18),
              label: const Text('Aceitar'),
            ),
          ]),
        ],
      ),
    );
  }
}
