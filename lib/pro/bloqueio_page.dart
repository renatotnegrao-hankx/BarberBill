import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

enum _Modo { periodo, dia, dias }

const _motivos = ['Folga', 'Férias', 'Consulta médica', 'Curso', 'Compromisso pessoal', 'Outro'];

/// Bloqueio da agenda do barbeiro: um período do dia, um dia inteiro ou vários dias.
/// Os horários bloqueados somem do app do cliente e aparecem cinza na agenda.
class BloqueioAgendaPage extends StatefulWidget {
  final String? profissionalId;
  final DateTime? dia;
  const BloqueioAgendaPage({super.key, this.profissionalId, this.dia});
  @override
  State<BloqueioAgendaPage> createState() => _BloqueioAgendaPageState();
}

class _BloqueioAgendaPageState extends State<BloqueioAgendaPage> {
  late String? _profId = widget.profissionalId;
  _Modo _modo = _Modo.periodo;
  late DateTime _de = inicioDia(widget.dia ?? DateTime.now());
  late DateTime _ate = _de;
  TimeOfDay _ini = const TimeOfDay(hour: 12, minute: 0);
  TimeOfDay _fim = const TimeOfDay(hour: 14, minute: 0);
  String _motivo = 'Folga';
  final _obs = TextEditingController();
  bool _salvando = false;

  Future<void> _hora(bool inicio) async {
    final t = await showTimePicker(context: context, initialTime: inicio ? _ini : _fim);
    if (t == null) return;
    setState(() {
      if (inicio) {
        _ini = t;
      } else {
        _fim = t;
      }
    });
  }

  /// Intervalos (início, fim) que serão bloqueados, um por dia.
  List<(DateTime, DateTime)> _intervalos() {
    DateTime em(DateTime d, TimeOfDay t) => DateTime(d.year, d.month, d.day, t.hour, t.minute);
    switch (_modo) {
      case _Modo.periodo:
        return [(em(_de, _ini), em(_de, _fim))];
      case _Modo.dia:
        return [(_de, _de.add(const Duration(hours: 23, minutes: 59)))];
      case _Modo.dias:
        final r = <(DateTime, DateTime)>[];
        for (var d = _de; !d.isAfter(_ate); d = DateTime(d.year, d.month, d.day + 1)) {
          r.add((d, d.add(const Duration(hours: 23, minutes: 59))));
        }
        return r;
    }
  }

