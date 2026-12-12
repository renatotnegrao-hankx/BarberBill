import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../aluguel/aluguel.dart';
import '../core/abas.dart';
import '../core/conta.dart';
import '../core/localizacao.dart' show abrirRota;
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
import '../pro/bloqueio_page.dart' show BloqueioAgendaPage;
import '../pro/pro_app.dart' show barraAzul, abrirTelaAzul;

/// Conta do barbeiro (independente das barbearias): barbeiros/{uid}.
/// Guarda o teste grátis e a assinatura do plano do barbeiro (só o servidor muda a assinatura).
DocumentReference<Map<String, dynamic>> contaBarbeiroRef() => db.collection('barbeiros').doc(auth.currentUser!.uid);

/// O plano individual do barbeiro foi retirado (11/12/2026): a área do barbeiro é grátis para todos.
bool planoBarbeiroAtivo(Map<String, dynamic>? m) => true;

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
  int _aba = barbeiroAgendaInicial.value ? 1 : 0;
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
              InicioBarbeiroPage(vinculos: vinculos, carregando: !vs.hasData, irPara: _ir),
              AgendaUnificadaPage(vinculos: vinculos, carregando: !vs.hasData, plano: plano, irParaPlano: () => setState(() => _aba = 4)),
              _BarbeariasPage(vinculos: vinculos, carregando: !vs.hasData),
              _FinanceiroBarbeiro(vinculos: vinculos, plano: plano, irParaPlano: () => setState(() => _aba = 4)),
              _PerfilBarbeiroHub(conta: conta, servico: _assinatura, vinculos: vinculos),
            ];
            return _pilhas.comVoltar(aba: _aba, irParaPrimeira: () => setState(() => _aba = 0), child: Scaffold(
              body: IndexedStack(index: _aba, children: [for (var i = 0; i < paginas.length; i++) _pilhas.aba(i, paginas[i])]),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _aba,
                onDestinationSelected: _ir,
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Início'),
                  NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Agenda'),
                  NavigationDestination(icon: Icon(Icons.store_outlined), selectedIcon: Icon(Icons.store), label: 'Barbearias'),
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

/// Executa uma ação de agenda no contexto de uma barbearia (os serviços usam a barbearia atual).
Future<void> _naBarbearia(Vinculo v, Future<void> Function() f) async {
  barbeariaId = v.barbeariaId;
  meuProfissionalId = v.profissionalId;
  await f();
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

/// Novo agendamento do barbeiro numa das barbearias dele.
Future<void> novoAgendamentoBarbeiro(BuildContext context, List<Vinculo> l, {DateTime? hora, DateTime? dia}) async {
  final v = await escolherVinculo(context, l, 'Agendar em qual barbearia?');
  if (v == null || !context.mounted) return;
  meuProfissionalId = v.profissionalId;
  final d = inicioDia(hora ?? dia ?? DateTime.now());
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => BarbeariaScope(
        id: v.barbeariaId,
        builder: (context, cfg) => cfg.existe
            ? NovoAgendamentoProPage(dia: d, profissionalId: v.profissionalId, hora: hora)
            : const Carregando(texto: 'Carregando a barbearia...'),
      ),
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
      ('Minha agenda', Icons.calendar_month, const Color(0xFF3B82F6), () => irPara(1)),
      ('Novo agendamento', Icons.add_circle_outline, verdeOk, () => novoAgendamentoBarbeiro(context, vinculos)),
      ('Bloquear horário', Icons.block, vermelho, () async {
        final v = await escolherVinculo(context, vinculos, 'Bloquear a agenda de qual barbearia?');
        if (v != null && context.mounted) abrirBloqueio(context, v);
      }),
      ('Minhas barbearias', Icons.storefront, const Color(0xFF7C3AED), () => irPara(2)),
      ('Agenda da barbearia', Icons.calendar_view_week, const Color(0xFF0E7490), () async {
        final v = await escolherVinculo(context, vinculos, 'Abrir a agenda de qual barbearia?');
        if (v != null && context.mounted) entrarNaBarbearia(context, v);
      }),
      ('Minhas comissões', Icons.paid_outlined, const Color(0xFFF2B01E), () => abrirTelaAzul(context, 'Minhas comissões', ComissoesBarbeiroPage(vinculos: vinculos))),
      ('Meu financeiro', Icons.account_balance_wallet_outlined, const Color(0xFF047857), () => irPara(3)),
      ('Plano e perfil', Icons.workspace_premium_outlined, const Color(0xFFBE123C), () => irPara(4)),
    ];
    return Scaffold(
      appBar: barraAzul(context, 'Início'),
      backgroundColor: superficie2,
      body: carregando
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(builder: (context, cx) {
              final colunas = cx.maxWidth >= 1000 ? 6 : (cx.maxWidth >= 600 ? 4 : 3);
              return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: gradTema, begin: Alignment.topLeft, end: Alignment.bottomRight),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${const ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'][agora.weekday - 1]}, ${fmtData(agora)}',
                        style: const TextStyle(color: Colors.white70)),
                    Text('$saudacao${nome.isEmpty ? '' : ', $nome'}! ✂️', style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 10),
                    _HojeBarbeiro(vinculos: vinculos, irParaAgenda: () => irPara(1)),
                  ]),
                ),
                if (vinculos.isNotEmpty)
                  PendentesAceite(
                    fontes: [
                      for (final v in vinculos) FontePendentes(barbeariaId: v.barbeariaId, barbeariaNome: v.barbeariaNome, profissionalId: v.profissionalId),
                    ],
                    por: 'barbeiro',
                  ),
                if (vinculos.isEmpty) const _SemVinculo(),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: GridView.count(
                    crossAxisCount: colunas,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: .95,
                    children: [
                      for (final (t, ic, cor, acao) in atalhos)
                        Material(
                          color: superficie,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: linhaCor)),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: acao,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                Container(
                                  width: 54,
                                  height: 54,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(colors: [cor, Color.lerp(cor, Colors.black, .25)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Icon(ic, color: Colors.white, size: 27),
                                ),
                                const SizedBox(height: 8),
                                Text(t, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              ]),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (vinculos.isNotEmpty) ...[
                  const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 6), child: Text('Minhas barbearias', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
                  SizedBox(
                    height: 160,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: vinculos.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (c, i) => CartaoBarbeariaBarbeiro(v: vinculos[i], largura: 250, resumo: 'Você atende como ${vinculos[i].nome.isEmpty ? 'barbeiro' : vinculos[i].nome}'),
                    ),
                  ),
                ],
              ]);
            }),
    );
  }
}

