import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/abas.dart';
import '../core/conta.dart';
import '../core/localizacao.dart' show abrirRota;
import '../core/config.dart';
import '../core/perfil.dart' show ItemTema, sairDaConta;
import '../core/util.dart';
import '../core/vinculos.dart';
import '../core/widgets.dart';
import '../pro/agenda_equipe.dart' show estiloStatus, statusDe;
import '../pro/barbeiro_app.dart' show BarbeiroShell;
import '../pro/bloqueio_page.dart' show BloqueioAgendaPage;
import '../pro/pro_app.dart' show barraAzul, abrirTelaAzul;

/// Conta do barbeiro (independente das barbearias): barbeiros/{uid}.
/// A área do barbeiro é grátis (o plano individual foi retirado em 23/12/2026).
DocumentReference<Map<String, dynamic>> contaBarbeiroRef() => db.collection('barbeiros').doc(auth.currentUser!.uid);

/// Assinatura antiga do plano individual ainda valendo (não é mais vendida; serve só para mostrar como cancelar).
bool assinaturaBarbeiroPaga(Map<String, dynamic>? m) => toDate(m?['assinaturaAte'])?.isAfter(DateTime.now()) ?? false;

/// Cria a conta do barbeiro na primeira vez. As regras do banco exigem o campo trialAte; ele não limita mais nada.
Future<void> garantirContaBarbeiro() async {
  final ref = contaBarbeiroRef();
  final s = await ref.get();
  if (s.exists) return;
  final agora = DateTime.now();
  await ref.set({
    'email': emailAtual(),
    'nome': str(auth.currentUser?.displayName),
    'trialInicio': Timestamp.fromDate(agora),
    'trialAte': Timestamp.fromDate(agora.add(const Duration(days: 15))),
    'criadoEm': FieldValue.serverTimestamp(),
  });
}

/// Cor do texto sobre uma cor de fundo.
Color _sobre(Color c) => c.computeLuminance() > .45 ? const Color(0xFF111111) : Colors.white;

/// Título de seção, discreto.
Widget _secao(String t, {Widget? acao}) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Row(children: [
        Expanded(child: Text(t, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
        if (acao != null) acao,
      ]),
    );

/// Cartão branco com borda fina (padrão da área do barbeiro).
Widget _cartao({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(16), VoidCallback? onTap}) => Material(
      color: superficie,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: linhaCor)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );

/// Limita a largura no computador para não ficar esticado.
Widget _largura(Widget child, {double max = 900}) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: max), child: child),
    );

/// Área do barbeiro: Início, Agenda (dia/semana/mês de todas as barbearias), Financeiro e Perfil (assinatura e barbearias).
class BarbeiroHub extends StatefulWidget {
  const BarbeiroHub({super.key});
  @override
  State<BarbeiroHub> createState() => _BarbeiroHubState();
}

class _BarbeiroHubState extends State<BarbeiroHub> {
  int _aba = barbeiroAgendaInicial.value ? 1 : 0;
  late final _pilhas = PilhasAbas(4, () {
    if (mounted) setState(() {});
  });

  void _ir(int i) {
    if (i == _aba) {
      _pilhas.irParaRaiz(i);
    } else {
      setState(() => _aba = i);
    }
  }

