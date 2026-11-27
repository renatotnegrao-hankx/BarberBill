import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../chat/chat_pages.dart';
import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/seletor_horario.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'comandas_page.dart';
import 'bloqueio_page.dart';
import 'lembretes_page.dart';

const _coresServico = [Color(0xFFD9F5DC), Color(0xFFFDE9D2), Color(0xFFD5E7FB), Color(0xFFF2D9F7), Color(0xFFFFF3C4), Color(0xFFD7F2F0)];
const _diasCurtos = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];

/// Agenda do BarberBill Pro: semana, profissional e linha do tempo do dia.
class AgendaProPage extends StatefulWidget {
  /// Abre direto na agenda do dia deste barbeiro (usado no modo "um só celular").
  final String? profissionalId;
  final bool fixo; // esconde a troca de barbeiro e a visão do mês
  const AgendaProPage({super.key, this.profissionalId, this.fixo = false});
  @override
  State<AgendaProPage> createState() => _AgendaProPageState();
}

class _AgendaProPageState extends State<AgendaProPage> {
  DateTime _dia = inicioDia(DateTime.now());
  late bool _mes = widget.profissionalId == null;
  late String? _profId = widget.profissionalId;
  final _scroll = ScrollController();
  Timer? _relogio;
  bool _rolou = false;
  static const _px = 80.0; // altura de 1 hora