/// Quantos atendimentos o barbeiro tem hoje (somando as barbearias) e o próximo.
class _HojeBarbeiro extends StatefulWidget {
  final List<Vinculo> vinculos;
  final VoidCallback irParaAgenda;
  const _HojeBarbeiro({required this.vinculos, required this.irParaAgenda});
  @override
  State<_HojeBarbeiro> createState() => _HojeBarbeiroState();
}

class _HojeBarbeiroState extends State<_HojeBarbeiro> {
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
          .where('data', isLessThan: Timestamp.fromDate(h.add(const Duration(days: 1))))
          .snapshots()
          .listen((q) {
        _porBarb[v.barbeariaId] = [
          for (final d in q.docs.where((d) => d.data()['tipo'] != 'bloqueio' && !const ['cancelado', 'recusado'].contains(str(d.data()['status'])))) _Item(v, d)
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
    final l = [for (final x in _porBarb.values) ...x]..sort((a, b) => a.ini.compareTo(b.ini));
    final agora = DateTime.now();
    final prox = primeiroOuNulo(l.where((i) => i.ini.isAfter(agora)));
    return InkWell(
      onTap: widget.irParaAgenda,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white.withAlpha(36), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Text('${l.length}', style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.length == 1 ? 'atendimento hoje' : 'atendimentos hoje', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              Text(prox == null ? 'Nenhum próximo hoje — toque para ver a agenda' : 'Próximo: ${str(prox.d.data()['clienteNome'])} às ${fmtHora(prox.ini)} • ${prox.v.barbeariaNome}',
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
            ]),
          ),
          const Icon(Icons.chevron_right, color: Colors.white),
        ]),
      ),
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
  final bool plano;
  final VoidCallback irParaPlano;
  const AgendaUnificadaPage({super.key, required this.vinculos, required this.carregando, required this.plano, required this.irParaPlano});
  @override
  State<AgendaUnificadaPage> createState() => _AgendaUnificadaPageState();
}