  @override
  void initState() {
    super.initState();
    garantirContaBarbeiro().catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Vinculo>>(
      stream: meusVinculosCache,
      builder: (context, vs) {
        final vinculos = vs.data ?? const <Vinculo>[];
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: contaCache,
          builder: (context, cs) {
            if (!cs.hasData && !cs.hasError) return const Scaffold(body: Center(child: CircularProgressIndicator()));
            final conta = cs.data?.data();
            final paginas = [
              InicioBarbeiroPage(vinculos: vinculos, carregando: !vs.hasData, irPara: _ir),
              AgendaUnificadaPage(vinculos: vinculos, carregando: !vs.hasData),
              _AbaComissoes(vinculos: vinculos),
              _PerfilBarbeiroHub(conta: conta, vinculos: vinculos),
            ];
            return _pilhas.comVoltar(
              aba: _aba,
              irParaPrimeira: () => setState(() => _aba = 0),
              child: Scaffold(
                body: IndexedStack(index: _aba, children: [for (var i = 0; i < paginas.length; i++) _pilhas.aba(i, paginas[i])]),
                bottomNavigationBar: NavigationBar(
                  selectedIndex: _aba,
                  onDestinationSelected: _ir,
                  destinations: const [
                    NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Início'),
                    NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Agenda'),
                    NavigationDestination(icon: Icon(Icons.payments_outlined), selectedIcon: Icon(Icons.payments), label: 'Comissões'),
                    NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Perfil'),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  late final Stream<List<Vinculo>> meusVinculosCache = meusVinculos().asBroadcastStream();
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> contaCache = contaBarbeiroRef().snapshots().asBroadcastStream();
}

/// Entra numa barbearia específica (agenda em grade, novo agendamento, bloqueios, comissões daquela casa).
void entrarNaBarbearia(BuildContext context, Vinculo v) {
  meuProfissionalId = v.profissionalId;
  barbeiroDentroDaBarbearia = true;
  Navigator.of(context, rootNavigator: true)
      .push(
    MaterialPageRoute(
      builder: (_) => BarbeariaScope(
        id: v.barbeariaId,
        builder: (context, cfg) {
          meuProfissionalId = v.profissionalId; // garante o filtro do barbeiro em todas as consultas
          return cfg.existe ? BarbeiroShell(key: ValueKey('b${v.barbeariaId}'), voltar: true) : const Carregando(texto: 'Carregando a barbearia...');
        },
      ),
    ),
  )
      .whenComplete(() {
    barbeiroDentroDaBarbearia = false;
    meuProfissionalId = null;
  });
}


/// Pergunta em qual barbearia (se houver mais de uma).
Future<Vinculo?> escolherVinculo(BuildContext context, List<Vinculo> l, String titulo) async {
  if (l.isEmpty) return null;
  if (l.length == 1) return l.first;
  return showModalBottomSheet<Vinculo>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
        for (final v in l)
          ListTile(leading: AvatarBarbearia(v: v, tamanho: 40), title: Text(v.barbeariaNome), subtitle: Text(v.endereco), onTap: () => Navigator.pop(c, v)),
      ]),
    ),
  );
}

/// Preferência do barbeiro (neste aparelho): abrir direto na agenda em vez do Início.
final barbeiroAgendaInicial = ValueNotifier<bool>(false);
Future<void> carregarPrefBarbeiro() async {
  final p = await SharedPreferences.getInstance();
  barbeiroAgendaInicial.value = p.getBool('barbeiro_agenda_inicial') ?? false;
}

Future<void> salvarPrefBarbeiro(bool v) async {
  barbeiroAgendaInicial.value = v;
  final p = await SharedPreferences.getInstance();
  await p.setBool('barbeiro_agenda_inicial', v);
}

/// Início do barbeiro: saudação, resumo e todos os atalhos em ícones grandes.
class InicioBarbeiroPage extends StatelessWidget {
  final List<Vinculo> vinculos;
  final bool carregando;
  final ValueChanged<int> irPara;
  const InicioBarbeiroPage({super.key, required this.vinculos, required this.carregando, required this.irPara});

  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    final nome = str(auth.currentUser?.displayName).split(' ').first;
    final saudacao = agora.hour < 12 ? 'Bom dia' : (agora.hour < 18 ? 'Boa tarde' : 'Boa noite');
    final atalhos = <(String, IconData, Color, VoidCallback)>[
      ('Bloquear horário', Icons.block, vermelho, () async {
        final v = await escolherVinculo(context, vinculos, 'Bloquear a agenda de qual barbearia?');
        if (v != null && context.mounted) abrirBloqueio(context, v);
      }),
      ('Agenda da barbearia', Icons.calendar_view_week, const Color(0xFF0E7490), () async {
        final v = await escolherVinculo(context, vinculos, 'Abrir a agenda de qual barbearia?');
        if (v != null && context.mounted) entrarNaBarbearia(context, v);
      }),
      ('Minhas comissões', Icons.paid_outlined, const Color(0xFFB45309), () => irPara(2)),
    ];
    return Scaffold(
      appBar: barraAzul(context, 'Início'),
      body: carregando
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 28), children: [
              _largura(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('$saudacao${nome.isEmpty ? '' : ', $nome'}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                Text('${const ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'][agora.weekday - 1]}, ${fmtData(agora)}',
                    style: TextStyle(color: textoSuave)),
                const SizedBox(height: 14),
                if (vinculos.isEmpty) const _SemVinculo() else _ResumoBarbeiro(vinculos: vinculos, irParaAgenda: () => irPara(1)),
                if (vinculos.isNotEmpty) ...[
                  _secao('Atalhos'),
                  LayoutBuilder(builder: (context, cx) {
                    final porLinha = cx.maxWidth >= 520 ? 4 : 2;
                    final w = (cx.maxWidth - 10 * (porLinha - 1)) / porLinha;
                    return Wrap(spacing: 10, runSpacing: 10, children: [
                      for (final (t, ic, cor, acao) in atalhos)
                        SizedBox(
                          width: w,
                          child: _cartao(
                            onTap: acao,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                            child: Row(children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(color: cor.withAlpha(30), borderRadius: BorderRadius.circular(12)),
                                child: Icon(ic, color: cor, size: 21),
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: Text(t, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
                            ]),
                          ),
                        ),
                    ]);
                  }),
                  _secao('Minhas barbearias'),
                  SizedBox(
                    height: 160,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: vinculos.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (c, i) => CartaoBarbeariaBarbeiro(v: vinculos[i], largura: 250, resumo: 'Você atende como ${vinculos[i].nome.isEmpty ? 'barbeiro' : vinculos[i].nome}'),
                    ),
                  ),
                ],
              ])),
            ]),
    );
  }
}

/// Resumo do barbeiro: atendimentos de hoje e os próximos (7 dias), somando as barbearias.
class _ResumoBarbeiro extends StatefulWidget {
  final List<Vinculo> vinculos;
  final VoidCallback irParaAgenda;
  const _ResumoBarbeiro({required this.vinculos, required this.irParaAgenda});
  @override
  State<_ResumoBarbeiro> createState() => _ResumoBarbeiroState();
}

class _ResumoBarbeiroState extends State<_ResumoBarbeiro> {
  final _subs = <StreamSubscription>[];
  final _porBarb = <String, List<_Item>>{};
  String _chave = '';

  void _assinar() {
    final chave = widget.vinculos.map((v) => '${v.barbeariaId}:${v.profissionalId}').join(',');
    if (chave == _chave) return;
    _chave = chave;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final h = inicioDia(DateTime.now());
    for (final v in widget.vinculos) {
      _subs.add(v
          .colecao('agendamentos')
          .where('profissionalId', isEqualTo: v.profissionalId)
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(h))
          .where('data', isLessThan: Timestamp.fromDate(DateTime(h.year, h.month, h.day + 7)))
          .snapshots()
          .listen((q) {
        _porBarb[v.barbeariaId] = [
          for (final d in q.docs.where((d) => d.data()['tipo'] != 'bloqueio' && !const ['cancelado', 'recusado', 'faltou'].contains(str(d.data()['status'])))) _Item(v, d)
        ];
        if (mounted) setState(() {});
      }, onError: (_) {}));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _assinar();
    final agora = DateTime.now();
    final l = [for (final x in _porBarb.values) ...x]..sort((a, b) => a.ini.compareTo(b.ini));
    final hoje = l.where((i) => mesmoDia(i.ini, agora)).toList();
    final previsto = hoje.fold<double>(0, (s, i) => s + toDouble(i.d.data()['valor']));
    final proximos = l.where((i) => i.ini.isAfter(agora.subtract(const Duration(minutes: 30))) && str(i.d.data()['status']) != 'concluido').take(4).toList();
    final cor = azulMarinho;
    return _cartao(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 54,
            height: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: cor, borderRadius: BorderRadius.circular(16)),
            child: Text('${hoje.length}', style: TextStyle(color: _sobre(cor), fontSize: 24, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(hoje.length == 1 ? 'atendimento hoje' : 'atendimentos hoje', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
              Text(previsto > 0 ? 'Previsto: ${brl(previsto)}' : 'Toque em Ver agenda para os detalhes', style: TextStyle(color: textoSuave, fontSize: 12.5)),
            ]),
          ),
          TextButton(onPressed: widget.irParaAgenda, child: const Text('Ver agenda')),
        ]),
        const SizedBox(height: 8),
        Divider(height: 1, color: linhaCor),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 10, 8, 4),
          child: Text('Próximos', style: TextStyle(color: textoSuave, fontWeight: FontWeight.w800, fontSize: 12.5)),
        ),
        if (proximos.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 2, 8, 6),
            child: Text('Nenhum atendimento nos próximos 7 dias.', style: TextStyle(color: textoSuave)),
          ),
        for (final i in proximos)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: widget.irParaAgenda,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                SizedBox(
                  width: 62,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(fmtHora(i.ini), style: const TextStyle(fontWeight: FontWeight.w900)),
                    Text(mesmoDia(i.ini, agora) ? 'hoje' : '${fmtDiaSemana(i.ini)} ${fmtDataCurta(i.ini)}', style: TextStyle(color: textoSuave, fontSize: 11.5)),
                  ]),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(str(i.d.data()['clienteNome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${str(i.d.data()['servicoNome'])}${widget.vinculos.length > 1 ? ' • ${i.v.barbeariaNome}' : ''}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                  ]),
                ),
                if (i.d.data()['confirmado'] != true && str(i.d.data()['status']) == 'agendado')
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: tintAmarelo, borderRadius: BorderRadius.circular(20)),
                    child: const Text('aguardando', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: laranja)),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ============================================================================ Agenda unificada