  @override
  void initState() {
    super.initState();
    _relogio = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _relogio?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  DateTime get _domingo => _dia.subtract(Duration(days: _dia.weekday % 7));

  Future<void> _acoes(Doc d) async {
    final m = d.data();
    final bloqueio = m['tipo'] == 'bloqueio';
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(bloqueio ? 'Agenda bloqueada — ${m['servicoNome']}' : '${m['servicoNome']} — ${m['clienteNome']}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${fmtDataHora(toDate(m['data'])!)} • ${m['profissionalNome']}'
                '${bloqueio ? '' : ' • ${brl(toDouble(m['valor']))}'}'
                '${str(m['clienteTelefone']).isEmpty ? '' : '\nTel: ${m['clienteTelefone']}'}'),
          ),
          if (!bloqueio && m['status'] == 'agendado' && !souBarbeiroApp)
            ListTile(
              leading: const Icon(Icons.receipt_long, color: azulAcao),
              title: Text(str(m['comandaId']).isEmpty ? 'Abrir O.S.' : 'Ver O.S.'),
              onTap: () async {
                Navigator.pop(c);
                var cid = str(m['comandaId']);
                if (cid.isEmpty) cid = await AgendaService.abrirComanda(agendamentoId: d.id, ag: m);
                if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: cid)));
              },
            ),
          if (m['status'] == 'agendado')
            ListTile(
              leading: const Icon(Icons.event_busy, color: vermelho),
              title: Text(bloqueio ? 'Desbloquear horário' : 'Cancelar agendamento'),
              onTap: () async {
                Navigator.pop(c);
                if (await confirmar(context, bloqueio ? 'Desbloquear este horário?' : 'Cancelar este agendamento?')) {
                  await AgendaService.cancelar(d.id);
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

  Widget _cabecalho(List<Doc> profs, {bool mostrarProfs = true}) {
    final dom = _domingo;
    final meio = dom.add(const Duration(days: 3));
    final mes = fmtMes(meio);
    return Column(children: [
      Row(children: [
        IconButton(
          icon: const Icon(Icons.chevron_left, color: azulAcao),
          onPressed: () => setState(() => _dia = _dia.subtract(const Duration(days: 7))),
        ),
        Expanded(child: Text(mes, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
        IconButton(
          icon: const Icon(Icons.chevron_right, color: azulAcao),
          onPressed: () => setState(() => _dia = _dia.add(const Duration(days: 7))),
        ),
      ]),
      Row(children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Builder(builder: (context) {
              final d = dom.add(Duration(days: i));
              final sel = mesmoDia(d, _dia);
              return InkWell(
                customBorder: const CircleBorder(),
                onTap: () => setState(() => _dia = inicioDia(d)),
                child: Column(children: [
                  Text(_diasCurtos[d.weekday - 1],
                      style: const TextStyle(color: Color(0xFF9AA3AD), fontSize: 12)),
                  const SizedBox(height: 4),
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: sel ? azulMarinho : null),
                    child: Text('${d.day}',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: sel ? Colors.white : null)),
                  ),
                ]),
              );
            }),
          ),
      ]),
      const SizedBox(height: 10),
      if (mostrarProfs) SizedBox(
        height: 74,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
          for (final p in profs)
            InkWell(
              onTap: () => setState(() => _profId = p.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(children: [
                  AvatarProf(p.data(), raio: 22, destaque: p.id == _profId),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    decoration: BoxDecoration(
                      color: p.id == _profId ? azulMarinho : null,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(str(p.data()['nome']),
                        style: TextStyle(fontSize: 12, color: p.id == _profId ? Colors.white : null)),
                  ),
                ]),
              ),
            ),
        ]),
      ),
      const Divider(height: 1),
    ]);
  }

  /// Bloqueios ficam desenhados atrás dos atendimentos.
  List<Doc> _bloqueiosAtras(List<Doc> l) =>
      l..sort((a, b) => (a.data()['tipo'] == 'bloqueio' ? 0 : 1) - (b.data()['tipo'] == 'bloqueio' ? 0 : 1));

  (int, int) _faixa(List<Doc> eventos, AppConfig cfg) {
    var h0 = hhmmParaMin(cfg.abre) ~/ 60 - 1;
    var h1 = (hhmmParaMin(cfg.fecha) + 59) ~/ 60 + 1;
    for (final d in eventos) {
      if (d.data()['tipo'] == 'bloqueio') continue;
      final ini = toDate(d.data()['data'])!;
      final fim = toDate(d.data()['fim']) ?? ini.add(const Duration(minutes: 30));
      if (ini.hour < h0) h0 = ini.hour;
      if (fim.hour + 1 > h1) h1 = fim.hour + 1;
    }
    return (h0 < 0 ? 0 : h0, h1 > 24 ? 24 : h1);
  }

  void _rolarParaAgora(int h0) {
    final agora = DateTime.now();
    if (_rolou || !mesmoDia(_dia, agora)) return;
    _rolou = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo((((agora.hour * 60 + agora.minute) / 60 - h0 - 1) * _px).clamp(0, _scroll.position.maxScrollExtent).toDouble());
      }
    });
  }

  Widget _evento(Doc d, int h0, {double esquerda = 56, double direita = 8}) {
              final m = d.data();
              final ini = toDate(m['data'])!;
              final fim = toDate(m['fim']) ?? ini.add(const Duration(minutes: 30));
              final top = ((ini.hour - h0) * 60 + ini.minute) / 60 * _px;
              final dur = fim.difference(ini).inMinutes.clamp(10, 24 * 60);
              final h = dur / 60 * _px - 2;
              final bloqueio = m['tipo'] == 'bloqueio';
              final concluido = m['status'] == 'concluido';
              final cor = bloqueio
                  ? const Color(0xFFE1E4E8)
                  : concluido
                      ? const Color(0xFFE3E6EA)
                      : _coresServico[str(m['servicoId']).hashCode.abs() % _coresServico.length];
              final faixa = '${fmtHora(ini)} - ${fmtHora(fim)}';
              final titulo = bloqueio ? 'Bloqueado — ${m['servicoNome']}' : '${m['servicoNome']} - ${m['clienteNome']}';
              return Positioned(
                top: top + 1,
                left: esquerda,
                right: direita,
                height: h,
                child: Material(
                  color: cor,
                  borderRadius: BorderRadius.circular(4),
                  child: InkWell(
                    onTap: () => _acoes(d),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      child: dur < 45
                          ? Text.rich(
                              TextSpan(children: [
                                TextSpan(text: '$faixa  ', style: const TextStyle(fontSize: 11)),
                                TextSpan(text: titulo, style: const TextStyle(fontWeight: FontWeight.w600)),
                              ]),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, color: Color(0xFF3B4552)),
                            )
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('$faixa${concluido ? ' · concluído' : ''}', style: const TextStyle(fontSize: 11, color: Color(0xFF3B4552))),
                              Text(titulo,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: Color(0xFF3B4552))),
                            ]),
                    ),
                  ),
                ),
              );
            
  }

  /// Computador / tablet: todos os barbeiros lado a lado, em colunas.
  Widget _colunas(List<Doc> profs, List<Doc> eventos, AppConfig cfg) {
    final (h0, h1) = _faixa(eventos, cfg);
    final altura = (h1 - h0) * _px + 20;
    final agora = DateTime.now();
    final minAgora = agora.hour * 60 + agora.minute;
    final hojeVisivel = mesmoDia(_dia, agora) && minAgora >= h0 * 60 && minAgora <= h1 * 60;
    _rolarParaAgora(h0);
    return Column(children: [
      Row(children: [
        const SizedBox(width: 52),
        for (final p in profs)
          Expanded(
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: const BoxDecoration(border: Border(left: BorderSide(color: Color(0xFFE6E9EE)), bottom: BorderSide(color: Color(0xFFE6E9EE)))),
              child: Row(children: [
                AvatarProf(p.data(), raio: 14),
                const SizedBox(width: 8),
                Expanded(child: Text(str(p.data()['nome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
              ]),
            ),
          ),
      ]),
      Expanded(
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.only(top: 10, bottom: 80),
          child: SizedBox(
            height: altura,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 52,
                height: altura,
                child: Stack(children: [
                  for (var h = h0; h <= h1; h++)
                    Positioned(
                      top: (h - h0) * _px - 7,
                      left: 8,
                      child: Text('${h.toString().padLeft(2, '0')}:00', style: const TextStyle(fontSize: 11, color: Color(0xFF9AA3AD))),
                    ),
                ]),
              ),
              for (final p in profs)
                Expanded(
                  child: Container(
                    height: altura,
                    decoration: const BoxDecoration(border: Border(left: BorderSide(color: Color(0xFFE6E9EE)))),
                    child: Stack(children: [
                      for (var h = h0; h <= h1; h++)
                        Positioned(top: (h - h0) * _px, left: 0, right: 0, child: const Divider(height: 1)),
                      for (final d in eventos.where((e) => e.data()['profissionalId'] == p.id)) _evento(d, h0, esquerda: 3, direita: 3),
                      if (hojeVisivel)
                        Positioned(
                          top: (minAgora - h0 * 60) / 60 * _px,
                          left: 0,
                          right: 0,
                          child: const Divider(color: vermelho, thickness: 2, height: 2),
                        ),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    ]);
  }

  Widget _linhaDoTempo(List<Doc> eventos, AppConfig cfg) {
    final (h0, h1) = _faixa(eventos, cfg);
    final altura = (h1 - h0) * _px + 20;
    final agora = DateTime.now();
    final minAgora = agora.hour * 60 + agora.minute;
    _rolarParaAgora(h0);
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.only(top: 12, bottom: 100),
      child: SizedBox(
        height: altura,
        child: Stack(children: [
          for (var h = h0; h <= h1; h++) ...[
            Positioned(
              top: (h - h0) * _px,
              left: 52,
              right: 8,
              child: const Divider(height: 1),
            ),
            Positioned(
              top: (h - h0) * _px - 7,
              left: 8,
              child: Text('${h.toString().padLeft(2, '0')}:00', style: const TextStyle(fontSize: 11, color: Color(0xFF9AA3AD))),
            ),
          ],
          for (final d in eventos) _evento(d, h0),
          if (mesmoDia(_dia, agora) && minAgora >= h0 * 60 && minAgora <= h1 * 60)
            Positioned(
              top: (minAgora - h0 * 60) / 60 * _px,
              left: 4,
              right: 0,
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: vermelho, borderRadius: BorderRadius.circular(6)),
                  child: Text(fmtHora(agora), style: const TextStyle(color: Colors.white, fontSize: 11)),
                ),
                const Expanded(child: Divider(color: vermelho, thickness: 1.5, height: 1.5)),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _visaoMes(List<Doc> profs) {
    final ini = inicioMes(_dia);
    final fim = proximoMes(_dia);
    final dias = fim.subtract(const Duration(days: 1)).day;
    final vazios = ini.weekday % 7;
    final hoje = inicioDia(DateTime.now());
    final corProf = {for (final p in profs) p.id: corDoNome(str(p.data()['nome']))};
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: agendamentosQ()
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(ini))
          .where('data', isLessThan: Timestamp.fromDate(fim))
          .snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        final porDia = <int, List<Map<String, dynamic>>>{};
        for (final d in s.data?.docs ?? <Doc>[]) {
          final m = d.data();
          if (m['status'] == 'cancelado') continue;
          porDia.putIfAbsent(toDate(m['data'])!.day, () => []).add(m);
        }
        for (final l in porDia.values) {
          l.sort((a, b) => toDate(a['data'])!.compareTo(toDate(b['data'])!));
        }
        return ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 90), children: [
          Row(children: [
            IconButton(
              icon: const Icon(Icons.chevron_left, color: azulAcao),
              onPressed: () => setState(() => _dia = DateTime(_dia.year, _dia.month - 1)),
            ),
            Expanded(child: Text(fmtMes(_dia), textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
            IconButton(
              icon: const Icon(Icons.chevron_right, color: azulAcao),
              onPressed: () => setState(() => _dia = DateTime(_dia.year, _dia.month + 1)),
            ),
          ]),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
            childAspectRatio: .56,
            children: [
              for (final t in const ['DOM', 'SEG', 'TER', 'QUA', 'QUI', 'SEX', 'SÁB'])
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Text(t, style: const TextStyle(fontSize: 11, color: Color(0xFF6B7684), fontWeight: FontWeight.w600)),
                ),
              for (var i = 0; i < vazios; i++) const SizedBox(),
              for (var d = 1; d <= dias; d++)
                Builder(builder: (context) {
                  final data = DateTime(_dia.year, _dia.month, d);
                  final ev = porDia[d] ?? const [];
                  final eHoje = mesmoDia(data, hoje);
                  return InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => setState(() {
                      _dia = data;
                      _mes = false;
                      _rolou = false;
                    }),
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: eHoje ? const Color(0xFFF3F7FD) : Colors.white,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: eHoje ? azulAcao : const Color(0xFFE6E9EE), width: eHoje ? 2 : 1),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('$d', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        for (final a in ev.take(2))
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 2),
                            padding: const EdgeInsets.only(left: 2),
                            decoration: BoxDecoration(
                              color: a['tipo'] == 'bloqueio' ? const Color(0xFFE3E6EA) : const Color(0xFFEEF3FB),
                              border: Border(left: BorderSide(color: corProf[str(a['profissionalId'])] ?? azulAcao, width: 2)),
                            ),
                            child: Text(
                              a['tipo'] == 'bloqueio'
                                  ? (toInt(a['duracaoMin']) >= 23 * 60 ? 'Bloq.\n${str(a['profissionalNome']).split(' ').first}' : '${fmtHora(toDate(a['data'])!)}\nBloq.')
                                  : '${fmtHora(toDate(a['data'])!)}\n${str(a['clienteNome']).split(' ').first}',
                              maxLines: 2,
                              overflow: TextOverflow.clip,
                              style: TextStyle(fontSize: 9, height: 1.15, color: a['status'] == 'concluido' ? const Color(0xFF8A94A0) : null),
                            ),
                          ),
                        if (ev.length > 2) Text('+${ev.length - 2}', style: const TextStyle(fontSize: 10, color: Color(0xFF6B7684))),
                      ]),
                    ),
                  );
                }),
            ],
          ),
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text('Toque em um dia para ver a agenda hora a hora de cada barbeiro.',
                textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B7684))),
          ),
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, ps) {
        final profs = (ps.data?.docs ?? <Doc>[]).where(profVisivel).toList();
        if (_profId == null && profs.isNotEmpty) _profId = profs.first.id;
        final prof = primeiroOuNulo(profs.where((p) => p.id == _profId));
        final largo = MediaQuery.sizeOf(context).width >= 1000 && !widget.fixo;
        return Scaffold(
          floatingActionButton: prof == null
              ? null
              : FloatingActionButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => NovoAgendamentoProPage(dia: _dia, profissionalId: prof.id),
                  )),
                  child: const Icon(Icons.add),
                ),
          body: SafeArea(
            bottom: false,
            child: Column(children: [
              if (!widget.fixo) Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(children: [
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [ButtonSegment(value: true, label: Text('Mês')), ButtonSegment(value: false, label: Text('Dia'))],
                    selected: {_mes},
                    onSelectionChanged: (v) => setState(() {
                      _mes = v.first;
                      _rolou = false;
                    }),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Bloquear agenda',
                    icon: const Icon(Icons.block),
                    onPressed: () => abrirTela(context, 'Bloquear agenda', BloqueioAgendaPage(profissionalId: _profId, dia: _dia)),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(40, 40)),
                    onPressed: () => abrirTela(context, 'Lembretes', const LembretesPage()),
                    icon: const Icon(Icons.notifications_none, size: 18),
                    label: const Text('Lembretes'),
                  ),
                ]),
              ),
              if (_mes) Expanded(child: _visaoMes(profs)) else ...[
              _cabecalho(profs, mostrarProfs: !largo),
              Expanded(
                child: prof == null
                    ? const Vazio('Cadastre os profissionais em Menu > Equipe e comissões para usar a agenda.', icone: Icons.badge)
                    : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: agendamentosQ()
                            .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(_dia))
                            .where('data', isLessThan: Timestamp.fromDate(_dia.add(const Duration(days: 1))))
                            .snapshots(),
                        builder: (c, s) {
                          if (s.hasError) return ErroTela(s.error);
                          if (!s.hasData) return const Center(child: CircularProgressIndicator());
                          if (largo) {
                            return _colunas(profs, _bloqueiosAtras(s.data!.docs.where((d) => d.data()['status'] != 'cancelado').toList()), cfg);
                          }
                          final ev = _bloqueiosAtras(s.data!.docs
                              .where((d) => d.data()['profissionalId'] == prof.id && d.data()['status'] != 'cancelado')
                              .toList());
                          return GestureDetector(
                            onHorizontalDragEnd: (det) {
                              final v = det.primaryVelocity ?? 0;
                              if (v.abs() < 300 || profs.length < 2) return;
                              final i = profs.indexWhere((p) => p.id == prof.id);
                              final n = (i + (v < 0 ? 1 : -1) + profs.length) % profs.length;
                              setState(() {
                                _profId = profs[n].id;
                                _rolou = false;
                              });
                            },
                            child: _linhaDoTempo(ev, cfg),
                          );
                        },
                      ),
              ),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// Novo agendamento feito pela barbearia (cliente cadastrado, avulso ou bloqueio de agenda).
