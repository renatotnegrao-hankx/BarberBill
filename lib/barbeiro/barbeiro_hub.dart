import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../aluguel/aluguel.dart';
import '../core/abas.dart';
import '../core/conta.dart';
import '../core/pendentes.dart';
import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/perfil.dart' show ItemTema, sairDaConta;
import '../core/planos.dart';
import '../core/util.dart';
import '../core/vinculos.dart';
import '../core/widgets.dart';
import '../financeiro/financeiro_hankx.dart';
import '../pro/agenda_equipe.dart' show estiloStatus, statusDe;
import '../pro/agenda_pro.dart' show NovoAgendamentoProPage;
import '../pro/assinatura_pro.dart' show AssinaturaProService;
import '../pro/barbeiro_app.dart' show BarbeiroShell;
import '../pro/pro_app.dart' show barraAzul, abrirTelaAzul;

/// Conta do barbeiro (independente das barbearias): barbeiros/{uid}.
/// Guarda o teste grátis e a assinatura do plano do barbeiro (só o servidor muda a assinatura).
DocumentReference<Map<String, dynamic>> contaBarbeiroRef() => db.collection('barbeiros').doc(auth.currentUser!.uid);

bool planoBarbeiroAtivo(Map<String, dynamic>? m) {
  if (m == null) return false;
  final agora = DateTime.now();
  return (toDate(m['trialAte'])?.isAfter(agora) ?? false) || (toDate(m['assinaturaAte'])?.isAfter(agora) ?? false);
}

bool assinaturaBarbeiroPaga(Map<String, dynamic>? m) => toDate(m?['assinaturaAte'])?.isAfter(DateTime.now()) ?? false;

/// Cria a conta do barbeiro com 30 dias de teste na primeira vez (as regras do banco só permitem uma vez).
Future<void> garantirContaBarbeiro() async {
  final ref = contaBarbeiroRef();
  final s = await ref.get();
  if (s.exists) return;
  final agora = DateTime.now();
  await ref.set({
    'email': emailAtual(),
    'nome': str(auth.currentUser?.displayName),
    'trialInicio': Timestamp.fromDate(agora),
    'trialAte': Timestamp.fromDate(agora.add(const Duration(days: diasTeste))),
    'criadoEm': FieldValue.serverTimestamp(),
  });
}

/// Financeiro individual do barbeiro: lançamentos próprios + comissões (a receber) e aluguéis (a pagar) só para leitura.
FinanceiroEspaco espacoBarbeiro(List<Vinculo> vinculos, {required bool podeEditar}) {
  final uid = auth.currentUser!.uid;
  return FinanceiroEspaco(
    titulo: 'do barbeiro',
    lancamentos: db.collection('barbeiros').doc(uid).collection('lancamentos'),
    config: db.collection('barbeiros').doc(uid).collection('fin_config').doc('geral'),
    categoriasReceber: const ['Comissões', 'Atendimentos particulares', 'Gorjetas', 'Outros recebimentos'],
    categoriasPagar: const ['Aluguel de cadeira', 'Material próprio', 'Transporte', 'Alimentação', 'Impostos (MEI)', 'Cursos', 'Outras despesas'],
    extras: extrasBarbeiro(vinculos),
    podeEditar: podeEditar,
  );
}