class _Item {
  final Vinculo v;
  final Doc d;
  _Item(this.v, this.d);
  DateTime get ini => toDate(d.data()['data'])!;
}

class AgendaUnificadaPage extends StatefulWidget {
  final List<Vinculo> vinculos;
  final bool carregando;
  const AgendaUnificadaPage({super.key, required this.vinculos, required this.carregando});
  @override
  State<AgendaUnificadaPage> createState() => _AgendaUnificadaPageState();
}

/// Agenda do barbeiro em calendário: Dia (linha do tempo), Semana e Mês, somando todas as barbearias.
class _AgendaUnificadaPageState extends State<AgendaUnificadaPage> {
  String _barb = ''; // '' = todas
  String _vista = 'dia'; // dia | semana | mes
  DateTime _dia = inicioDia(DateTime.now());
  final _subs = <StreamSubscription>[];
  final _porBarb = <String, List<_Item>>{};
  String _chave = '';
  bool _carregou = false;

  static DateTime _mais(DateTime d, int dias) => DateTime(d.year, d.month, d.day + dias);
  DateTime get _segunda => _mais(_dia, -(_dia.weekday - 1));
  DateTime get _iniGradeMes {
    final p = DateTime(_dia.year, _dia.month);
    return _mais(p, -(p.weekday - 1));
  }

  (DateTime, DateTime) get _faixa => switch (_vista) {
        'semana' => (_segunda, _mais(_segunda, 7)),
        'mes' => (_iniGradeMes, _mais(_iniGradeMes, 42)),
        _ => (_dia, _mais(_dia, 1)),
      };

  List<Vinculo> get _ativos => _barb.isEmpty ? widget.vinculos : widget.vinculos.where((v) => v.barbeariaId == _barb).toList();

