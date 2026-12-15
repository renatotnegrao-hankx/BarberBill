import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Cards no topo da Agenda: um por barbeiro, com o próximo atendimento dele
/// (ou o que está acontecendo agora), independente do dia aberto na agenda.
class ProximosAtendimentos extends StatefulWidget {
  final List<Doc> profs;
  final void Function(Doc prof, DateTime? inicio) aoTocar;
  const ProximosAtendimentos({super.key, required this.profs, required this.aoTocar});
  @override
  State<ProximosAtendimentos> createState() => _ProximosAtendimentosState();
}

class _ProximosAtendimentosState extends State<ProximosAtendimentos> {
  // começa na meia-noite de hoje para pegar também o atendimento em andamento
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _agendamentos = agendamentosQ()
      .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(inicioDia(DateTime.now())))
      .orderBy('data')
      .snapshots();

  bool _emAberto(Map<String, dynamic> m, DateTime agora) {
    if (m['tipo'] == 'bloqueio' || m['resposta'] == 'recusado') return false;
    final status = str(m['status']);
    if (status == 'em_atendimento') return true;
    if (status != 'agendado' && status != 'confirmado') return false;
    final fim = toDate(m['fim']) ?? toDate(m['data'])!.add(const Duration(minutes: 30));
    return fim.isAfter(agora);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _agendamentos,
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        final agora = DateTime.now();
        final proximo = <String, Map<String, dynamic>>{};
        for (final d in s.data?.docs ?? <Doc>[]) {
          final m = d.data();
          if (_emAberto(m, agora)) proximo.putIfAbsent(str(m['profissionalId']), () => m);
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Row(children: [
            for (final p in widget.profs) _card(p, proximo[p.id], agora, carregando: !s.hasData),
          ]),
        );
      },
    );
  }

  Widget _card(Doc p, Map<String, dynamic>? ag, DateTime agora, {required bool carregando}) {
    final ini = ag == null ? null : toDate(ag['data']);
    var quando = carregando ? 'Carregando…' : 'Sem horário marcado';
    if (ini != null) {
      final hoje = inicioDia(agora);
      final dia = mesmoDia(ini, hoje)
          ? 'Hoje'
          : mesmoDia(ini, DateTime(hoje.year, hoje.month, hoje.day + 1))
              ? 'Amanhã'
              : '${fmtDiaSemana(ini)} ${fmtDataCurta(ini)}';
      quando = ag!['status'] == 'em_atendimento' || !ini.isAfter(agora) ? 'Agora • ${fmtHora(ini)}' : '$dia • ${fmtHora(ini)}';
    }
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: SizedBox(
        width: 190,
        child: Material(
          color: superficie,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: linhaCor)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.aoTocar(p, ini),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  AvatarProf(p.data(), raio: 14),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(str(p.data()['nome']),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ]),
                const SizedBox(height: 6),
                Text(quando,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ini == null ? textoSuave : douradoTexto)),
                Text(ag == null ? '' : str(ag['clienteNome']),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                Text(ag == null ? '' : str(ag['servicoNome']),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: textoSuave)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