/// Comissões de todas as barbearias (a receber) e aluguéis confirmados (a pagar), no formato de lançamento.
Stream<List<Map<String, dynamic>>> extrasBarbeiro(List<Vinculo> vinculos) {
  final ctl = StreamController<List<Map<String, dynamic>>>();
  final porFonte = <String, List<Map<String, dynamic>>>{};
  final subs = <StreamSubscription>[];
  void emitir() => ctl.add([for (final l in porFonte.values) ...l]);
  for (final v in vinculos) {
    subs.add(v.colecao('comissoes').where('profissionalId', isEqualTo: v.profissionalId).snapshots().listen((q) {
      porFonte['c_${v.barbeariaId}'] = [
        for (final d in q.docs)
          {
            'id': 'com_${v.barbeariaId}_${d.id}',
            'tipo': toDouble(d.data()['valor']) >= 0 ? 'receber' : 'pagar',
            'valor': toDouble(d.data()['valor']).abs(),
            'descricao': 'Comissão ${v.barbeariaNome}: ${str(d.data()['descricao'])}',
            'categoria': 'Comissões',
            'vencimento': d.data()['data'],
            'status': d.data()['pagaEm'] != null ? 'pago' : 'aberto',
            'dataPagamento': d.data()['pagaEm'],
            'origemCurta': v.barbeariaNome,
            'origemTxt': d.data()['pagaEm'] != null
                ? 'Comissão paga pela ${v.barbeariaNome}.'
                : (d.data()['fechamentoId'] != null ? 'Comissão fechada pela ${v.barbeariaNome}; aguardando pagamento.' : 'Comissão a receber da ${v.barbeariaNome}.'),
          },
      ];
      emitir();
    }, onError: (_) {}));
  }
  subs.add(alugueisRef.where('locatarioUid', isEqualTo: auth.currentUser?.uid).snapshots().listen((q) {
    porFonte['alugueis'] = [
      for (final d in q.docs.where((d) => d.data()['status'] == 'confirmado'))
        {
          'id': 'alu_${d.id}',
          'tipo': 'pagar',
          'valor': toDouble(d.data()['valor']),
          'descricao': 'Aluguel ${str(d.data()['cadeiraNome'])} — ${str(d.data()['barbeariaNome'])}',
          'categoria': 'Aluguel de cadeira',
          'vencimento': d.data()['inicio'],
          'status': d.data()['pagamentoStatus'] == 'pago' ? 'pago' : 'aberto',
          'dataPagamento': d.data()['pagoEm'],
          'origemCurta': 'aluguel',
          'origemTxt': 'Aluguel confirmado pela ${str(d.data()['barbeariaNome'])}. O pagamento é confirmado pela barbearia.',
        },
    ];
    emitir();
  }, onError: (_) {}));
  ctl.onCancel = () {
    for (final s in subs) {
      s.cancel();
    }
  };
  return ctl.stream;
}

/// Área do barbeiro: agenda unificada de todas as barbearias ligadas ao e-mail dele, barbearias,
/// aluguel de cadeiras, financeiro individual e perfil/assinatura.
class BarbeiroHub extends StatefulWidget {
  const BarbeiroHub({super.key});
  @override
  State<BarbeiroHub> createState() => _BarbeiroHubState();
}

class _BarbeiroHubState extends State<BarbeiroHub> {
  int _aba = 0;
  final _assinatura = AssinaturaProService(barbeiro: true);
  late final _pilhas = PilhasAbas(5, () {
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
    _assinatura
      ..onMensagem = (m) {
        if (mounted) aviso(context, m);
      }
      ..iniciar();
  }

  @override
  void dispose() {
    _assinatura.encerrar();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Vinculo>>(
      stream: meusVinculosCache,
      builder: (context, vs) {
        final vinculos = vs.data ?? const <Vinculo>[];
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: contaBarbeiroRef().snapshots(),
          builder: (context, cs) {
            final conta = cs.data?.data();
            final plano = planoBarbeiroAtivo(conta);
            final paginas = [
              AgendaUnificadaPage(vinculos: vinculos, carregando: !vs.hasData, plano: plano, irParaPlano: () => setState(() => _aba = 4)),
              _BarbeariasPage(vinculos: vinculos, carregando: !vs.hasData),
              const LocatarioHomePage(),
              _FinanceiroBarbeiro(vinculos: vinculos, plano: plano, irParaPlano: () => setState(() => _aba = 4)),
              _PerfilBarbeiroHub(conta: conta, servico: _assinatura, vinculos: vinculos),
            ];
            return _pilhas.comVoltar(aba: _aba, irParaPrimeira: () => setState(() => _aba = 0), child: Scaffold(
              body: IndexedStack(index: _aba, children: [for (var i = 0; i < paginas.length; i++) _pilhas.aba(i, paginas[i])]),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _aba,
                onDestinationSelected: _ir,
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Agenda'),
                  NavigationDestination(icon: Icon(Icons.store_outlined), selectedIcon: Icon(Icons.store), label: 'Barbearias'),
                  NavigationDestination(icon: Icon(Icons.chair_outlined), selectedIcon: Icon(Icons.chair), label: 'Cadeiras'),
                  NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'Financeiro'),
                  NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Perfil'),
                ],
              ),
            ));
          },
        );
      },
    );
  }

  late final Stream<List<Vinculo>> meusVinculosCache = meusVinculos().asBroadcastStream();
}