  void _assinar() {
    final (a, b) = _faixa;
    final chave = '${_ativos.map((v) => '${v.barbeariaId}:${v.profissionalId}').join(',')}|${a.millisecondsSinceEpoch}|${b.millisecondsSinceEpoch}';
    if (chave == _chave) return;
    _chave = chave;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _porBarb.clear();
    _carregou = _ativos.isEmpty;
    var faltam = _ativos.length;
    for (final v in _ativos) {
      var primeira = true;
      _subs.add(v
          .colecao('agendamentos')
          .where('profissionalId', isEqualTo: v.profissionalId)
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(a))
          .where('data', isLessThan: Timestamp.fromDate(b))
          .snapshots()
          .listen((q) {
        _porBarb[v.barbeariaId] = [for (final d in q.docs) _Item(v, d)];
        if (primeira) {
          primeira = false;
          faltam--;
        }
        if (mounted) setState(() => _carregou = faltam <= 0);
      }, onError: (e) {
        if (primeira) {
          primeira = false;
          faltam--;
        }
        if (mounted) setState(() => _carregou = faltam <= 0);
      }));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  /// Atendimentos que contam (sem bloqueios, cancelados e recusados).
  bool _passa(_Item i) {
    final m = i.d.data();
    if (m['tipo'] == 'bloqueio') return false;
    final st = str(m['status']);
    return st != 'cancelado' && st != 'recusado';
  }

  Future<void> _acoes(_Item i) async {
    final m = i.d.data();
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('${m['servicoNome']} — ${m['clienteNome']}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${fmtDataHora(i.ini)} • ${i.v.barbeariaNome}'
                '${i.v.endereco.isEmpty ? '' : '\n${i.v.endereco}'}'
                '\nStatus: ${estiloStatus(statusDe(m)).$3}'
                '${str(m['clienteTelefone']).isEmpty ? '' : '\nTel: ${m['clienteTelefone']}'}'),
            isThreeLine: true,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Só consulta: para confirmar, remarcar ou cancelar, fale com a barbearia.', style: TextStyle(color: textoSuave, fontSize: 12.5)),
          ),
          if (str(m['clienteTelefone']).isNotEmpty)
            ListTile(
              leading: const Icon(Icons.chat, color: Color(0xFF25D366)),
              title: const Text('Conversar no WhatsApp'),
              onTap: () {
                Navigator.pop(c);
                final tel = str(m['clienteTelefone']).replaceAll(RegExp(r'\D'), '');
                launchUrl(Uri.parse('https://wa.me/${tel.length <= 11 ? '55$tel' : tel}'), mode: LaunchMode.externalApplication);
              },
            ),
          ListTile(
            leading: const Icon(Icons.store),
            title: Text('Abrir a agenda da ${i.v.barbeariaNome}'),
            onTap: () {
              Navigator.pop(c);
              entrarNaBarbearia(context, i.v);
            },
          ),
        ]),
      ),
    );
  }

  // ---------------------------------------------------------------- ações rápidas

  Future<Vinculo?> _escolherBarbearia(String titulo) => escolherVinculo(context, _ativos.isEmpty ? widget.vinculos : _ativos, titulo);

  Future<void> _bloquear() async {
    final v = await _escolherBarbearia('Bloquear a agenda de qual barbearia?');
    if (v == null || !mounted) return;
    abrirBloqueio(context, v);
  }

  // ---------------------------------------------------------------- calendário

  static const _semanaLonga = ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'];

  void _mover(int dir) => setState(() {
        _dia = switch (_vista) {
          'semana' => _mais(_dia, 7 * dir),
          'mes' => DateTime(_dia.year, _dia.month + dir),
          _ => _mais(_dia, dir),
        };
      });

  String get _titulo {
    final hoje = inicioDia(DateTime.now());
    return switch (_vista) {
      'semana' => '${fmtDataCurta(_segunda)} a ${fmtDataCurta(_mais(_segunda, 6))}',
      'mes' => fmtMes(_dia),
      _ => '${_semanaLonga[_dia.weekday - 1]}, ${fmtDataCurta(_dia)}${mesmoDia(_dia, hoje) ? ' • hoje' : ''}',
    };
  }

  Widget _cabecalho() {
    return Container(
      color: superficie,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: _largura(
        max: 1200,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'dia', label: Text('Dia'), icon: Icon(Icons.view_day_outlined)),
              ButtonSegment(value: 'semana', label: Text('Semana'), icon: Icon(Icons.view_week_outlined)),
              ButtonSegment(value: 'mes', label: Text('Mês'), icon: Icon(Icons.calendar_month_outlined)),
            ],
            selected: {_vista},
            onSelectionChanged: (s) => setState(() => _vista = s.first),
          ),
          const SizedBox(height: 6),
          Row(children: [
            IconButton(tooltip: 'Anterior', icon: const Icon(Icons.chevron_left), onPressed: () => _mover(-1)),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  final d = await showDatePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: _dia);
                  if (d != null) setState(() => _dia = inicioDia(d));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_titulo, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                ),
              ),
            ),
            IconButton(tooltip: 'Seguinte', icon: const Icon(Icons.chevron_right), onPressed: () => _mover(1)),
            OutlinedButton(
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => setState(() => _dia = inicioDia(DateTime.now())),
              child: const Text('Hoje'),
            ),
          ]),
          if (widget.vinculos.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('Todas'),
                    selected: _barb.isEmpty,
                    onSelected: (_) => setState(() => _barb = ''),
                  ),
                ),
                for (final v in widget.vinculos)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      avatar: AvatarBarbearia(v: v, tamanho: 20),
                      label: Text(v.barbeariaNome),
                      selected: _barb == v.barbeariaId,
                      onSelected: (_) => setState(() => _barb = _barb == v.barbeariaId ? '' : v.barbeariaId),
                    ),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }

  Map<DateTime, List<_Item>> _porDia(List<_Item> lista) {
    final g = <DateTime, List<_Item>>{};
    for (final i in lista) {
      g.putIfAbsent(inicioDia(i.ini), () => []).add(i);
    }
    return g;
  }

  /// Cabeçalho de um dia dentro da semana/mês, com atalho para abrir o dia.
  Widget _tituloDia(DateTime d, int n) {
    final hoje = mesmoDia(d, DateTime.now());
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 6, 2),
      child: Row(children: [
        Text('${fmtDiaSemana(d)}, ${fmtDataCurta(d)}${hoje ? ' • hoje' : ''}',
            style: TextStyle(fontWeight: FontWeight.w900, color: hoje ? azulMarinho : textoApp)),
        const SizedBox(width: 8),
        Text(n == 0 ? 'livre' : '$n atendimento${n == 1 ? '' : 's'}', style: TextStyle(color: textoSuave, fontSize: 12.5)),
        const Spacer(),
        TextButton(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: () => setState(() {
            _dia = d;
            _vista = 'dia';
          }),
          child: const Text('Abrir dia'),
        ),
      ]),
    );
  }

  /// Faixa com os 7 dias da semana e quantos atendimentos há em cada um.
  Widget _faixaSemana(Map<DateTime, List<_Item>> g) {
    final hoje = inicioDia(DateTime.now());
    final cor = azulMarinho;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      child: Row(children: [
        for (var k = 0; k < 7; k++)
          Builder(builder: (c) {
            final d = _mais(_segunda, k);
            final n = g[d]?.length ?? 0;
            final eHoje = d == hoje;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Material(
                  color: eHoje ? cor : superficie,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: eHoje ? cor : linhaCor)),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() {
                      _dia = d;
                      _vista = 'dia';
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(children: [
                        Text(fmtDiaSemana(d), style: TextStyle(fontSize: 11.5, color: eHoje ? _sobre(cor).withAlpha(190) : textoSuave, fontWeight: FontWeight.w600)),
                        Text('${d.day}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: eHoje ? _sobre(cor) : textoApp)),
                        const SizedBox(height: 2),
                        Container(
                          width: 22,
                          height: 18,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: n == 0 ? Colors.transparent : (eHoje ? _sobre(cor).withAlpha(60) : cor.withAlpha(30)),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(n == 0 ? '–' : '$n',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: eHoje ? _sobre(cor) : (n == 0 ? textoSuave : cor))),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            );
          }),
      ]),
    );
  }

  /// Semana: no celular, faixa dos 7 dias + lista por dia; no computador, 7 colunas lado a lado.
  List<Widget> _vistaSemana(List<_Item> lista, bool largo) {
    final g = _porDia(lista);
    if (largo) {
      final hoje = inicioDia(DateTime.now());
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var k = 0; k < 7; k++)
              Builder(builder: (c) {
                final d = _mais(_segunda, k);
                final itens = g[d] ?? const <_Item>[];
                final eHoje = d == hoje;
                return Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(minHeight: 320),
                    decoration: BoxDecoration(
                      color: superficie,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: eHoje ? azulMarinho : linhaCor, width: eHoje ? 2 : 1),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() {
                          _dia = d;
                          _vista = 'dia';
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(children: [
                            Text(fmtDiaSemana(d), style: TextStyle(color: textoSuave, fontSize: 12, fontWeight: FontWeight.w700)),
                            Text('${d.day}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: eHoje ? azulMarinho : textoApp)),
                          ]),
                        ),
                      ),
                      for (final i in itens) _miniCartao(i),
                      if (itens.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text('livre', textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12)),
                        ),
                    ]),
                  ),
                );
              }),
          ]),
        ),
      ];
    }
    return [
      _faixaSemana(g),
      for (var k = 0; k < 7; k++) ...[
        _tituloDia(_mais(_segunda, k), g[_mais(_segunda, k)]?.length ?? 0),
        for (final i in g[_mais(_segunda, k)] ?? const <_Item>[]) _linha(i),
      ],
    ];
  }

  /// Cartãozinho de atendimento para as colunas da semana.
  Widget _miniCartao(_Item i) {
    final m = i.d.data();
    final (fundo, borda, _) = estiloStatus(statusDe(m));
    return InkWell(
      onTap: () => _acoes(i),
      child: Container(
        margin: const EdgeInsets.only(top: 5),
        padding: const EdgeInsets.fromLTRB(7, 5, 5, 5),
        decoration: BoxDecoration(color: fundo, borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: borda, width: 3))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(fmtHora(i.ini), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
          Text(str(m['clienteNome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          Text(str(m['servicoNome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 11)),
        ]),
      ),
    );
  }

  /// Mês: grade com a quantidade de atendimentos por dia; tocando num dia, a lista dele aparece embaixo (ou ao lado).
  List<Widget> _vistaMes(List<_Item> lista, bool largo) {
    final g = _porDia(lista);
    final hoje = inicioDia(DateTime.now());
    final ini = _iniGradeMes;
    final primeiro = DateTime(_dia.year, _dia.month);
    final diasNoMes = DateTime(_dia.year, _dia.month + 1, 0).day;
    final semanas = ((primeiro.weekday - 1 + diasNoMes) / 7).ceil();
    final cor = azulMarinho;
    final grade = Container(
      margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
      child: Column(children: [
        Row(children: [
          for (final s in const ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'])
            Expanded(child: Center(child: Text(s, style: TextStyle(color: textoSuave, fontSize: 11.5, fontWeight: FontWeight.w700)))),
        ]),
        const SizedBox(height: 4),
        for (var w = 0; w < semanas; w++)
          Row(children: [
            for (var k = 0; k < 7; k++)
              Builder(builder: (c) {
                final d = _mais(ini, w * 7 + k);
                final doMes = d.month == _dia.month;
                final n = g[d]?.length ?? 0;
                final sel = d == _dia;
                final eHoje = d == hoje;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Material(
                      color: sel ? cor : Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: eHoje && !sel ? cor : Colors.transparent, width: 1.5),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() => _dia = d),
                        child: SizedBox(
                          height: largo ? 58 : 50,
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Text('${d.day}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: sel ? _sobre(cor) : (doMes ? textoApp : textoSuave.withAlpha(120)),
                                )),
                            const SizedBox(height: 3),
                            if (n > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(color: sel ? _sobre(cor).withAlpha(60) : cor.withAlpha(32), borderRadius: BorderRadius.circular(8)),
                                child: Text('$n', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: sel ? _sobre(cor) : cor)),
                              )
                            else
                              const SizedBox(height: 15),
                          ]),
                        ),
                      ),
                    ),
                  ),
                );
              }),
          ]),
      ]),
    );
    final doDia = g[_dia] ?? const <_Item>[];
    final listaDia = <Widget>[
      _tituloDia(_dia, doDia.length),
      for (final i in doDia) _linha(i),
    ];
    if (!largo) return [grade, ...listaDia];
    return [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 560, child: grade),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: listaDia)),
      ]),
    ];
  }

  /// Agenda do dia em linha do tempo: todas as horas aparecem, mesmo sem nada marcado.
  Widget _linhaDoTempo(List<_Item> doDia) {
    final agora = DateTime.now();
    var ini = 8, fim = 20;
    for (final i in doDia) {
      final f = toDate(i.d.data()['fim']) ?? i.ini.add(Duration(minutes: toInt(i.d.data()['duracaoMin']) > 0 ? toInt(i.d.data()['duracaoMin']) : 30));
      if (i.ini.hour < ini) ini = i.ini.hour;
      if (mesmoDia(f, _dia) && f.hour + (f.minute > 0 ? 1 : 0) > fim) fim = f.hour + (f.minute > 0 ? 1 : 0);
      if (!mesmoDia(f, _dia)) fim = 24;
    }
    if (fim > 24) fim = 24;
    final hoje = mesmoDia(_dia, agora);
    return Column(children: [
      for (var h = ini; h < fim; h++)
        Builder(builder: (c) {
          final daHora = doDia.where((i) => i.ini.hour == h).toList();
          final agoraAqui = hoje && agora.hour == h;
          final passou = (hoje && h < agora.hour) || _dia.isBefore(inicioDia(agora));
          return Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 0),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: linhaCor))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 54,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('${h.toString().padLeft(2, '0')}:00',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: agoraAqui ? vermelho : (passou ? textoSuave : textoApp),
                      )),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (agoraAqui)
                      Row(children: [
                        Container(width: 8, height: 8, decoration: const BoxDecoration(color: vermelho, shape: BoxShape.circle)),
                        Expanded(child: Container(height: 2, color: vermelho)),
                        Text(' agora ${fmtHora(agora)}', style: const TextStyle(color: vermelho, fontSize: 11, fontWeight: FontWeight.w700)),
                      ]),
                    for (final i in daHora) i.d.data()['tipo'] == 'bloqueio' ? _bloqueioLinha(i) : _linha(i, compacto: true),
                    if (daHora.isEmpty)
                      Container(
                        height: 40,
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: passou ? Colors.transparent : verdeOk.withAlpha(18),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: passou ? linhaCor : verdeOk.withAlpha(70)),
                        ),
                        child: Row(children: [
                          Icon(passou ? Icons.remove : Icons.event_available, size: 16, color: passou ? textoSuave : verdeOk),
                          const SizedBox(width: 6),
                          Text(passou ? 'Sem atendimento' : 'Livre',
                              style: TextStyle(color: passou ? textoSuave : verdeOk, fontSize: 12.5, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                  ]),
                ),
              ),
            ]),
          );
        }),
    ]);
  }

  Widget _bloqueioLinha(_Item i) {
    final m = i.d.data();
    final f = toDate(m['fim']);
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: textoSuave.withAlpha(30),
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: textoSuave, width: 4)),
      ),
      child: Row(children: [
        Icon(Icons.lock_clock, size: 18, color: textoSuave),
        const SizedBox(width: 8),
        Expanded(
          child: Text('Bloqueado ${fmtHora(i.ini)}${f == null ? '' : '–${fmtHora(f)}'} • ${str(m['servicoNome']).isEmpty ? 'Agenda bloqueada' : str(m['servicoNome'])} • ${i.v.barbeariaNome}',
              style: TextStyle(color: textoSuave, fontWeight: FontWeight.w600, fontSize: 12.5)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.carregando) _assinar();
    final todos = [for (final l in _porBarb.values) ...l]..sort((a, b) => a.ini.compareTo(b.ini));
    final lista = todos.where(_passa).toList();
    final doDia = [...lista, ...todos.where((i) => i.d.data()['tipo'] == 'bloqueio')].where((i) => mesmoDia(i.ini, _dia)).toList()
      ..sort((a, b) => a.ini.compareTo(b.ini));
    return Scaffold(
      appBar: barraAzul(context, 'Minha agenda', acoes: [
        if (widget.vinculos.isNotEmpty) IconButton(tooltip: 'Bloquear horário', icon: const Icon(Icons.block), onPressed: _bloquear),
      ]),
      body: widget.carregando
          ? const Center(child: CircularProgressIndicator())
          : widget.vinculos.isEmpty
              ? const _SemVinculo()
              : Column(children: [
                  _cabecalho(),
                  Divider(height: 1, color: linhaCor),
                  Expanded(
                    child: LayoutBuilder(builder: (context, cx) {
                      final largo = cx.maxWidth >= 900;
                      return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                        _largura(
                          max: 1200,
                          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            if (!_carregou)
                              const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
                            else if (_vista == 'semana')
                              ..._vistaSemana(lista, largo)
                            else if (_vista == 'mes')
                              ..._vistaMes(lista, largo)
                            else ...[
                              const SizedBox(height: 6),
                              _linhaDoTempo(doDia),
                            ],
                          ]),
                        ),
                      ]);
                    }),
                  ),
                ]),
    );
  }

  Widget _linha(_Item i, {bool compacto = false}) {
    final m = i.d.data();
    final (fundo, borda, nome) = estiloStatus(statusDe(m));
    return InkWell(
      onTap: () => _acoes(i),
      child: Container(
        margin: compacto ? const EdgeInsets.only(top: 4) : const EdgeInsets.fromLTRB(12, 6, 12, 0),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: fundo, borderRadius: BorderRadius.circular(12), border: Border(left: BorderSide(color: borda, width: 4))),
        child: Row(children: [
          SizedBox(width: 50, child: Text(fmtHora(i.ini), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(str(m['clienteNome']), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${str(m['servicoNome'])}${widget.vinculos.length > 1 ? ' • ${i.v.barbeariaNome}' : ''}${toDouble(m['valor']) > 0 ? ' • ${brl(toDouble(m['valor']))}' : ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(20), border: Border.all(color: borda)),
            child: Text(nome, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: borda)),
          ),
        ]),
      ),
    );
  }
}