  Future<void> _bloquear(List<Doc> profs) async {
    final prof = primeiroOuNulo(profs.where((p) => p.id == _profId));
    if (prof == null) return aviso(context, 'Escolha o barbeiro.');
    final lista = _intervalos();
    if (_modo == _Modo.periodo && !lista.first.$2.isAfter(lista.first.$1)) {
      return aviso(context, 'O horário final precisa ser depois do inicial.');
    }
    if (_modo == _Modo.dias && _ate.isBefore(_de)) return aviso(context, 'A data final precisa ser depois da inicial.');
    if (lista.length > 90) return aviso(context, 'Bloqueie no máximo 90 dias por vez.');

    // Avisa se já existem atendimentos marcados no período
    final existentes = await agendamentosQ()
        .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(inicioDia(lista.first.$1)))
        .where('data', isLessThan: Timestamp.fromDate(inicioDia(lista.last.$1).add(const Duration(days: 1))))
        .get();
    final conflitos = existentes.docs.where((d) {
      final m = d.data();
      if (m['profissionalId'] != prof.id || m['status'] != 'agendado' || m['tipo'] == 'bloqueio') return false;
      final ini = toDate(m['data'])!;
      final fim = toDate(m['fim']) ?? ini.add(const Duration(minutes: 30));
      return lista.any((b) => ini.isBefore(b.$2) && fim.isAfter(b.$1));
    }).toList();
    if (!mounted) return;
    final nomeProf = str(prof.data()['nome']);
    final resumo = switch (_modo) {
      _Modo.periodo => '${fmtData(_de)}, das ${_ini.format(context)} às ${_fim.format(context)}',
      _Modo.dia => 'o dia ${fmtData(_de)} inteiro',
      _Modo.dias => 'de ${fmtData(_de)} a ${fmtData(_ate)} (${lista.length} dias)',
    };
    final ok = await confirmar(
      context,
      'Bloquear a agenda de $nomeProf em $resumo?\nMotivo: $_motivo'
      '${conflitos.isEmpty ? '' : '\n\nAtenção: já há ${conflitos.length} atendimento(s) marcado(s) nesse período. '
          'Eles continuam na agenda — remarque ou cancele na Agenda.'}',
      ok: 'Bloquear',
    );
    if (!ok) return;
    setState(() => _salvando = true);
    try {
      final grupo = col('agendamentos').doc().id;
      final batch = db.batch();
      for (final (ini, fim) in lista) {
        final ref = col('agendamentos').doc();
        batch.set(ref, {
          'data': Timestamp.fromDate(ini),
          'fim': Timestamp.fromDate(fim),
          'tipo': 'bloqueio',
          'clienteUid': null,
          'clienteNome': 'Agenda bloqueada',
          'clienteTelefone': '',
          'servicoId': '',
          'servicoNome': _motivo,
          'duracaoMin': fim.difference(ini).inMinutes,
          'valor': 0,
          'profissionalId': prof.id,
          'profissionalNome': nomeProf,
          'status': 'agendado',
          'obs': _obs.text.trim(),
          'origem': 'bloqueio',
          'grupoBloqueio': grupo,
          'criadoEm': FieldValue.serverTimestamp(),
        });
        batch.set(col('ocupados').doc(ref.id), {
          'inicio': Timestamp.fromDate(ini),
          'fim': Timestamp.fromDate(fim),
          'profissionalId': prof.id,
          'clienteUid': null,
          'tipo': 'bloqueio', // as regras deixam a equipe criar/apagar só os horários de bloqueio
        });
      }
      await batch.commit();
      if (mounted) aviso(context, 'Agenda de $nomeProf bloqueada.');
    } catch (e) {
      if (mounted) aviso(context, 'Erro ao bloquear: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _desbloquear(List<Doc> grupo) async {
    if (!await confirmar(context, 'Desbloquear este período?', ok: 'Desbloquear')) return;
    final batch = db.batch();
    for (final d in grupo) {
      batch.update(d.reference, {'status': 'cancelado'});
      batch.delete(col('ocupados').doc(d.id));
    }
    await batch.commit();
    if (mounted) aviso(context, 'Agenda liberada.');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, ps) {
        final profs = (ps.data?.docs ?? <Doc>[]).where(profVisivel).toList();
        if (ps.hasData && profs.isEmpty) return const Vazio('Cadastre os barbeiros em Equipe e comissões.', icone: Icons.badge);
        if (_profId == null && profs.isNotEmpty) _profId = profs.first.id;
        return ListView(padding: paddingFormulario(context), children: [
          const Text('Barbeiro', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          SizedBox(
            height: 80,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final p in profs)
                InkWell(
                  onTap: () => setState(() => _profId = p.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(children: [
                      AvatarProf(p.data(), raio: 24, destaque: p.id == _profId),
                      const SizedBox(height: 4),
                      Text(str(p.data()['nome']),
                          style: TextStyle(fontWeight: p.id == _profId ? FontWeight.w800 : FontWeight.w400, fontSize: 13)),
                    ]),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 10),
          SegmentedButton<_Modo>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _Modo.periodo, label: Text('Período'), icon: Icon(Icons.schedule)),
              ButtonSegment(value: _Modo.dia, label: Text('Dia inteiro'), icon: Icon(Icons.today)),
              ButtonSegment(value: _Modo.dias, label: Text('Vários dias'), icon: Icon(Icons.date_range)),
            ],
            selected: {_modo},
            onSelectionChanged: (v) => setState(() => _modo = v.first),
          ),
          espaco,
          if (_modo == _Modo.dias)
            Row(children: [
              Expanded(child: CampoData(rotulo: 'De', data: _de, onChanged: (d) => setState(() {
                    _de = inicioDia(d);
                    if (_ate.isBefore(_de)) _ate = _de;
                  }))),
              const SizedBox(width: 8),
              Expanded(child: CampoData(rotulo: 'Até', data: _ate, onChanged: (d) => setState(() => _ate = inicioDia(d)))),
            ])
          else
            CampoData(rotulo: 'Data', data: _de, onChanged: (d) => setState(() => _de = inicioDia(d))),
          if (_modo == _Modo.periodo) ...[
            espaco,
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _hora(true),
                  icon: const Icon(Icons.schedule),
                  label: Text('Das ${_ini.format(context)}'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _hora(false),
                  icon: const Icon(Icons.schedule),
                  label: Text('Até ${_fim.format(context)}'),
                ),
              ),
            ]),
          ],
          espaco,
          const Text('Motivo', style: TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final m in _motivos)
              ChoiceChip(
                label: Text(m),
                selected: _motivo == m,
                selectedColor: azulMarinho,
                checkmarkColor: corSobreAcao,
                labelStyle: TextStyle(color: _motivo == m ? corSobreAcao : null),
                onSelected: (_) => setState(() => _motivo = m),
              ),
          ]),
          espaco,
          TextField(controller: _obs, decoration: rotulo('Observação (opcional)')),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _salvando ? null : () => _bloquear(profs),
            icon: const Icon(Icons.block),
            label: const Text('Bloquear agenda'),
          ),
          const SizedBox(height: 20),
          const Secao('Bloqueios futuros'),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: agendamentosQ()
                .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(inicioDia(DateTime.now())))
                .snapshots(),
            builder: (c, s) {
              if (s.hasError) return ErroTela(s.error);
              final docs = (s.data?.docs ?? <Doc>[])
                  .where((d) => d.data()['tipo'] == 'bloqueio' && d.data()['status'] == 'agendado')
                  .toList()
                ..sort((a, b) => toDate(a.data()['data'])!.compareTo(toDate(b.data()['data'])!));
              final grupos = <String, List<Doc>>{};
              for (final d in docs) {
                grupos.putIfAbsent(str(d.data()['grupoBloqueio']).isEmpty ? d.id : str(d.data()['grupoBloqueio']), () => []).add(d);
              }
              if (grupos.isEmpty) {
                return Padding(padding: EdgeInsets.all(16), child: Text('Nenhum bloqueio marcado.', style: TextStyle(color: textoSuave)));
              }
              return Column(children: [
                for (final g in grupos.values)
                  Builder(builder: (context) {
                    final m = g.first.data();
                    final ini = toDate(m['data'])!;
                    final fimUlt = toDate(g.last.data()['fim']) ?? toDate(g.last.data()['data'])!;
                    final diaInteiro = toInt(m['duracaoMin']) >= 23 * 60;
                    final quando = g.length > 1
                        ? '${fmtData(ini)} a ${fmtData(fimUlt)} (${g.length} dias)'
                        : diaInteiro
                            ? '${fmtData(ini)} — dia inteiro'
                            : '${fmtData(ini)} — ${fmtHora(ini)} às ${fmtHora(toDate(m['fim']) ?? ini)}';
                    return LinhaBorda(
                      cor: const Color(0xFF9AA3AD),
                      titulo: '${m['profissionalNome']} • ${m['servicoNome']}',
                      subtitulo: '$quando${str(m['obs']).isEmpty ? '' : '\n${m['obs']}'}',
                      trailing: TextButton(onPressed: () => _desbloquear(g), child: const Text('Desbloquear')),
                    );
                  }),
              ]);
            },
          ),
        ]);
      },
    );
  }
}