/// Entra numa barbearia específica (agenda em grade, novo agendamento, bloqueios, comissões daquela casa).
void entrarNaBarbearia(BuildContext context, Vinculo v) {
  meuProfissionalId = v.profissionalId;
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      builder: (_) => BarbeariaScope(
        id: v.barbeariaId,
        builder: (context, cfg) => cfg.existe ? BarbeiroShell(key: ValueKey('b${v.barbeariaId}'), voltar: true) : const Carregando(texto: 'Carregando a barbearia...'),
      ),
    ),
  );
}

/// Executa uma ação de agenda no contexto de uma barbearia (os serviços usam a barbearia atual).
Future<void> _naBarbearia(Vinculo v, Future<void> Function() f) async {
  barbeariaId = v.barbeariaId;
  meuProfissionalId = v.profissionalId;
  await f();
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
  final bool plano;
  final VoidCallback irParaPlano;
  const AgendaUnificadaPage({super.key, required this.vinculos, required this.carregando, required this.plano, required this.irParaPlano});
  @override
  State<AgendaUnificadaPage> createState() => _AgendaUnificadaPageState();
}

class _AgendaUnificadaPageState extends State<AgendaUnificadaPage> {
  String _barb = ''; // '' = todas
  String _periodo = 'hoje'; // hoje | semana | mes | periodo (abre no dia de hoje)
  String _status = 'todos'; // todos | aceitar | confirmados | concluidos | cancelados
  DateTime _de = inicioDia(DateTime.now());
  DateTime _ate = inicioDia(DateTime.now()).add(const Duration(days: 6));
  final _subs = <StreamSubscription>[];
  final _porBarb = <String, List<_Item>>{};
  String _chave = '';
  bool _carregou = false;

  (DateTime, DateTime) get _faixa {
    final h = inicioDia(DateTime.now());
    return switch (_periodo) {
      'hoje' => (h, h.add(const Duration(days: 1))),
      'semana' => (h, h.add(const Duration(days: 7))),
      'mes' => (h, h.add(const Duration(days: 31))),
      _ => (_de, _ate.add(const Duration(days: 1))),
    };
  }

  bool get _todasLiberado => widget.plano || widget.vinculos.length <= 1;

  List<Vinculo> get _ativos {
    if (_barb.isNotEmpty) return widget.vinculos.where((v) => v.barbeariaId == _barb).toList();
    if (!_todasLiberado) return widget.vinculos.take(1).toList();
    return widget.vinculos;
  }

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
        _porBarb[v.barbeariaId] = [for (final d in q.docs.where((d) => d.data()['tipo'] != 'bloqueio')) _Item(v, d)];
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

  bool _passa(_Item i) {
    final m = i.d.data();
    final st = str(m['status']);
    return switch (_status) {
      'aceitar' => st == 'agendado' && m['confirmado'] != true,
      'confirmados' => (st == 'agendado' && m['confirmado'] == true) || st == 'em_atendimento',
      'concluidos' => st == 'concluido',
      'cancelados' => st == 'cancelado' || st == 'faltou' || st == 'recusado',
      _ => st != 'cancelado' && st != 'recusado',
    };
  }