class NovoAgendamentoProPage extends StatefulWidget {
  final DateTime dia;
  final String? profissionalId;
  final Doc? remarcar;
  const NovoAgendamentoProPage({super.key, required this.dia, this.profissionalId, this.remarcar});
  @override
  State<NovoAgendamentoProPage> createState() => _NovoAgendamentoProPageState();
}

class _NovoAgendamentoProPageState extends State<NovoAgendamentoProPage> {
  late DateTime _dia = widget.dia;
  bool _bloqueio = false;
  late String? _clienteId = widget.remarcar == null ? null : (widget.remarcar!.data()['clienteUid'] as String?);
  late final _nome = TextEditingController(text: widget.remarcar == null ? '' : str(widget.remarcar!.data()['clienteNome']));
  late final _tel = TextEditingController(text: widget.remarcar == null ? '' : str(widget.remarcar!.data()['clienteTelefone']));
  final _valor = TextEditingController();
  final _obs = TextEditingController();
  Doc? _servico;
  late String? _profId = widget.profissionalId;
  DateTime? _hora;
  int _duracaoBloqueio = 60;
  bool _salvando = false;

  late final Future<List<List<Doc>>> _dados = Future.wait([
    col('servicos').get().then((s) => s.docs.where((d) => d.data()['ativo'] != false).toList()),
    col('profissionais').get().then((s) => s.docs.where(profVisivel).toList()),
    col('clientes').get().then((s) => s.docs),
  ]);

