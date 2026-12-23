import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../chat/chat_pages.dart';
import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'agenda_pro.dart' show NovoAgendamentoProPage;
import 'comandas_page.dart';

/// Agenda da equipe: uma coluna por barbeiro (dia) ou uma coluna por dia com faixas por barbeiro (semana).
/// Horários alinhados na vertical; rolagem lateral quando há muitos barbeiros.
class AgendaEquipeView extends StatefulWidget {
  final List<Doc> profs; // já filtrados (o barbeiro só recebe ele mesmo)
  final DateTime dia;
  final bool semana;
  final ValueChanged<DateTime> aoAbrirDia; // na semana, tocar no dia abre a visão diária
  const AgendaEquipeView({super.key, required this.profs, required this.dia, required this.semana, required this.aoAbrirDia});
  @override
  State<AgendaEquipeView> createState() => _AgendaEquipeViewState();
}

/// Mostrar agendamentos cancelados na grade (esmaecidos).
final verCanceladosAgenda = ValueNotifier<bool>(false);

const _px = 72.0; // altura de 1 hora
const _gutter = 52.0;

enum StatusAg { agendado, confirmado, emAtendimento, concluido, cancelado, faltou, bloqueio }

StatusAg statusDe(Map<String, dynamic> m) {
  if (m['tipo'] == 'bloqueio') return StatusAg.bloqueio;
  return switch (str(m['status'])) {
    'concluido' => StatusAg.concluido,
    'cancelado' || 'recusado' => StatusAg.cancelado,
    'faltou' => StatusAg.faltou,
    'em_atendimento' => StatusAg.emAtendimento,
    _ => m['confirmado'] == true ? StatusAg.confirmado : StatusAg.agendado,
  };
}

/// Ocupa o horário? (cancelado e "não compareceu" liberam a grade)
bool ocupaHorario(Map<String, dynamic> m) => !const ['cancelado', 'faltou', 'recusado'].contains(str(m['status']));

(Color fundo, Color borda, String nome) estiloStatus(StatusAg s) => switch (s) {
      StatusAg.agendado => (tintAmarelo, dourado, 'Aguardando aceite'),
      StatusAg.confirmado => (tintVerde, verdeOk, 'Confirmado'),
      StatusAg.emAtendimento => (tintAzul, const Color(0xFF3B82F6), 'Em atendimento'),
      StatusAg.concluido => (superficie2, textoSuave, 'Concluído'),
      StatusAg.cancelado => (superficie2, vermelho, 'Cancelado'),
      StatusAg.faltou => (tintVermelho, const Color(0xFFB45309), 'Não compareceu'),
      StatusAg.bloqueio => (linhaCor, textoSuave, 'Bloqueado'),
    };