  Future<void> _acoes(_Item i) async {
    final m = i.d.data();
    final st = str(m['status']);
    final futuro = i.ini.isAfter(DateTime.now());
    final pendente = st == 'agendado' && m['confirmado'] != true;
    final liberada = await i.v.barbearia.get().then((s) => AppConfig.fromMap(s.id, s.data() ?? {}).ativa).catchError((_) => false);
    if (!mounted) return;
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
          if (!liberada)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('A assinatura desta barbearia está vencida: a agenda dela está só para consulta.', style: TextStyle(color: vermelho)),
            ),
          if (liberada && pendente && futuro)
            ListTile(
              leading: const Icon(Icons.check_circle, color: verdeOk),
              title: const Text('Aceitar atendimento'),
              subtitle: const Text('O cliente recebe o aviso de que foi aceito.'),
              onTap: () async {
                Navigator.pop(c);
                await _seguro(() => AgendaService.responder(i.d, aceitar: true), 'Atendimento aceito — o cliente foi avisado.');
              },
            ),
          if (liberada && pendente && futuro)
            ListTile(
              leading: const Icon(Icons.block, color: vermelho),
              title: const Text('Recusar atendimento'),
              subtitle: const Text('O cliente recebe o aviso com o motivo e o horário fica livre.'),
              onTap: () async {
                Navigator.pop(c);
                try {
                  if (await AgendaService.recusarComMotivo(context, i.d) && mounted) aviso(context, 'Atendimento recusado — o cliente foi avisado.');
                } catch (e) {
                  if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
                }
              },
            ),
          if (liberada && st == 'agendado' && !futuro)
            ListTile(
              leading: const Icon(Icons.content_cut, color: Color(0xFF3B82F6)),
              title: const Text('Em atendimento'),
              onTap: () async {
                Navigator.pop(c);
                await _seguro(() => AgendaService.mudarStatus(i.d, 'em_atendimento'), 'Status atualizado.');
              },
            ),
          if (liberada && st == 'agendado' && futuro)
            ListTile(
              leading: Icon(Icons.edit_calendar, color: douradoTexto),
              title: const Text('Reagendar'),
              onTap: () {
                Navigator.pop(c);
                meuProfissionalId = i.v.profissionalId;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => BarbeariaScope(
                      id: i.v.barbeariaId,
                      builder: (context, cfg) => NovoAgendamentoProPage(dia: inicioDia(i.ini), profissionalId: i.v.profissionalId, remarcar: i.d),
                    ),
                  ),
                );
              },
            ),
          if (liberada && st == 'agendado' && futuro && !pendente)
            ListTile(
              leading: const Icon(Icons.event_busy, color: vermelho),
              title: const Text('Cancelar atendimento'),
              subtitle: const Text('O horário é liberado e o cliente vê o cancelamento.'),
              onTap: () async {
                Navigator.pop(c);
                if (await confirmar(context, 'Cancelar o atendimento de ${m['clienteNome']} em ${fmtDataHora(i.ini)}?', ok: 'Cancelar atendimento')) {
                  await _seguro(() => _naBarbearia(i.v, () => AgendaService.cancelar(i.d.id, por: 'barbeiro')), 'Atendimento cancelado.');
                }
              },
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

  Future<void> _seguro(Future<void> Function() f, String ok) async {
    try {
      await f();
      if (mounted) aviso(context, ok);
    } catch (e) {
      if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.carregando) _assinar();
    final todos = [for (final l in _porBarb.values) ...l]..sort((a, b) => a.ini.compareTo(b.ini));
    final lista = todos.where(_passa).toList();
    final agora = DateTime.now();
    final prox = primeiroOuNulo(todos.where((i) => i.d.data()['status'] == 'agendado' && i.ini.isAfter(agora)));
    final aceitar = todos.where((i) => i.d.data()['status'] == 'agendado' && i.d.data()['confirmado'] != true && i.ini.isAfter(agora)).length;
    final grupos = <DateTime, List<_Item>>{};
    for (final i in lista) {
      grupos.putIfAbsent(inicioDia(i.ini), () => []).add(i);
    }
    return Scaffold(
      appBar: barraAzul(context, 'Minha agenda'),
      body: widget.carregando
          ? const Center(child: CircularProgressIndicator())
          : widget.vinculos.isEmpty
              ? const _SemVinculo()
              : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                  PendentesAceite(
                    fontes: [
                      for (final v in widget.vinculos)
                        FontePendentes(barbeariaId: v.barbeariaId, barbeariaNome: v.barbeariaNome, profissionalId: v.profissionalId),
                    ],
                    por: 'barbeiro',
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: Row(children: [
                      if (widget.vinculos.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            avatar: _todasLiberado ? null : const Icon(Icons.lock, size: 16),
                            label: const Text('Todas as barbearias'),
                            selected: _barb.isEmpty && _todasLiberado,
                            onSelected: (_) => _todasLiberado ? setState(() => _barb = '') : widget.irParaPlano(),
                          ),
                        ),
                      for (final v in widget.vinculos)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(v.barbeariaNome),
                            selected: _barb == v.barbeariaId || (_barb.isEmpty && !_todasLiberado && v == widget.vinculos.first) || widget.vinculos.length == 1,
                            onSelected: (_) => setState(() => _barb = v.barbeariaId),
                          ),
                        ),
                    ]),
                  ),
                  if (!_todasLiberado)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                      child: InkWell(
                        onTap: widget.irParaPlano,
                        child: Text('Ver todas as barbearias numa agenda só faz parte do plano do barbeiro (${brl(precoBarbeiroMensal)}/mês). Toque para assinar.',
                            style: TextStyle(color: douradoTexto, fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final (k, t) in const [('hoje', 'Hoje'), ('semana', '7 dias'), ('mes', '30 dias'), ('periodo', 'Período')])
                        ChoiceChip(
                          label: Text(k == 'periodo' && _periodo == 'periodo' ? '${fmtDataCurta(_de)}–${fmtDataCurta(_ate)}' : t),
                          selected: _periodo == k,
                          onSelected: (_) async {
                            if (k == 'periodo') {
                              final r = await showDateRangePicker(
                                context: context,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                                initialDateRange: DateTimeRange(start: _de, end: _ate),
                              );
                              if (r == null) return;
                              _de = inicioDia(r.start);
                              _ate = inicioDia(r.end);
                            }
                            setState(() => _periodo = k);
                          },
                        ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final (k, t) in [
                          ('todos', 'Todos'),
                          ('aceitar', 'A aceitar${aceitar > 0 ? ' ($aceitar)' : ''}'),
                          ('confirmados', 'Confirmados'),
                          ('concluidos', 'Concluídos'),
                          ('cancelados', 'Cancelados'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: FilterChip(label: Text(t), selected: _status == k, onSelected: (_) => setState(() => _status = k)),
                          ),
                      ]),
                    ),
                  ),
                  if (prox != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(gradient: LinearGradient(colors: gradTema), borderRadius: BorderRadius.circular(16)),
                      child: Row(children: [
                        const Icon(Icons.schedule, color: Colors.white),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('Próximo atendimento', style: TextStyle(color: Colors.white70, fontSize: 12)),
                            Text('${str(prox.d.data()['clienteNome'])} • ${fmtDiaSemana(prox.ini)} ${fmtDataCurta(prox.ini)} às ${fmtHora(prox.ini)}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                            Text('${str(prox.d.data()['servicoNome'])} • ${prox.v.barbeariaNome}', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                          ]),
                        ),
                      ]),
                    ),
                  if (!_carregou)
                    const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
                  else if (lista.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(30),
                      child: Center(child: Text('Nenhum atendimento neste período.', style: TextStyle(color: textoSuave))),
                    ),
                  for (final e in grupos.entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 2),
                      child: Text('${fmtDiaSemana(e.key)}, ${fmtData(e.key)}${mesmoDia(e.key, agora) ? ' (hoje)' : ''}',
                          style: TextStyle(color: textoSuave, fontWeight: FontWeight.w800)),
                    ),
                    for (final i in e.value) _linha(i),
                  ],
                ]),
    );
  }

  Widget _linha(_Item i) {
    final m = i.d.data();
    final (fundo, borda, nome) = estiloStatus(statusDe(m));
    return InkWell(
      onTap: () => _acoes(i),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: fundo, borderRadius: BorderRadius.circular(12), border: Border(left: BorderSide(color: borda, width: 4))),
        child: Row(children: [
          SizedBox(width: 50, child: Text(fmtHora(i.ini), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(str(m['clienteNome']), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${str(m['servicoNome'])} • ${i.v.barbeariaNome}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
              if (i.v.endereco.isNotEmpty)
                Text(i.v.endereco, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 11.5)),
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
              'Assim que cadastrarem, a agenda delas aparece aqui automaticamente.\n\nEnquanto isso, você pode procurar cadeiras para alugar e usar o seu financeiro.',
              textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
        ]),
      );
}

// ============================================================================ Barbearias

class _BarbeariasPage extends StatelessWidget {
  final List<Vinculo> vinculos;
  final bool carregando;
  const _BarbeariasPage({required this.vinculos, required this.carregando});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: barraAzul(context, 'Minhas barbearias'),
      body: carregando
          ? const Center(child: CircularProgressIndicator())
          : vinculos.isEmpty
              ? const _SemVinculo()
              : ListView(padding: const EdgeInsets.all(12), children: [
                  for (final v in vinculos)
                    Card(
                      child: ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.store)),
                        title: Text(v.barbeariaNome, style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text([if (v.endereco.isNotEmpty) v.endereco, 'Você: ${v.nome}'].join('\n')),
                        isThreeLine: v.endereco.isNotEmpty,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => entrarNaBarbearia(context, v),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text('Toque numa barbearia para ver a agenda em grade, marcar ou bloquear horários e ver as comissões dela. '
                        'Cada barbearia só enxerga os próprios atendimentos.',
                        style: TextStyle(color: textoSuave, fontSize: 12.5)),
                  ),
                ]),
    );
  }
}

