import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

const _nomesDias = {7: 'Domingo', 1: 'Segunda-feira', 2: 'Terça-feira', 3: 'Quarta-feira', 4: 'Quinta-feira', 5: 'Sexta-feira', 6: 'Sábado'};

/// Horário de trabalho (jornada) de cada barbeiro, com até dois períodos por dia.
class JornadaPage extends StatefulWidget {
  const JornadaPage({super.key});
  @override
  State<JornadaPage> createState() => _JornadaPageState();
}

class _JornadaPageState extends State<JornadaPage> {
  String? _profId;

  Map<String, List<Map<String, String>>> _lerJornada(Map<String, dynamic> prof, AppConfig cfg) {
    final r = <String, List<Map<String, String>>>{};
    for (final dia in _nomesDias.keys) {
      r['$dia'] = [
        for (final (a, b) in periodosDoDia(prof, cfg, dia)) {'ini': minParaHhmm(a), 'fim': minParaHhmm(b)},
      ];
    }
    return r;
  }

  Future<void> _salvar(DocumentReference<Map<String, dynamic>> ref, Map<String, List<Map<String, String>>> j) =>
      ref.update({'jornada': j});

  Future<String?> _hora(String atual) async {
    final m = hhmmParaMin(atual);
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60));
    return t == null ? null : minParaHhmm(t.hour * 60 + t.minute);
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final profs = s.data!.docs.where((d) => d.data()['ativo'] != false).toList();
        if (profs.isEmpty) return const Vazio('Cadastre os barbeiros em Equipe e comissões.', icone: Icons.badge);
        final prof = primeiroOuNulo(profs.where((p) => p.id == _profId)) ?? profs.first;
        final j = _lerJornada(prof.data(), cfg);
        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          SizedBox(
            height: 78,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(6), children: [
              for (final p in profs)
                InkWell(
                  onTap: () => setState(() => _profId = p.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Column(children: [
                      AvatarProf(p.data(), raio: 22, destaque: p.id == prof.id),
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
                        decoration: BoxDecoration(color: p.id == prof.id ? azulMarinho : null, borderRadius: BorderRadius.circular(20)),
                        child: Text(str(p.data()['nome']), style: TextStyle(fontSize: 12, color: p.id == prof.id ? Colors.white : null)),
                      ),
                    ]),
                  ),
                ),
            ]),
          ),
          if (prof.data()['jornada'] == null)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text('Usando o horário padrão da barbearia. Ajuste abaixo para este barbeiro.', style: TextStyle(color: Color(0xFF6B7684))),
            ),
          for (final dia in _nomesDias.keys)
            Container(
              margin: const EdgeInsets.fromLTRB(14, 8, 14, 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE6E9EE)), borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                Checkbox(
                  value: j['$dia']!.isNotEmpty,
                  activeColor: verdeOk,
                  onChanged: (v) {
                    j['$dia'] = v == true ? [{'ini': cfg.abre, 'fim': cfg.fecha}] : [];
                    _salvar(prof.reference, j);
                  },
                ),
                Expanded(child: Text(_nomesDias[dia]!, style: const TextStyle(fontWeight: FontWeight.w700))),
                if (j['$dia']!.isEmpty)
                  const Text('Folga', style: TextStyle(color: Color(0xFF6B7684)))
                else
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    for (var k = 0; k < j['$dia']!.length; k++)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(
                          onPressed: () async {
                            final h = await _hora(j['$dia']![k]['ini']!);
                            if (h == null) return;
                            j['$dia']![k]['ini'] = h;
                            await _salvar(prof.reference, j);
                          },
                          child: Text(j['$dia']![k]['ini']!, style: TextStyle(fontWeight: FontWeight.w700, color: azulMarinho)),
                        ),
                        const Text('até', style: TextStyle(color: Color(0xFF9AA3AD), fontSize: 13)),
                        TextButton(
                          onPressed: () async {
                            final h = await _hora(j['$dia']![k]['fim']!);
                            if (h == null) return;
                            j['$dia']![k]['fim'] = h;
                            await _salvar(prof.reference, j);
                          },
                          child: Text(j['$dia']![k]['fim']!, style: TextStyle(fontWeight: FontWeight.w700, color: azulMarinho)),
                        ),
                        if (k > 0)
                          IconButton(
                            icon: const Icon(Icons.remove, color: vermelho),
                            onPressed: () {
                              j['$dia']!.removeAt(k);
                              _salvar(prof.reference, j);
                            },
                          ),
                      ]),
                    if (j['$dia']!.length < 3)
                      TextButton(
                        onPressed: () {
                          final ult = hhmmParaMin(j['$dia']!.last['fim']!);
                          j['$dia']!.add({'ini': minParaHhmm((ult + 60).clamp(0, 1380).toInt()), 'fim': minParaHhmm((ult + 180).clamp(0, 1439).toInt())});
                          _salvar(prof.reference, j);
                        },
                        child: const Text('+ Período', style: TextStyle(color: verdeOk)),
                      ),
                  ]),
              ]),
            ),
        ]);
      },
    );
  }
}