/// Ações de um agendamento: Comanda, remarcar, cancelar e conversar (o barbeiro só consulta e desbloqueia os próprios horários).
Future<void> acoesAgendamento(BuildContext context, Doc d) async {
  final m = d.data();
  final bloqueio = m['tipo'] == 'bloqueio';
  final ini = toDate(m['data'])!;
  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text(bloqueio ? 'Agenda bloqueada — ${m['servicoNome']}' : '${m['servicoNome']} — ${m['clienteNome']}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${fmtDataHora(ini)} • ${m['profissionalNome']}'
              '${bloqueio ? '' : ' • ${toInt(m['duracaoMin'])} min • ${brl(toDouble(m['valor']))}'}'
              '\nStatus: ${estiloStatus(statusDe(m)).$3}'
              '${str(m['clienteTelefone']).isEmpty ? '' : '\nTel: ${m['clienteTelefone']}'}'),
          isThreeLine: true,
        ),
        if (!bloqueio && m['status'] == 'agendado' && !souBarbeiroApp)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(spacing: 8, children: [
              if (m['confirmado'] != true)
                ActionChip(
                  avatar: const Icon(Icons.check_circle_outline, size: 18, color: verdeOk),
                  label: Text(m['clienteUid'] != null ? 'Aceitar' : 'Confirmar'),
                  onPressed: () {
                    Navigator.pop(c);
                    AgendaService.responder(d, aceitar: true, por: 'barbearia');
                  },
                ),
              if (m['confirmado'] != true && m['clienteUid'] != null && ini.isAfter(DateTime.now()))
                ActionChip(
                  avatar: const Icon(Icons.block, size: 18, color: vermelho),
                  label: const Text('Recusar'),
                  onPressed: () async {
                    Navigator.pop(c);
                    await AgendaService.recusarComMotivo(context, d, por: 'barbearia');
                  },
                ),
              ActionChip(
                avatar: const Icon(Icons.content_cut, size: 18, color: Color(0xFF3B82F6)),
                label: const Text('Em atendimento'),
                onPressed: () {
                  Navigator.pop(c);
                  AgendaService.mudarStatus(d, 'em_atendimento');
                },
              ),
              ActionChip(
                avatar: const Icon(Icons.person_off_outlined, size: 18, color: Color(0xFFB45309)),
                label: const Text('Não compareceu'),
                onPressed: () async {
                  Navigator.pop(c);
                  if (await confirmar(context, 'Marcar que ${m['clienteNome']} não compareceu?')) {
                    await AgendaService.mudarStatus(d, 'faltou');
                  }
                },
              ),
            ]),
          ),
        if (!bloqueio && (m['status'] == 'agendado' || m['status'] == 'em_atendimento') && !souBarbeiroApp)
          ListTile(
            leading: Icon(Icons.receipt_long, color: douradoTexto),
            title: Text(str(m['comandaId']).isEmpty ? 'Abrir comanda' : 'Ver comanda'),
            onTap: () async {
              Navigator.pop(c);
              var cid = str(m['comandaId']);
              if (cid.isEmpty) cid = await AgendaService.abrirComanda(agendamentoId: d.id, ag: m);
              if (context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: cid)));
            },
          ),
        if (!bloqueio && m['status'] == 'agendado' && !souBarbeiroApp)
          ListTile(
            leading: Icon(Icons.edit_calendar, color: douradoTexto),
            title: const Text('Remarcar / alterar'),
            onTap: () {
              Navigator.pop(c);
              Navigator.push(context, MaterialPageRoute(
                builder: (_) => NovoAgendamentoProPage(dia: inicioDia(ini), profissionalId: str(m['profissionalId']), remarcar: d),
              ));
            },
          ),
        if (m['status'] == 'agendado' && (bloqueio || !souBarbeiroApp))
          ListTile(
            leading: const Icon(Icons.event_busy, color: vermelho),
            title: Text(bloqueio ? 'Desbloquear horário' : 'Cancelar agendamento'),
            onTap: () async {
              Navigator.pop(c);
              if (await confirmar(context, bloqueio ? 'Desbloquear este horário?' : 'Cancelar este agendamento?')) {
                try {
                  await AgendaService.cancelar(d.id, por: souBarbeiroApp ? 'barbeiro' : 'barbearia');
                } catch (e) {
                  if (context.mounted) aviso(context, '$e');
                }
              }
            },
          ),
        if (str(m['clienteUid']).isNotEmpty && !souBarbeiroApp)
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('Conversar com o cliente'),
            onTap: () {
              Navigator.pop(c);
              Navigator.push(context, MaterialPageRoute(
                builder: (_) => ChatPage(clienteUid: str(m['clienteUid']), titulo: str(m['clienteNome']), souAdmin: true),
              ));
            },
          ),
      ]),
    ),
  );
}

/// Legenda de cores dos status.
class LegendaStatus extends StatelessWidget {
  const LegendaStatus({super.key});
  @override
  Widget build(BuildContext context) => Wrap(spacing: 12, runSpacing: 4, children: [
        for (final s in StatusAg.values)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: estiloStatus(s).$1,
                border: Border(left: BorderSide(color: estiloStatus(s).$2, width: 3)),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 4),
            Text(estiloStatus(s).$3, style: TextStyle(fontSize: 12, color: textoSuave)),
          ]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(border: Border.all(color: verdeOk), borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(width: 4),
          Text(souBarbeiroApp ? 'Livre' : 'Livre (toque para agendar)', style: TextStyle(fontSize: 12, color: textoSuave)),
        ]),
        ValueListenableBuilder<bool>(
          valueListenable: verCanceladosAgenda,
          builder: (context, v, _) => InkWell(
            onTap: () => verCanceladosAgenda.value = !v,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(v ? Icons.check_box : Icons.check_box_outline_blank, size: 15, color: textoSuave),
              const SizedBox(width: 3),
              Text('Mostrar cancelados', style: TextStyle(fontSize: 12, color: textoSuave)),
            ]),
          ),
        ),
      ]);
}

class _AgendaEquipeViewState extends State<AgendaEquipeView> {
  final _vert = ScrollController();
  final _horiz = ScrollController();
  Timer? _relogio;
  bool _rolou = false;

  @override
  void initState() {
    super.initState();
    _relogio = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant AgendaEquipeView old) {
    super.didUpdateWidget(old);
    if (!mesmoDia(old.dia, widget.dia) || old.semana != widget.semana) _rolou = false;
  }