// ============================================================================ Financeiro

class _FinanceiroBarbeiro extends StatelessWidget {
  final List<Vinculo> vinculos;
  final bool plano;
  final VoidCallback irParaPlano;
  const _FinanceiroBarbeiro({required this.vinculos, required this.plano, required this.irParaPlano});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: barraAzul(context, 'Meu financeiro', acoes: [
        IconButton(
          tooltip: 'Comissões',
          icon: const Icon(Icons.payments_outlined),
          onPressed: () => abrirTelaAzul(context, 'Minhas comissões', ComissoesBarbeiroPage(vinculos: vinculos)),
        ),
      ]),
      body: Column(children: [
        if (!plano)
          Material(
            color: tintAmarelo,
            child: ListTile(
              leading: const Icon(Icons.lock_outline, color: laranja),
              title: const Text('Financeiro só para consulta', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('Para lançar contas a pagar e a receber, assine o plano do barbeiro (${brl(precoBarbeiroMensal)}/mês).'),
              trailing: const Icon(Icons.chevron_right),
              onTap: irParaPlano,
            ),
          ),
        Expanded(
          child: FinanceiroHankxPage(
            key: ValueKey('finb_${vinculos.length}_$plano'),
            espaco: espacoBarbeiro(vinculos, podeEditar: plano),
          ),
        ),
      ]),
    );
  }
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
  final _dados = <String, List<Doc>>{};
  final _subs = <StreamSubscription>[];

  @override
  void initState() {
    super.initState();
    for (final v in widget.vinculos) {
      _subs.add(v.colecao('comissoes').where('profissionalId', isEqualTo: v.profissionalId).snapshots().listen((q) {
        if (mounted) setState(() => _dados[v.barbeariaId] = q.docs);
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
        itens.add((v, d));
      }
    }
    itens.sort((a, b) => toDate(b.$2.data()['data'])!.compareTo(toDate(a.$2.data()['data'])!));
    final total = itens.fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valor']));
    final pagas = itens.where((e) => e.$2.data()['pagaEm'] != null).fold<double>(0, (a, e) => a + toDouble(e.$2.data()['valor']));
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      SeletorMes(mes: _mes, onChanged: (m) => setState(() => _mes = m)),
      if (widget.vinculos.length > 1)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: const Text('Todas'), selected: _barb.isEmpty, onSelected: (_) => setState(() => _barb = ''))),
            for (final v in widget.vinculos)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(v.barbeariaNome), selected: _barb == v.barbeariaId, onSelected: (_) => setState(() => _barb = v.barbeariaId)),
              ),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 'todas', label: Text('Todas')), ButtonSegment(value: 'pendentes', label: Text('A receber')), ButtonSegment(value: 'pagas', label: Text('Pagas'))],
          selected: {_sit},
          onSelectionChanged: (s) => setState(() => _sit = s.first),
        ),
      ),
      Row(children: [
        Expanded(child: Indicador(titulo: 'Comissões no mês', valor: brl(total), icone: Icons.payments)),
        Expanded(child: Indicador(titulo: 'Pagas', valor: brl(pagas), icone: Icons.check, cor: verdeOk)),
        Expanded(child: Indicador(titulo: 'A receber', valor: brl(total - pagas), icone: Icons.schedule, cor: laranja)),
      ]),
      if (itens.isEmpty) const Vazio('Nenhuma comissão neste mês.', icone: Icons.payments_outlined),
      for (final (v, d) in itens)
        LinhaBorda(
          cor: d.data()['pagaEm'] != null ? verdeOk : (d.data()['fechamentoId'] != null ? azulMarinho : laranja),
          titulo: str(d.data()['descricao']),
          subtitulo: '${fmtDataHora(toDate(d.data()['data'])!)} • ${v.barbeariaNome} • ${fmtNum(toDouble(d.data()['pct']))}% de ${brl(toDouble(d.data()['valorBase']))}\n'
              '${d.data()['pagaEm'] != null ? 'Paga em ${fmtData(toDate(d.data()['pagaEm'])!)}' : (d.data()['fechamentoId'] != null ? 'Fechada — aguardando pagamento' : 'Pendente (ainda não fechada)')}',
          trailing: Text(brl(toDouble(d.data()['valor'])), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
    ]);
  }
}