/// Abre o bloqueio de agenda do barbeiro numa barbearia.
void abrirBloqueio(BuildContext context, Vinculo v) {
  meuProfissionalId = v.profissionalId;
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      builder: (_) => BarbeariaScope(
        id: v.barbeariaId,
        builder: (context, cfg) => cfg.existe
            ? Scaffold(appBar: AppBar(title: Text('Bloquear agenda — ${v.barbeariaNome}')), body: BloqueioAgendaPage(profissionalId: v.profissionalId))
            : const Carregando(texto: 'Carregando a barbearia...'),
      ),
    ),
  );
}

/// Círculo colorido com as iniciais da barbearia (cor fixa por barbearia).
class AvatarBarbearia extends StatelessWidget {
  final Vinculo v;
  final double tamanho;
  const AvatarBarbearia({super.key, required this.v, this.tamanho = 48});
  static const _cores = [Color(0xFF1E3A8A), Color(0xFFB45309), Color(0xFF047857), Color(0xFF7C3AED), Color(0xFFBE123C), Color(0xFF0E7490)];
  @override
  Widget build(BuildContext context) {
    final partes = v.barbeariaNome.trim().split(RegExp(r'\s+')).where((p) => p.length > 2 || p == p.toUpperCase()).toList();
    final ini = (partes.isEmpty ? v.barbeariaNome : partes.take(2).map((p) => p[0]).join()).toUpperCase();
    final cor = _cores[v.barbeariaId.hashCode.abs() % _cores.length];
    return Container(
      width: tamanho,
      height: tamanho,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [cor, Color.lerp(cor, Colors.black, .35)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(tamanho * .3),
      ),
      child: Text(ini.length > 2 ? ini.substring(0, 2) : ini,
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: tamanho * .36)),
    );
  }
}