  @override
  void dispose() {
    _relogio?.cancel();
    _vert.dispose();
    _horiz.dispose();
    super.dispose();
  }

  DateTime get _ini => widget.semana ? widget.dia.subtract(Duration(days: widget.dia.weekday % 7)) : inicioDia(widget.dia);
  DateTime get _fim => _ini.add(Duration(days: widget.semana ? 7 : 1));

  (int, int) _faixa(AppConfig cfg, List<Doc> evs) {
    var h0 = hhmmParaMin(cfg.abre) ~/ 60;
    var h1 = (hhmmParaMin(cfg.fecha) + 59) ~/ 60;
    for (final p in widget.profs) {
      for (var wd = 1; wd <= 7; wd++) {
        for (final (a, b) in periodosDoDia(p.data(), cfg, wd)) {
          if (a ~/ 60 < h0) h0 = a ~/ 60;
          if ((b + 59) ~/ 60 > h1) h1 = (b + 59) ~/ 60;
        }
      }
    }
    for (final d in evs) {
      if (d.data()['tipo'] == 'bloqueio') continue;
      final i = toDate(d.data()['data'])!;
      final f = toDate(d.data()['fim']) ?? i.add(const Duration(minutes: 30));
      if (i.hour < h0) h0 = i.hour;
      if (f.hour + 1 > h1) h1 = f.hour + 1;
    }
    return (h0.clamp(0, 23), h1.clamp(h0 + 1, 24));
  }