class _AgendaUnificadaPageState extends State<AgendaUnificadaPage> {
  String _barb = ''; // '' = todas
  String _periodo = 'dia'; // dia | semana | mes | periodo (abre no dia de hoje)
  DateTime _dia = inicioDia(DateTime.now());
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
      'dia' => (_dia, _dia.add(const Duration(days: 1))),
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

  bool _passa(_Item i) {
    final m = i.d.data();
    if (m['tipo'] == 'bloqueio') return false;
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

  // ---------------------------------------------------------------- ações rápidas

  Future<Vinculo?> _escolherBarbearia(String titulo) => escolherVinculo(context, _ativos.isEmpty ? widget.vinculos : _ativos, titulo);

  Future<void> _novoAgendamento({DateTime? hora}) =>
      novoAgendamentoBarbeiro(context, _ativos.isEmpty ? widget.vinculos : _ativos, hora: hora, dia: _periodo == 'dia' ? _dia : null);

  Future<void> _bloquear() async {
    final v = await _escolherBarbearia('Bloquear a agenda de qual barbearia?');
    if (v == null || !mounted) return;
    abrirBloqueio(context, v);
  }

  // ---------------------------------------------------------------- partes da tela

  Widget _hero(List<_Item> todos, int aceitar, _Item? prox) {
    final nome = str(auth.currentUser?.displayName).split(' ').first;
    final agora = DateTime.now();
    final h = agora.hour;
    final saudacao = h < 12 ? 'Bom dia' : (h < 18 ? 'Boa tarde' : 'Boa noite');
    final validos = todos.where((i) => i.d.data()['tipo'] != 'bloqueio' && !const ['cancelado', 'recusado', 'faltou'].contains(str(i.d.data()['status']))).toList();
    final previsto = validos.fold<double>(0, (t, i) => t + toDouble(i.d.data()['valor']));
    final rotuloPeriodo = switch (_periodo) {
      'dia' => mesmoDia(_dia, agora) ? 'hoje' : 'em ${fmtDataCurta(_dia)}',
      'semana' => 'em 7 dias',
      'mes' => 'em 30 dias',
      _ => 'no período',
    };
    Widget numero(String valor, String rotulo, IconData icone) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(color: Colors.white.withAlpha(36), borderRadius: BorderRadius.circular(14)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icone, color: Colors.white70, size: 18),
              const SizedBox(height: 4),
              FittedBox(child: Text(valor, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900))),
              Text(rotulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
            ]),
          ),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: gradTema, begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: gradTema.first.withAlpha(70), blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$saudacao${nome.isEmpty ? '' : ', $nome'}! ✂️', style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
              Text('${const ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'][agora.weekday - 1]}, ${fmtData(agora)}',
                  style: const TextStyle(color: Colors.white70)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.white.withAlpha(40), borderRadius: BorderRadius.circular(20)),
            child: Text('${widget.vinculos.length} barbearia${widget.vinculos.length == 1 ? '' : 's'}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          numero('${validos.length}', 'atendimentos $rotuloPeriodo', Icons.content_cut),
          const SizedBox(width: 8),
          numero('$aceitar', 'para aceitar', Icons.notifications_active_outlined),
          const SizedBox(width: 8),
          numero(brl(previsto), 'previsto $rotuloPeriodo', Icons.payments_outlined),
        ]),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.black.withAlpha(40), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Icon(Icons.schedule, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(
              child: prox == null
                  ? const Text('Nenhum atendimento à frente neste período. Que tal divulgar seus horários livres?',
                      style: TextStyle(color: Colors.white, fontSize: 13))
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Próximo atendimento', style: TextStyle(color: Colors.white70, fontSize: 11.5)),
                      Text('${str(prox.d.data()['clienteNome'])} • ${fmtDiaSemana(prox.ini)} ${fmtDataCurta(prox.ini)} às ${fmtHora(prox.ini)}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                      Text('${str(prox.d.data()['servicoNome'])} • ${prox.v.barbeariaNome}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _acoesRapidas() {
    Widget botao(IconData i, String t, Color cor, VoidCallback f) => Expanded(
          child: Material(
            color: superficie,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: f,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: cor.withAlpha(90))),
                child: Column(children: [
                  CircleAvatar(radius: 19, backgroundColor: cor.withAlpha(40), child: Icon(i, color: cor, size: 21)),
                  const SizedBox(height: 6),
                  Text(t, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Row(children: [
        botao(Icons.add_circle_outline, 'Novo\nagendamento', verdeOk, () => _novoAgendamento()),
        const SizedBox(width: 8),
        botao(Icons.block, 'Bloquear\nhorário', vermelho, _bloquear),
        const SizedBox(width: 8),
        botao(Icons.paid_outlined, 'Minhas\ncomissões', const Color(0xFFF2B01E), () {
          abrirTelaAzul(context, 'Minhas comissões', ComissoesBarbeiroPage(vinculos: widget.vinculos));
        }),
        const SizedBox(width: 8),
        botao(Icons.calendar_view_week, 'Agenda da\nbarbearia', const Color(0xFF3B82F6), () async {
          final v = await _escolherBarbearia('Abrir a agenda de qual barbearia?');
          if (v != null && mounted) entrarNaBarbearia(context, v);
        }),
      ]),
    );
  }

  Widget _faixaDias() {
    final hoje = inicioDia(DateTime.now());
    return SizedBox(
      height: 78,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        itemCount: 22,
        itemBuilder: (c, k) {
          if (k == 21) {
            return Padding(
              padding: const EdgeInsets.only(left: 4),
              child: IconButton.filledTonal(
                tooltip: 'Escolher outra data',
                icon: const Icon(Icons.calendar_month),
                onPressed: () async {
                  final d = await showDatePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: _dia);
                  if (d != null) setState(() => _dia = inicioDia(d));
                },
              ),
            );
          }
          final d = hoje.add(Duration(days: k - 1));
          final sel = mesmoDia(d, _dia);
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Material(
              color: sel ? gradTema.first : superficie,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _dia = d),
                child: Container(
                  width: 52,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: sel ? gradTema.first : linhaCor)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(k == 1 ? 'Hoje' : fmtDiaSemana(d), style: TextStyle(fontSize: 11.5, color: sel ? Colors.white70 : textoSuave, fontWeight: FontWeight.w600)),
                    Text('${d.day}', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: sel ? Colors.white : textoApp)),
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );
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
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: passou ? null : () => _novoAgendamento(hora: _dia.add(Duration(hours: h))),
                        child: Container(
                          height: 40,
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: passou ? Colors.transparent : verdeOk.withAlpha(18),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: passou ? linhaCor : verdeOk.withAlpha(70)),
                          ),
                          child: Row(children: [
                            Icon(passou ? Icons.remove : Icons.add, size: 16, color: passou ? textoSuave : verdeOk),
                            const SizedBox(width: 6),
                            Text(passou ? 'Sem atendimento' : 'Livre — toque para agendar',
                                style: TextStyle(color: passou ? textoSuave : verdeOk, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          ]),
                        ),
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

  Widget _filtros(int aceitar) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                  avatar: AvatarBarbearia(v: v, tamanho: 22),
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
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: 'dia', label: Text('Dia'), icon: Icon(Icons.view_day_outlined)),
              const ButtonSegment(value: 'semana', label: Text('7 dias')),
              const ButtonSegment(value: 'mes', label: Text('30 dias')),
              ButtonSegment(value: 'periodo', label: Text(_periodo == 'periodo' ? '${fmtDataCurta(_de)}–${fmtDataCurta(_ate)}' : 'Período')),
            ],
            selected: {_periodo},
            onSelectionChanged: (v) async {
              final k = v.first;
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
        ),
        if (_periodo == 'dia') _faixaDias(),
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
      ]);

  Widget _painelBarbearias(List<_Item> todos, {required bool lateral}) {
    final cartoes = [
      for (final v in widget.vinculos)
        CartaoBarbeariaBarbeiro(
          v: v,
          largura: lateral ? null : 250,
          resumo: () {
            final n = todos.where((i) => i.v.barbeariaId == v.barbeariaId && i.d.data()['tipo'] != 'bloqueio' && !const ['cancelado', 'recusado'].contains(str(i.d.data()['status']))).length;
            final quando = _periodo == 'dia' ? (mesmoDia(_dia, DateTime.now()) ? 'hoje' : 'em ${fmtDataCurta(_dia)}') : 'no período';
            return n == 0 ? 'Nenhum atendimento $quando' : '$n atendimento${n == 1 ? '' : 's'} $quando';
          }(),
        ),
    ];
    if (lateral) {
      return ListView(padding: const EdgeInsets.fromLTRB(4, 12, 12, 24), children: [
        const Padding(padding: EdgeInsets.fromLTRB(4, 0, 4, 8), child: Text('Minhas barbearias', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17))),
        for (final c in cartoes) Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 6), child: Text('Minhas barbearias', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
      SizedBox(
        height: 160,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: cartoes.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (c, i) => cartoes[i],
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.carregando) _assinar();
    final todos = [for (final l in _porBarb.values) ...l]..sort((a, b) => a.ini.compareTo(b.ini));
    final lista = todos.where(_passa).toList();
    final agora = DateTime.now();
    final atend = todos.where((i) => i.d.data()['tipo'] != 'bloqueio').toList();
    final prox = primeiroOuNulo(atend.where((i) => i.d.data()['status'] == 'agendado' && i.ini.isAfter(agora)));
    final aceitar = atend.where((i) => i.d.data()['status'] == 'agendado' && i.d.data()['confirmado'] != true && i.ini.isAfter(agora)).length;
    final grupos = <DateTime, List<_Item>>{};
    for (final i in lista) {
      grupos.putIfAbsent(inicioDia(i.ini), () => []).add(i);
    }
    final doDia = [...lista, ...todos.where((i) => i.d.data()['tipo'] == 'bloqueio')]..sort((a, b) => a.ini.compareTo(b.ini));
    return Scaffold(
      appBar: barraAzul(context, 'Minha agenda'),
      floatingActionButton: widget.vinculos.isEmpty
          ? null
          : FloatingActionButton.extended(onPressed: () => _novoAgendamento(), icon: const Icon(Icons.add), label: const Text('Agendar')),
      body: widget.carregando
          ? const Center(child: CircularProgressIndicator())
          : widget.vinculos.isEmpty
              ? const _SemVinculo()
              : LayoutBuilder(builder: (context, cx) {
                  final largo = cx.maxWidth >= 900;
                  final conteudo = ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                    _hero(todos, aceitar, prox),
                    PendentesAceite(
                      fontes: [
                        for (final v in widget.vinculos)
                          FontePendentes(barbeariaId: v.barbeariaId, barbeariaNome: v.barbeariaNome, profissionalId: v.profissionalId),
                      ],
                      por: 'barbeiro',
                    ),
                    _acoesRapidas(),
                    if (!largo) _painelBarbearias(todos, lateral: false),
                    _filtros(aceitar),
                    if (!_carregou)
                      const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
                    else if (_periodo == 'dia') ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                        child: Text('${const ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'][_dia.weekday - 1]}, ${fmtData(_dia)}${mesmoDia(_dia, agora) ? ' (hoje)' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                      ),
                      _linhaDoTempo(doDia),
                    ] else ...[
                      if (lista.isEmpty)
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
                    ],
                  ]);
                  if (!largo) return conteudo;
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: conteudo),
                    SizedBox(width: cx.maxWidth >= 1200 ? 380 : 320, child: _painelBarbearias(todos, lateral: true)),
                  ]);
                }),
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
              Text('${str(m['servicoNome'])} • ${i.v.barbeariaNome}${toDouble(m['valor']) > 0 ? ' • ${brl(toDouble(m['valor']))}' : ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
              if (!compacto && i.v.endereco.isNotEmpty)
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
              'Assim que cadastrarem, a agenda delas aparece aqui automaticamente.\n\nEnquanto isso, você pode usar o seu financeiro.',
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
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CartaoBarbeariaBarbeiro(v: v, resumo: 'Você atende como ${v.nome.isEmpty ? 'barbeiro' : v.nome}'),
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
  String _origem = 'todas'; // todas | avulso | pacote
  String _vista = 'comissoes'; // comissoes | fechamentos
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
      for (final (v, d) in itens)
        LinhaBorda(
          cor: d.data()['pagaEm'] != null ? verdeOk : (d.data()['fechamentoId'] != null ? azulMarinho : laranja),
          titulo: str(d.data()['descricao']),
          subtitulo: '${fmtDataHora(toDate(d.data()['data'])!)} • ${v.barbeariaNome} • ${d.data()['origem'] == 'pacote' ? 'pacote ${str(d.data()['pacoteNome'])} • ' : ''}${fmtNum(toDouble(d.data()['pct']))}% de ${brl(toDouble(d.data()['valorBase']))}\n'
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

  @override
  Widget build(BuildContext context) {
    final c = widget.conta;
    final pago = assinaturaBarbeiroPaga(c);
    final situacao = pago
        ? 'Plano antigo ativo até ${fmtData(toDate(c!['assinaturaAte'])!)}${c['assinaturaStatus'] == 'SUBSCRIPTION_STATE_CANCELED' ? ' (cancelado, não renova)' : ''}'
        : 'Área do barbeiro grátis';
    return Scaffold(
      appBar: barraAzul(context, 'Perfil'),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Container(
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: gradTema, begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: Colors.white.withAlpha(50),
                child: Text(
                  (str(auth.currentUser?.displayName).isEmpty ? 'Barbeiro' : auth.currentUser!.displayName!).trim().isEmpty ? 'B' : (str(auth.currentUser?.displayName).isEmpty ? 'Barbeiro' : auth.currentUser!.displayName!).trim()[0].toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(str(auth.currentUser?.displayName).isEmpty ? 'Barbeiro' : auth.currentUser!.displayName!, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                  Text(emailAtual(), style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white.withAlpha(45), borderRadius: BorderRadius.circular(20)),
                    child: Text(situacao, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            Text('Barbearias onde você atende (${widget.vinculos.length})', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
            const SizedBox(height: 6),
            if (widget.vinculos.isEmpty)
              const Text('Nenhuma ainda — peça para a barbearia cadastrar seu e-mail na equipe.', style: TextStyle(color: Colors.white))
            else
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final v in widget.vinculos)
                  Container(
                    padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
                    decoration: BoxDecoration(color: Colors.white.withAlpha(40), borderRadius: BorderRadius.circular(20)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AvatarBarbearia(v: v, tamanho: 22),
                      const SizedBox(width: 6),
                      Text(v.barbeariaNome, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
                    ]),
                  ),
              ]),
          ]),
        ),
        Card(
          margin: const EdgeInsets.all(12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Área do barbeiro', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              const Text('Grátis — sem plano para assinar', style: TextStyle(color: verdeOk, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final t in const [
                'Agenda unificada de todas as barbearias',
                'Financeiro individual: contas a pagar e a receber',
                'Comissões consolidadas por período e barbearia',
              ])
                Row(children: [const Icon(Icons.check, color: verdeOk, size: 18), const SizedBox(width: 6), Expanded(child: Text(t))]),
              if (pago && !kIsWeb) ...[
                const SizedBox(height: 10),
                Text(situacao, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.parse('https://play.google.com/store/account/subscriptions?package=com.barberbill.pro&sku=${str(c?['assinaturaProduto'])}'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('Você tinha o plano antigo: cancelar no Google Play'),
                ),
              ],
            ]),
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: barbeiroAgendaInicial,
          builder: (c, v, _) => Card(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SwitchListTile(
              secondary: const Icon(Icons.calendar_month),
              title: const Text('Abrir o app direto na Agenda', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Desligado: abre no Início, com todos os ícones.'),
              value: v,
              onChanged: salvarPrefBarbeiro,
            ),
          ),
        ),
        const ItemTema(),
        const ItensConta(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: vermelho, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(50)),
            onPressed: () async {
              if (await confirmar(context, 'Sair da sua conta?', ok: 'Sair')) await sairDaConta();
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sair da conta', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      ]),
    );
  }
}