/// Cartão de uma barbearia onde o barbeiro trabalha, com atalhos.
class CartaoBarbeariaBarbeiro extends StatelessWidget {
  final Vinculo v;
  final String resumo;
  final double? largura;
  const CartaoBarbeariaBarbeiro({super.key, required this.v, required this.resumo, this.largura});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: largura,
      child: Material(
        color: superficie,
        elevation: 1,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => entrarNaBarbearia(context, v),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                AvatarBarbearia(v: v, tamanho: 44),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(v.barbeariaNome, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    Text(v.endereco.isEmpty ? 'Você: ${v.nome}' : v.endereco,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12)),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Icon(Icons.event_available, size: 16, color: verdeOk),
                const SizedBox(width: 5),
                Expanded(child: Text(resumo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 36)),
                    onPressed: () => entrarNaBarbearia(context, v),
                    child: const Text('Abrir agenda', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.outlined(tooltip: 'Bloquear horário', onPressed: () => abrirBloqueio(context, v), icon: const Icon(Icons.block, size: 18)),
                if (v.endereco.isNotEmpty)
                  IconButton.outlined(
                    tooltip: 'Como chegar',
                    onPressed: () => abrirRota(endereco: v.endereco),
                    icon: const Icon(Icons.directions, size: 18),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SemVinculo extends StatelessWidget {
  const _SemVinculo();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.store_mall_directory_outlined, size: 64, color: textoSuave),
          const SizedBox(height: 12),
          Text('Nenhuma barbearia ligada ao seu e-mail ainda', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 8),
          Text('Peça para cada barbearia onde você trabalha cadastrar o e-mail ${emailAtual()} em Equipe › Profissional. '
              'Assim que cadastrarem, a agenda delas aparece aqui automaticamente.',
              textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
        ]),
      );
}

// ============================================================================ Barbearias

// ============================================================================ Comissões

/// Aba Comissões da área do barbeiro.
class _AbaComissoes extends StatelessWidget {
  final List<Vinculo> vinculos;
  const _AbaComissoes({required this.vinculos});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: barraAzul(context, 'Minhas comissões'),
        body: vinculos.isEmpty
            ? const _SemVinculo()
            // a chave refaz as consultas quando muda a lista de barbearias
            : ComissoesBarbeiroPage(key: ValueKey(vinculos.map((v) => '${v.barbeariaId}:${v.profissionalId}').join(',')), vinculos: vinculos),
      );
}

/// Comissões de todas as barbearias: pendentes, fechadas (aguardando pagamento) e pagas, com filtros.
class ComissoesBarbeiroPage extends StatefulWidget {
  final List<Vinculo> vinculos;
  const ComissoesBarbeiroPage({super.key, required this.vinculos});
  @override
  State<ComissoesBarbeiroPage> createState() => _ComissoesBarbeiroPageState();
}