// ============================================================================ Perfil e plano

class _PerfilBarbeiroHub extends StatefulWidget {
  final Map<String, dynamic>? conta;
  final AssinaturaProService servico;
  final List<Vinculo> vinculos;
  const _PerfilBarbeiroHub({required this.conta, required this.servico, required this.vinculos});
  @override
  State<_PerfilBarbeiroHub> createState() => _PerfilBarbeiroHubState();
}

class _PerfilBarbeiroHubState extends State<_PerfilBarbeiroHub> {
  bool _anual = false;
  bool _ocupado = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.conta;
    final pago = assinaturaBarbeiroPaga(c);
    final teste = !pago && (toDate(c?['trialAte'])?.isAfter(DateTime.now()) ?? false);
    final dias = teste ? toDate(c!['trialAte'])!.difference(DateTime.now()).inDays + 1 : 0;
    final situacao = pago
        ? 'Plano ativo até ${fmtData(toDate(c!['assinaturaAte'])!)}${c['assinaturaStatus'] == 'SUBSCRIPTION_STATE_CANCELED' ? ' (cancelado, não renova)' : ''}'
        : teste
            ? 'Teste grátis: faltam $dias dia(s)'
            : (c == null ? 'Preparando sua conta...' : 'Sem plano ativo');
    return Scaffold(
      appBar: barraAzul(context, 'Perfil'),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: Text(str(auth.currentUser?.displayName).isEmpty ? 'Barbeiro' : auth.currentUser!.displayName!, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${emailAtual()}\n${widget.vinculos.length} barbearia(s) vinculada(s)'),
          isThreeLine: true,
        ),
        Card(
          margin: const EdgeInsets.all(12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Plano do barbeiro', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              Text(situacao, style: TextStyle(color: pago || teste ? verdeOk : vermelho, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final t in const [
                'Agenda unificada de todas as barbearias',
                'Financeiro individual: contas a pagar e a receber',
                'Comissões consolidadas por período e barbearia',
                'Independente da assinatura da barbearia (sem cobrança dupla)',
              ])
                Row(children: [const Icon(Icons.check, color: verdeOk, size: 18), const SizedBox(width: 6), Expanded(child: Text(t))]),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: false, label: Text('Mensal ${brl(precoBarbeiroMensal)}')),
                  ButtonSegment(value: true, label: Text('Anual ${brl(precoBarbeiroAnual)}')),
                ],
                selected: {_anual},
                onSelectionChanged: (v) => setState(() => _anual = v.first),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _ocupado || pago
                    ? null
                    : () async {
                        setState(() => _ocupado = true);
                        final msg = await widget.servico.comprar(_anual ? produtoBarbeiroAnual : produtoBarbeiroMensal);
                        if (!mounted) return;
                        setState(() => _ocupado = false);
                        if (msg != null) aviso(context, msg);
                      },
                child: Text(pago ? 'Plano ativo' : 'Assinar plano ${_anual ? 'anual' : 'mensal'}'),
              ),
              if (!kIsWeb && str(c?['assinaturaStatus']).isNotEmpty)
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.parse('https://play.google.com/store/account/subscriptions?package=com.barberbill.pro&sku=${str(c?['assinaturaProduto'])}'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('Gerenciar ou cancelar no Google Play'),
                ),
              Text('Sem o plano, você continua atendendo em cada barbearia (a assinatura dela cobre isso) e alugando cadeiras.',
                  style: TextStyle(color: textoSuave, fontSize: 12)),
            ]),
          ),
        ),
        const ItemTema(),
        const ItensConta(),
        ListTile(leading: const Icon(Icons.logout), title: const Text('Sair'), onTap: sairDaConta),
      ]),
    );
  }
}