  Future<void> _escolherHora() async {
    final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 9, minute: 0));
    if (t != null) setState(() => _hora = DateTime(_dia.year, _dia.month, _dia.day, t.hour, t.minute));
  }

  Future<void> _salvar(List<Doc> profs, List<Doc> clientes) async {
    final prof = primeiroOuNulo(profs.where((p) => p.id == _profId));
    if (prof == null || _hora == null || (!_bloqueio && _servico == null)) {
      aviso(context, _bloqueio ? 'Escolha profissional e horário.' : 'Escolha serviço, profissional e horário.');
      return;
    }
    var nome = _nome.text.trim();
    var tel = _tel.text.trim();
    if (_clienteId != null) {
      final c = clientes.firstWhere((e) => e.id == _clienteId);
      nome = str(c.data()['nome']);
      tel = str(c.data()['telefone']);
    }
    if (!_bloqueio && nome.isEmpty) nome = 'Sem cadastro';
    setState(() => _salvando = true);
    try {
      await AgendaService.criar(
        clienteUid: _bloqueio ? null : _clienteId,
        clienteNome: nome,
        clienteTelefone: tel,
        servico: _servico?.data(),
        servicoId: _servico?.id ?? '',
        profissional: prof.data(),
        profissionalId: prof.id,
        inicio: _hora!,
        valor: _bloqueio ? 0 : (_valor.text.trim().isEmpty ? null : parseNum(_valor.text)),
        duracaoMin: _bloqueio ? _duracaoBloqueio : null,
        obs: _obs.text.trim(),
        origem: 'balcao',
        bloqueio: _bloqueio,
      );
      if (widget.remarcar != null) await AgendaService.cancelar(widget.remarcar!.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) aviso(context, 'Erro ao agendar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.remarcar == null ? 'Novo agendamento' : 'Remarcar')),
      body: FutureBuilder<List<List<Doc>>>(
        future: _dados,
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final servicos = s.data![0], profs = s.data![1], clientes = s.data![2];
          if (profs.isEmpty) return const Vazio('Cadastre um profissional primeiro.');
          if (_clienteId != null && !clientes.any((c) => c.id == _clienteId)) _clienteId = null;
          if (_servico == null && widget.remarcar != null) {
            _servico = primeiroOuNulo(servicos.where((x) => x.id == str(widget.remarcar!.data()['servicoId'])));
            if (_servico != null) _valor.text = toDouble(widget.remarcar!.data()['valor']).toStringAsFixed(2).replaceAll('.', ',');
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Atendimento'), icon: Icon(Icons.content_cut)),
                ButtonSegment(value: true, label: Text('Bloquear horário'), icon: Icon(Icons.block)),
              ],
              selected: {_bloqueio},
              onSelectionChanged: (v) => setState(() => _bloqueio = v.first),
            ),
            espaco,
            DropdownButtonFormField<String>(
              initialValue: _profId,
              isExpanded: true,
              decoration: rotulo('Profissional'),
              items: [for (final p in profs) DropdownMenuItem(value: p.id, child: Text(str(p.data()['nome'])))],
              onChanged: (v) => setState(() {
                _profId = v;
                _hora = null;
              }),
            ),
            if (!_bloqueio) ...[
              espaco,
              DropdownButtonFormField<String?>(
                initialValue: _clienteId,
                isExpanded: true,
                decoration: rotulo('Cliente'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Sem cadastro / digitar nome')),
                  for (final cl in clientes) DropdownMenuItem<String?>(value: cl.id, child: Text(str(cl.data()['nome']))),
                ],
                onChanged: (v) => setState(() => _clienteId = v),
              ),
              if (_clienteId == null) ...[
                espaco,
                TextField(controller: _nome, textCapitalization: TextCapitalization.words, decoration: rotulo('Nome do cliente (opcional)')),
                espaco,
                TextField(controller: _tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone (opcional)')),
              ],
              espaco,
              if (servicos.isEmpty) const Text('Cadastre os serviços em Menu > Cadastros.'),
              DropdownButtonFormField<String>(
                initialValue: _servico?.id,
                isExpanded: true,
                decoration: rotulo('Serviço'),
                items: [
                  for (final sv in servicos)
                    DropdownMenuItem(value: sv.id, child: Text('${sv.data()['nome']} — ${brl(toDouble(sv.data()['preco']))}')),
                ],
                onChanged: (v) => setState(() {
                  _servico = servicos.firstWhere((e) => e.id == v);
                  _valor.text = toDouble(_servico!.data()['preco']).toStringAsFixed(2).replaceAll('.', ',');
                  _hora = null;
                }),
              ),
            ] else ...[
              espaco,
              DropdownButtonFormField<int>(
                initialValue: _duracaoBloqueio,
                decoration: rotulo('Duração do bloqueio'),
                items: const [
                  DropdownMenuItem(value: 30, child: Text('30 minutos')),
                  DropdownMenuItem(value: 60, child: Text('1 hora')),
                  DropdownMenuItem(value: 120, child: Text('2 horas')),
                  DropdownMenuItem(value: 240, child: Text('4 horas')),
                  DropdownMenuItem(value: 600, child: Text('Dia inteiro')),
                ],
                onChanged: (v) => setState(() => _duracaoBloqueio = v ?? 60),
              ),
            ],
            espaco,
            CampoData(rotulo: 'Data', data: _dia, onChanged: (d) => setState(() {
                  _dia = inicioDia(d);
                  _hora = null;
                })),
            espaco,
            if (!_bloqueio && _servico != null && _profId != null) ...[
              const Text('Horários livres (pela jornada do profissional)', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SeletorHorario(
                profissionalId: _profId!,
                dia: _dia,
                duracaoMin: toInt(_servico!.data()['duracaoMin']) <= 0 ? 30 : toInt(_servico!.data()['duracaoMin']),
                selecionado: _hora,
                onSelect: (h) => setState(() => _hora = h),
              ),
            ],
            TextButton.icon(
              onPressed: _escolherHora,
              icon: const Icon(Icons.schedule),
              label: Text(_hora == null ? 'Escolher horário manualmente' : 'Horário: ${fmtHora(_hora!)} (alterar)'),
            ),
            if (!_bloqueio) ...[
              espaco,
              TextField(controller: _valor, keyboardType: tecladoValor, decoration: rotulo('Valor', prefixo: r'R$ ')),
            ],
            espaco,
            TextField(controller: _obs, decoration: rotulo('Observação (opcional)')),
            const SizedBox(height: 20),
            FilledButton(onPressed: _salvando ? null : () => _salvar(profs, clientes), child: const Text('Confirmar')),
          ]);
        },
      ),
    );
  }
}