  void _rolarParaAgora(int h0) {
    final agora = DateTime.now();
    if (_rolou) return;
    _rolou = true;
    if (agora.isBefore(_ini) || !agora.isBefore(_fim)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_vert.hasClients) {
        final alvo = ((agora.hour * 60 + agora.minute) / 60 - h0 - 1) * _px;
        _vert.jumpTo(alvo.clamp(0, _vert.position.maxScrollExtent).toDouble());
      }
    });
  }

  void _novo(String profId, DateTime hora) => Navigator.push(context, MaterialPageRoute(
        builder: (_) => NovoAgendamentoProPage(dia: inicioDia(hora), profissionalId: profId, hora: hora),
      ));

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    if (widget.profs.isEmpty) {
      return const Vazio('Cadastre os barbeiros em Menu › Barbeiros para usar a agenda.', icone: Icons.badge);
    }
    return ValueListenableBuilder<bool>(valueListenable: verCanceladosAgenda, builder: (context, _, __) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: agendamentosQ()
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(_ini))
          .where('data', isLessThan: Timestamp.fromDate(_fim))
          .snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final ids = widget.profs.map((p) => p.id).toSet();
        final evs = s.data!.docs
            .where((d) => ids.contains(str(d.data()['profissionalId'])) && (verCanceladosAgenda.value || !const ['cancelado', 'recusado'].contains(d.data()['status'])))
            .toList()
          ..sort((a, b) => (a.data()['tipo'] == 'bloqueio' ? 0 : 1) - (b.data()['tipo'] == 'bloqueio' ? 0 : 1));
        final (h0, h1) = _faixa(cfg, evs);
        _rolarParaAgora(h0);
        return LayoutBuilder(builder: (context, box) {
          final nCols = widget.semana ? 7 : widget.profs.length;
          final minCol = widget.semana ? (widget.profs.length > 1 ? 150.0 : 110.0) : 170.0;
          final colW = ((box.maxWidth - _gutter) / nCols).clamp(minCol, 420.0).toDouble();
          final larguraTotal = _gutter + colW * nCols;
          final altura = (h1 - h0) * _px + 16;
          final conteudo = SizedBox(
            width: larguraTotal < box.maxWidth ? box.maxWidth : larguraTotal,
            child: Column(children: [
              _cabecalho(colW, evs),
              Expanded(
                child: SingleChildScrollView(
                  controller: _vert,
                  padding: const EdgeInsets.only(bottom: 90),
                  child: SizedBox(
                    height: altura,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _horas(h0, h1, altura),
                      if (widget.semana)
                        for (var i = 0; i < 7; i++) _colunaDia(_ini.add(Duration(days: i)), colW, altura, h0, evs, cfg)
                      else
                        for (final p in widget.profs) _colunaBarbeiro(p, colW, altura, h0, evs, cfg),
                    ]),
                  ),
                ),
              ),
            ]),
          );
          return Scrollbar(
            controller: _horiz,
            thumbVisibility: larguraTotal > box.maxWidth,
            child: SingleChildScrollView(controller: _horiz, scrollDirection: Axis.horizontal, child: conteudo),
          );
        });
      },
    ));
  }

  Widget _cabecalho(double colW, List<Doc> evs) {
    Widget celula(Widget filho, {VoidCallback? onTap, bool destaque = false}) => InkWell(
          onTap: onTap,
          child: Container(
            width: colW,
            height: 62,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: destaque ? dourado.withAlpha(30) : superficie,
              border: Border(left: BorderSide(color: linhaCor), bottom: BorderSide(color: linhaCor)),
            ),
            child: filho,
          ),
        );
    final hoje = inicioDia(DateTime.now());
    return Row(children: [
      Container(width: _gutter, height: 62, decoration: BoxDecoration(color: superficie, border: Border(bottom: BorderSide(color: linhaCor)))),
      if (widget.semana)
        for (var i = 0; i < 7; i++)
          Builder(builder: (_) {
            final d = _ini.add(Duration(days: i));
            final n = evs.where((e) => mesmoDia(toDate(e.data()['data'])!, d) && e.data()['tipo'] != 'bloqueio').length;
            return celula(
              Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(DateFormat('EEE', 'pt_BR').format(d).replaceAll('.', '').toUpperCase(), style: TextStyle(fontSize: 11, color: textoSuave)),
                Text('${d.day}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: mesmoDia(d, hoje) ? douradoTexto : textoApp)),
                Text('$n agend.', style: TextStyle(fontSize: 10.5, color: textoSuave)),
              ]),
              destaque: mesmoDia(d, hoje),
              onTap: () => widget.aoAbrirDia(d),
            );
          })
      else
        for (final p in widget.profs)
          Builder(builder: (_) {
            final meus = evs.where((e) => e.data()['profissionalId'] == p.id && e.data()['tipo'] != 'bloqueio').toList();
            final feitos = meus.where((e) => e.data()['status'] == 'concluido').length;
            return celula(Row(children: [
              AvatarProf(p.data(), raio: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(str(p.data()['nome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('${meus.length} agend. · $feitos feito(s)', style: TextStyle(fontSize: 11.5, color: textoSuave)),
                ]),
              ),
            ]));
          }),
    ]);
  }

  Widget _horas(int h0, int h1, double altura) => SizedBox(
        width: _gutter,
        height: altura,
        child: Stack(children: [
          for (var h = h0; h <= h1; h++)
            Positioned(
              top: (h - h0) * _px - 6,
              left: 6,
              child: Text('${h.toString().padLeft(2, '0')}:00', style: TextStyle(fontSize: 11, color: textoSuave)),
            ),
        ]),
      );

  double _y(DateTime t, int h0) => ((t.hour - h0) * 60 + t.minute) / 60 * _px;

  List<Widget> _grade(int h0, double altura) => [
        for (var h = 0; h * _px <= altura; h++)
          Positioned(top: h * _px, left: 0, right: 0, child: Divider(height: 1, color: linhaCor)),
      ];

  Widget? _linhaAgora(DateTime dia, int h0, double altura) {
    final agora = DateTime.now();
    if (!mesmoDia(agora, dia)) return null;
    final y = _y(agora, h0);
    if (y < 0 || y > altura) return null;
    return Positioned(top: y, left: 0, right: 0, child: const Divider(color: vermelho, thickness: 2, height: 2));
  }

  /// Coluna de um barbeiro no dia: períodos de trabalho, horários livres (tocáveis) e agendamentos.
  Widget _colunaBarbeiro(Doc p, double colW, double altura, int h0, List<Doc> evs, AppConfig cfg) {
    final dia = inicioDia(widget.dia);
    final meus = evs.where((e) => e.data()['profissionalId'] == p.id).toList();
    final periodos = periodosDoDia(p.data(), cfg, dia.weekday);
    final agora = DateTime.now();
    final livres = <DateTime>[];
    final passo = cfg.intervalo <= 0 ? 30 : cfg.intervalo;
    for (final (a, b) in periodos) {
      for (var m = a; m + passo <= b; m += passo) {
        final ini = dia.add(Duration(minutes: m));
        final fim = ini.add(Duration(minutes: passo));
        if (fim.isBefore(agora)) continue;
        final ocupado = meus.where((e) => ocupaHorario(e.data())).any((e) {
          final i = toDate(e.data()['data'])!;
          final f = toDate(e.data()['fim']) ?? i.add(const Duration(minutes: 30));
          return ini.isBefore(f) && fim.isAfter(i);
        });
        if (!ocupado) livres.add(ini);
      }
    }
    final agora2 = _linhaAgora(dia, h0, altura);
    return Container(
      width: colW,
      height: altura,
      decoration: BoxDecoration(color: superficie2, border: Border(left: BorderSide(color: linhaCor))),
      child: Stack(children: [
        for (final (a, b) in periodos)
          Positioned(
            top: (a / 60 - h0) * _px,
            height: (b - a) / 60 * _px,
            left: 0,
            right: 0,
            child: Container(color: superficie),
          ),
        ..._grade(h0, altura),
        for (final l in livres)
          Positioned(
            top: _y(l, h0) + 2,
            height: passo / 60 * _px - 4,
            left: 4,
            right: 4,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: souBarbeiroApp ? null : () => _novo(p.id, l),
              child: Container(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: verdeOk.withAlpha(110)),
                ),
                child: Text('${fmtHora(l)} · livre', style: TextStyle(fontSize: 11, color: verdeOk)),
              ),
            ),
          ),
        for (final d in meus) _evento(d, h0, 3, colW - 6, prof: p.data()),
        if (agora2 != null) agora2,
      ]),
    );
  }

  /// Coluna de um dia na semana: uma faixa por barbeiro, lado a lado.
  Widget _colunaDia(DateTime dia, double colW, double altura, int h0, List<Doc> evs, AppConfig cfg) {
    final n = widget.profs.length;
    final faixa = colW / n;
    final doDia = evs.where((e) => mesmoDia(toDate(e.data()['data'])!, dia)).toList();
    final agora2 = _linhaAgora(dia, h0, altura);
    return Container(
      width: colW,
      height: altura,
      decoration: BoxDecoration(color: superficie, border: Border(left: BorderSide(color: linhaCor))),
      child: Stack(children: [
        ..._grade(h0, altura),
        for (var i = 0; i < n; i++)
          for (final d in doDia.where((e) => e.data()['profissionalId'] == widget.profs[i].id))
            _evento(d, h0, i * faixa + 1, faixa - 2, compacto: true, corBarbeiro: corDoNome(str(widget.profs[i].data()['nome']))),
        if (agora2 != null) agora2,
      ]),
    );
  }

  Widget _evento(Doc d, int h0, double esquerda, double largura, {bool compacto = false, Color? corBarbeiro, Map<String, dynamic>? prof}) {
    final m = d.data();
    final ini = toDate(m['data'])!;
    final fim = toDate(m['fim']) ?? ini.add(const Duration(minutes: 30));
    final dur = fim.difference(ini).inMinutes.clamp(10, 24 * 60);
    final st = statusDe(m);
    final (fundo, borda, _) = estiloStatus(st);
    final bloqueio = st == StatusAg.bloqueio;
    final titulo = bloqueio ? 'Bloqueado — ${m['servicoNome']}' : str(m['clienteNome']);
    final h = dur / 60 * _px - 2;
    return Positioned(
      top: _y(ini, h0) + 1,
      left: esquerda,
      width: largura,
      height: h,
      child: Opacity(opacity: ocupaHorario(m) ? 1 : .55, child: Tooltip(
        message: '${fmtHora(ini)}–${fmtHora(fim)} · ${m['profissionalNome']}\n$titulo${bloqueio ? '' : ' · ${m['servicoNome']}'}',
        child: Material(
          color: fundo,
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => acoesAgendamento(context, d),
            child: Container(
              decoration: BoxDecoration(border: Border(left: BorderSide(color: corBarbeiro ?? borda, width: 3))),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: compacto
                  ? Text(bloqueio ? 'Bloq.' : '${fmtHora(ini)} ${titulo.split(' ').first}',
                      maxLines: h > 30 ? 2 : 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: textoApp))
                  : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (prof != null && h > 40 && largura > 150)
                        Padding(padding: const EdgeInsets.only(right: 6, top: 2), child: AvatarProf(prof, raio: 11)),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${fmtHora(ini)}–${fmtHora(fim)} · ${dur}min${h > 58 || bloqueio ? '' : ' · ${estiloStatus(st).$3}'}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: textoSuave)),
                          Text(titulo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: textoApp,
                                decoration: st == StatusAg.cancelado ? TextDecoration.lineThrough : null,
                              )),
                          if (!bloqueio && h > 44)
                            Text(str(m['servicoNome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: textoMedio)),
                          if (!bloqueio && h > 58)
                            Text(estiloStatus(st).$3, maxLines: 1, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: borda)),
                        ]),
                      ),
                    ]),
            ),
          ),
        ),
      ),
    ));
  }
}