class _ComissoesBarbeiroPageState extends State<ComissoesBarbeiroPage> {
  DateTime _mes = inicioMes(DateTime.now());
  String _barb = '';
  String _sit = 'todas'; // todas | pendentes | pagas
  String _origem = 'todas'; // todas | avulso | pacote
  String _vista = 'comissoes'; // comissoes | fechamentos
  bool _verTodos = false; // mostra só os 5 últimos serviços até pedir todos
  final _dados = <String, List<Doc>>{};
  final _fechs = <String, List<Doc>>{};
  final _subs = <StreamSubscription>[];

  @override
  void initState() {
    super.initState();
    for (final v in widget.vinculos) {
      _subs.add(v.colecao('comissoes').where('profissionalId', isEqualTo: v.profissionalId).snapshots().listen((q) {
        if (mounted) setState(() => _dados[v.barbeariaId] = q.docs);
      }, onError: (_) {}));
      // fechamentos que a barbearia fez para este barbeiro (o barbeiro só lê os dele)
      _subs.add(v.colecao('fechamentos').where('profissionalId', isEqualTo: v.profissionalId).snapshots().listen((q) {
        if (mounted) setState(() => _fechs[v.barbeariaId] = q.docs);
      }, onError: (_) {}));
    }
  }

  Widget _seletorVista() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'comissoes', label: Text('Comissões'), icon: Icon(Icons.payments_outlined)),
            ButtonSegment(value: 'fechamentos', label: Text('Fechamentos e pagamentos'), icon: Icon(Icons.receipt_long_outlined)),
          ],
          selected: {_vista},
          onSelectionChanged: (s) => setState(() => _vista = s.first),
        ),
      );

  Widget _fechamentos() {
    final l = <(Vinculo, Doc)>[
      for (final v in widget.vinculos)
        if (_barb.isEmpty || v.barbeariaId == _barb)
          for (final d in _fechs[v.barbeariaId] ?? const <Doc>[]) (v, d)
    ]..sort((a, b) => (toDate(b.$2.data()['criadoEm']) ?? DateTime(2000)).compareTo(toDate(a.$2.data()['criadoEm']) ?? DateTime(2000)));
    final aReceber = l.where((e) => e.$2.data()['pagoEm'] == null).fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valorComissao']));
    final recebido = l.where((e) => e.$2.data()['pagoEm'] != null).fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valorComissao']));
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      _seletorVista(),
      _chipsBarbearias(),
      Row(children: [
        Expanded(child: Indicador(titulo: 'Fechado, a receber', valor: brl(aReceber), icone: Icons.schedule, cor: laranja)),
        Expanded(child: Indicador(titulo: 'Já recebido', valor: brl(recebido), icone: Icons.check, cor: verdeOk)),
      ]),
      if (l.isEmpty) const Vazio('Nenhum fechamento ainda.', icone: Icons.receipt_long_outlined),
      for (final (v, d) in l)
        LinhaBorda(
          cor: d.data()['pagoEm'] != null ? verdeOk : laranja,
          titulo: '${v.barbeariaNome} — ${fmtData(toDate(d.data()['periodoIni']) ?? DateTime.now())} a ${fmtData(toDate(d.data()['periodoFim']) ?? DateTime.now())}',
          subtitulo: '${toInt(d.data()['qtdAtendimentos'])} comissão(ões)'
              '${d.data()['valorPacote'] != null ? ' • pacotes ${brl(toDouble(d.data()['valorPacote']))}' : ''}\n'
              '${d.data()['pagoEm'] != null ? 'Pago em ${fmtData(toDate(d.data()['pagoEm'])!)}' : 'Aguardando pagamento${toDate(d.data()['vencimento']) != null ? ' — previsto ${fmtData(toDate(d.data()['vencimento'])!)}' : ''}'}',
          trailing: Text(brl(toDouble(d.data()['valorComissao'])), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
    ]);
  }

  Widget _chipsBarbearias() => widget.vinculos.length <= 1
      ? const SizedBox.shrink()
      : SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(children: [
            Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: const Text('Todas'), selected: _barb.isEmpty, onSelected: (_) => setState(() => _barb = ''))),
            for (final v in widget.vinculos)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(v.barbeariaNome), selected: _barb == v.barbeariaId, onSelected: (_) => setState(() => _barb = v.barbeariaId)),
              ),
          ]),
        );

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_vista == 'fechamentos') return _fechamentos();
    final fim = proximoMes(_mes);
    final itens = <(Vinculo, Doc)>[];
    for (final v in widget.vinculos) {
      if (_barb.isNotEmpty && v.barbeariaId != _barb) continue;
      for (final d in _dados[v.barbeariaId] ?? const <Doc>[]) {
        final dt = toDate(d.data()['data']);
        if (dt == null || dt.isBefore(_mes) || !dt.isBefore(fim)) continue;
        final paga = d.data()['pagaEm'] != null;
        if (_sit == 'pendentes' && paga) continue;
        if (_sit == 'pagas' && !paga) continue;
        final pacote = d.data()['origem'] == 'pacote';
        if (_origem == 'pacote' && !pacote) continue;
        if (_origem == 'avulso' && pacote) continue;
        itens.add((v, d));
      }
    }
    // serviços avulsos x pacotes (estornos entram negativos e descontam o serviço)
    int conta(Iterable<(Vinculo, Doc)> l) => l.fold<int>(0, (a, e) => a + (toDouble(e.$2.data()['valor']) < 0 ? -1 : 1));
    double soma(Iterable<(Vinculo, Doc)> l) => l.fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valor']));
    final deAvulso = itens.where((e) => e.$2.data()['origem'] != 'pacote' && e.$2.data()['origem'] != 'gorjeta');
    final dePacote = itens.where((e) => e.$2.data()['origem'] == 'pacote');
    itens.sort((a, b) => toDate(b.$2.data()['data'])!.compareTo(toDate(a.$2.data()['data'])!));
    final total = itens.fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valor']));
    final pagas = itens.where((e) => e.$2.data()['pagaEm'] != null).fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valor']));
    // visão consolidada: total do mês em cada barbearia
    final porBarbearia = <String, double>{};
    for (final (v, d) in itens) {
      porBarbearia[v.barbeariaNome] = (porBarbearia[v.barbeariaNome] ?? 0) + toDouble(d.data()['valor']);
    }
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      _seletorVista(),
      SeletorMes(mes: _mes, onChanged: (m) => setState(() => _mes = m)),
      _chipsBarbearias(),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 'todas', label: Text('Todas')), ButtonSegment(value: 'pendentes', label: Text('A receber')), ButtonSegment(value: 'pagas', label: Text('Pagas'))],
          selected: {_sit},
          onSelectionChanged: (s) => setState(() => _sit = s.first),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Wrap(spacing: 6, children: [
          for (final o in const [('todas', 'Todos os serviços'), ('avulso', 'Avulsos'), ('pacote', 'De pacotes')])
            ChoiceChip(label: Text(o.$2), selected: _origem == o.$1, onSelected: (_) => setState(() => _origem = o.$1)),
        ]),
      ),
      Row(children: [
        Expanded(child: Indicador(titulo: 'Serviços avulsos (${conta(deAvulso)})', valor: brl(soma(deAvulso)), icone: Icons.content_cut)),
        Expanded(child: Indicador(titulo: 'Serviços de pacote (${conta(dePacote)})', valor: brl(soma(dePacote)), icone: Icons.card_giftcard, cor: azulMarinho)),
      ]),
      Row(children: [
        Expanded(child: Indicador(titulo: 'Comissões no mês', valor: brl(total), icone: Icons.payments)),
        Expanded(child: Indicador(titulo: 'Pagas', valor: brl(pagas), icone: Icons.check, cor: verdeOk)),
        Expanded(child: Indicador(titulo: 'A receber', valor: brl(total - pagas), icone: Icons.schedule, cor: laranja)),
      ]),
      if (_barb.isEmpty && porBarbearia.length > 1)
        Card(
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Por barbearia', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              for (final e in porBarbearia.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [Expanded(child: Text(e.key)), Text(brl(e.value), style: const TextStyle(fontWeight: FontWeight.w700))]),
                ),
            ]),
          ),
        ),
      if (itens.isEmpty) const Vazio('Nenhuma comissão neste mês.', icone: Icons.payments_outlined),
      if (itens.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(_verTodos || itens.length <= 5 ? 'Serviços realizados (${itens.length})' : 'Últimos 5 serviços realizados',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5)),
        ),
      for (final (v, d) in _verTodos ? itens : itens.take(5))
        LinhaBorda(
          cor: d.data()['pagaEm'] != null ? verdeOk : (d.data()['fechamentoId'] != null ? azulMarinho : laranja),
          titulo: str(d.data()['descricao']),
          subtitulo: '${fmtDataHora(toDate(d.data()['data'])!)} • ${v.barbeariaNome} • ${d.data()['origem'] == 'pacote' ? 'pacote ${str(d.data()['pacoteNome'])} • ' : ''}${fmtNum(toDouble(d.data()['pct']))}% de ${brl(toDouble(d.data()['valorBase']))}\n'
              '${d.data()['pagaEm'] != null ? 'Paga em ${fmtData(toDate(d.data()['pagaEm'])!)}' : (d.data()['fechamentoId'] != null ? 'Fechada — aguardando pagamento' : 'Pendente (ainda não fechada)')}',
          trailing: Text(brl(toDouble(d.data()['valor'])), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      if (itens.length > 5)
        Center(
          child: TextButton(
            onPressed: () => setState(() => _verTodos = !_verTodos),
            child: Text(_verTodos ? 'Mostrar só os 5 últimos' : 'Ver todos (${itens.length})'),
          ),
        ),
    ]);
  }
}

