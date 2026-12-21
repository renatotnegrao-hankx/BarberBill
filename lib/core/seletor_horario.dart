import 'package:flutter/material.dart';

import 'agenda_service.dart';
import 'config.dart';
import 'util.dart';

/// Grade de horários do dia em forma de tabela, separada em Manhã, Tarde e Noite.
/// Livres ficam tocáveis; ocupados (ou que já passaram) aparecem apagados, para o cliente ver o dia inteiro.
class SeletorHorario extends StatefulWidget {
  final String profissionalId;
  final DateTime dia;
  final int duracaoMin;
  final DateTime? selecionado;
  final ValueChanged<DateTime> onSelect;
  final String? ignorarId; // reagendamento: o horário atual do próprio agendamento aparece livre
  const SeletorHorario({
    this.ignorarId,
    super.key,
    required this.profissionalId,
    required this.dia,
    required this.duracaoMin,
    required this.selecionado,
    required this.onSelect,
  });

  @override
  State<SeletorHorario> createState() => _SeletorHorarioState();
}

class _SeletorHorarioState extends State<SeletorHorario> {
  Future<List<(DateTime, bool)>>? _futuro;
  String _chave = '';

  void _carregar(AppConfig cfg) {
    final k = '${widget.profissionalId}|${widget.dia.toIso8601String()}|${widget.duracaoMin}|${cfg.abre}|${cfg.fecha}|${cfg.intervalo}';
    if (k == _chave && _futuro != null) return;
    _chave = k;
    _futuro = AgendaService.gradeHorarios(
      cfg: cfg,
      profissionalId: widget.profissionalId,
      dia: widget.dia,
      duracaoMin: widget.duracaoMin,
      ignorarId: widget.ignorarId,
    );
  }

  Widget _celula((DateTime, bool) h) {
    final (hora, livre) = h;
    final sel = widget.selecionado != null && widget.selecionado!.isAtSameMomentAs(hora);
    final cor = azulMarinho;
    // pílulas no estilo BarberBills: livre com contorno, escolhido cheio na cor de destaque
    return Material(
      color: sel ? cor : (livre ? superficie : superficie2),
      shape: StadiumBorder(side: BorderSide(color: sel ? cor : (livre ? textoSuave.withAlpha(120) : linhaCor), width: sel ? 2 : 1.2)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: livre ? () => widget.onSelect(hora) : null,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              fmtHora(hora),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
                color: sel ? corSobreAcao : (livre ? textoApp : textoSuave.withAlpha(140)),
                decoration: livre ? null : TextDecoration.lineThrough,
              ),
            ),
            if (!livre) Text('ocupado', style: TextStyle(fontSize: 9.5, color: textoSuave.withAlpha(160))),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    _carregar(cfg);
    return FutureBuilder<List<(DateTime, bool)>>(
      future: _futuro,
      builder: (c, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
        }
        if (s.hasError) return Text('Erro ao buscar horários: ${s.error}');
        final grade = s.data ?? const <(DateTime, bool)>[];
        final livres = grade.where((h) => h.$2).length;
        if (grade.isEmpty || livres == 0) {
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: superficie2, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Icon(Icons.event_busy, color: textoSuave),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  grade.isEmpty ? 'O barbeiro não atende neste dia. Escolha outra data.' : 'Todos os horários deste dia já estão ocupados. Escolha outra data ou outro barbeiro.',
                  style: TextStyle(color: textoSuave),
                ),
              ),
            ]),
          );
        }
        final periodos = <(String, IconData, List<(DateTime, bool)>)>[
          ('Manhã', Icons.wb_twilight, grade.where((h) => h.$1.hour < 12).toList()),
          ('Tarde', Icons.wb_sunny_outlined, grade.where((h) => h.$1.hour >= 12 && h.$1.hour < 18).toList()),
          ('Noite', Icons.nights_stay_outlined, grade.where((h) => h.$1.hour >= 18).toList()),
        ].where((p) => p.$3.isNotEmpty).toList();
        return LayoutBuilder(builder: (context, cx) {
          final colunas = (cx.maxWidth / 92).floor().clamp(3, 8);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('$livres horário${livres == 1 ? '' : 's'} livre${livres == 1 ? '' : 's'}', style: TextStyle(color: textoSuave, fontSize: 12.5)),
            for (final (nome, icone, lista) in periodos) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
                child: Row(children: [
                  Icon(icone, size: 17, color: textoSuave),
                  const SizedBox(width: 6),
                  Text(nome, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(width: 6),
                  Text('${lista.where((h) => h.$2).length} livres', style: TextStyle(color: textoSuave, fontSize: 12)),
                ]),
              ),
              GridView.count(
                crossAxisCount: colunas,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 2.3,
                children: [for (final h in lista) _celula(h)],
              ),
            ],
          ]);
        });
      },
    );
  }
}
