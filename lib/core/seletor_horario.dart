import 'package:flutter/material.dart';

import 'agenda_service.dart';
import 'config.dart';
import 'util.dart';

/// Mostra os horários livres como "chips" para tocar.
class SeletorHorario extends StatefulWidget {
  final String profissionalId;
  final DateTime dia;
  final int duracaoMin;
  final DateTime? selecionado;
  final ValueChanged<DateTime> onSelect;
  const SeletorHorario({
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
  Future<List<DateTime>>? _futuro;
  String _chave = '';

  void _carregar(AppConfig cfg) {
    final k = '${widget.profissionalId}|${widget.dia.toIso8601String()}|${widget.duracaoMin}|${cfg.abre}|${cfg.fecha}|${cfg.intervalo}';
    if (k == _chave && _futuro != null) return;
    _chave = k;
    _futuro = AgendaService.horariosLivres(
      cfg: cfg,
      profissionalId: widget.profissionalId,
      dia: widget.dia,
      duracaoMin: widget.duracaoMin,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    _carregar(cfg);
    return FutureBuilder<List<DateTime>>(
      future: _futuro,
      builder: (c, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
        }
        if (s.hasError) return Text('Erro ao buscar horários: ${s.error}');
        final lista = s.data ?? [];
        if (lista.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Sem horários livres neste dia. Escolha outra data ou outro profissional.',
                style: TextStyle(color: Colors.white70)),
          );
        }
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final h in lista)
            Builder(builder: (context) {
              final sel = widget.selecionado != null && widget.selecionado!.isAtSameMomentAs(h);
              return ChoiceChip(
                label: Text(fmtHora(h)),
                labelStyle: TextStyle(color: sel ? Colors.white : null, fontWeight: sel ? FontWeight.w800 : FontWeight.w500),
                selected: sel,
                selectedColor: azulMarinho,
                checkmarkColor: Colors.white,
                side: BorderSide(color: sel ? azulMarinho : const Color(0xFFD6DBE1)),
                onSelected: (_) => widget.onSelect(h),
              );
            }),
        ]);
      },
    );
  }
}