// ============================================================================ Perfil e assinatura

class _PerfilBarbeiroHub extends StatelessWidget {
  final Map<String, dynamic>? conta;
  final List<Vinculo> vinculos;
  const _PerfilBarbeiroHub({required this.conta, required this.vinculos});

  @override
  Widget build(BuildContext context) {
    final nome = str(auth.currentUser?.displayName).trim().isEmpty ? 'Barbeiro' : auth.currentUser!.displayName!.trim();
    // quem assinou o plano antigo precisa cancelar no Google Play (o app não consegue cancelar por ele)
    final assinaturaAntiga = !kIsWeb && assinaturaBarbeiroPaga(conta) && str(conta?['assinaturaProduto']).isNotEmpty;
    final cor = azulMarinho;
    return Scaffold(
      appBar: barraAzul(context, 'Perfil'),
      body: ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 28), children: [
        _largura(
          max: 760,
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _cartao(
              child: Row(children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: cor,
                  child: Text(nome[0].toUpperCase(), style: TextStyle(color: _sobre(cor), fontSize: 24, fontWeight: FontWeight.w900)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(nome, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                    Text(emailAtual(), style: TextStyle(color: textoSuave)),
                  ]),
                ),
              ]),
            ),
            if (assinaturaAntiga) ...[
              _secao('Assinatura'),
              _cartao(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('A área do barbeiro agora é grátis. Cancele a sua assinatura no Google Play para não haver nova cobrança.', style: TextStyle(color: textoSuave)),
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse('https://play.google.com/store/account/subscriptions?package=com.barberbill.pro&sku=${str(conta?['assinaturaProduto'])}'),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('Cancelar no Google Play'),
                  ),
                ]),
              ),
            ],
            _secao('Minhas barbearias (${vinculos.length})'),
            if (vinculos.isEmpty)
              _cartao(child: Text('Nenhuma ainda — peça para a barbearia cadastrar o seu e-mail na equipe.', style: TextStyle(color: textoSuave)))
            else
              for (final v in vinculos)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: CartaoBarbeariaBarbeiro(v: v, resumo: 'Você atende como ${v.nome.isEmpty ? 'barbeiro' : v.nome}'),
                ),
            _secao('Preferências'),
            ValueListenableBuilder<bool>(
              valueListenable: barbeiroAgendaInicial,
              builder: (c, v, _) => _cartao(
                padding: EdgeInsets.zero,
                child: SwitchListTile(
                  secondary: const Icon(Icons.calendar_month),
                  title: const Text('Abrir o app direto na Agenda', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Desligado: abre no Início.'),
                  value: v,
                  onChanged: salvarPrefBarbeiro,
                ),
              ),
            ),
            const ItemTema(),
            const ItensConta(),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: vermelho, side: const BorderSide(color: vermelho), minimumSize: const Size.fromHeight(48)),
              onPressed: () async {
                if (await confirmar(context, 'Sair da sua conta?', ok: 'Sair')) await sairDaConta();
              },
              icon: const Icon(Icons.logout),
              label: const Text('Sair da conta', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ]),
    );
  }
}
