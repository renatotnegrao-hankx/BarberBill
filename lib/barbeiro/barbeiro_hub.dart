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

/// Assinatura do barbeiro (desde 13/12/2026): R$ 9,90/mês ou R$ 89,90/ano, com 15 dias grátis.
/// Quem já usava a área do barbeiro antes disso ganha 15 dias a partir do lançamento, para ninguém ser bloqueado de surpresa.
const diasTesteBarbeiro = 15;
final lancamentoAssinaturaBarbeiro = DateTime(2026, 12, 13);

bool assinaturaBarbeiroPaga(Map<String, dynamic>? m) => toDate(m?['assinaturaAte'])?.isAfter(DateTime.now()) ?? false;

/// Fim do teste grátis. Contas criadas antes do lançamento: no mínimo 15 dias depois do lançamento.
DateTime fimTesteBarbeiro(Map<String, dynamic>? m) {
  final t = toDate(m?['trialAte']);
  final inicio = toDate(m?['trialInicio']);
  final contaAntiga = inicio == null || inicio.isBefore(lancamentoAssinaturaBarbeiro);
  final minimo = lancamentoAssinaturaBarbeiro.add(const Duration(days: diasTesteBarbeiro));
  if (t == null) return contaAntiga ? minimo : DateTime.now();
  return contaAntiga && minimo.isAfter(t) ? minimo : t;
}

/// Liberado = assinatura paga (ou cortesia) ou teste grátis ainda valendo. Conta ainda não criada = liberado (está sendo criada).
bool planoBarbeiroAtivo(Map<String, dynamic>? m) => m == null || assinaturaBarbeiroPaga(m) || DateTime.now().isBefore(fimTesteBarbeiro(m));

/// Texto curto da situação da assinatura do barbeiro.
String situacaoBarbeiro(Map<String, dynamic>? m) {
  if (assinaturaBarbeiroPaga(m)) {
    final ate = toDate(m!['assinaturaAte'])!;
    final cancelada = m['assinaturaStatus'] == 'SUBSCRIPTION_STATE_CANCELED' || m['assinaturaRenova'] == false;
    return 'Assinatura ativa até ${fmtData(ate)}${cancelada ? ' (não renova)' : ''}';
  }
  final fim = fimTesteBarbeiro(m);
  final dias = (fim.difference(DateTime.now()).inHours / 24).ceil();
  if (dias <= 0) return 'Teste grátis encerrado';
  return 'Teste grátis: ${dias == 1 ? 'falta 1 dia' : 'faltam $dias dias'} (até ${fmtData(fim)})';
}

/// Cria a conta do barbeiro com 15 dias de teste na primeira vez (as regras do banco só permitem uma vez).
Future<void> garantirContaBarbeiro() async {
  final ref = contaBarbeiroRef();
  final s = await ref.get();
  if (s.exists) return;
  final agora = DateTime.now();
  await ref.set({
    'email': emailAtual(),
    'nome': str(auth.currentUser?.displayName),
    'trialInicio': Timestamp.fromDate(agora),
    'trialAte': Timestamp.fromDate(agora.add(const Duration(days: diasTesteBarbeiro))),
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

/// Área do barbeiro: Início, Agenda (dia/semana/mês de todas as barbearias), Financeiro e Perfil (assinatura e barbearias).
/// Depois do teste grátis, sem assinatura, mostra só a tela de assinar.
class BarbeiroHub extends StatefulWidget {
  const BarbeiroHub({super.key});
  @override
  State<BarbeiroHub> createState() => _BarbeiroHubState();
}

class _BarbeiroHubState extends State<BarbeiroHub> {
  int _aba = barbeiroAgendaInicial.value ? 1 : 0;
  final _assinatura = AssinaturaProService(barbeiro: true);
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
          stream: contaCache,
          builder: (context, cs) {
            if (!cs.hasData && !cs.hasError) return const Scaffold(body: Center(child: CircularProgressIndicator()));
            final conta = cs.data?.data();
            if (!cs.hasError && !planoBarbeiroAtivo(conta)) return AssinarBarbeiroPage(servico: _assinatura);
            final paginas = [
              InicioBarbeiroPage(vinculos: vinculos, carregando: !vs.hasData, irPara: _ir),
              AgendaUnificadaPage(vinculos: vinculos, carregando: !vs.hasData),
              _FinanceiroBarbeiro(vinculos: vinculos),
              _PerfilBarbeiroHub(conta: conta, servico: _assinatura, vinculos: vinculos),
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
                    NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'Financeiro'),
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

/// Tela de assinatura (teste grátis acabou): só dá para assinar ou sair.
class AssinarBarbeiroPage extends StatelessWidget {
  final AssinaturaProService servico;
  const AssinarBarbeiroPage({super.key, required this.servico});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fundoApp,
      body: SafeArea(
        child: _largura(
          max: 560,
          ListView(padding: const EdgeInsets.fromLTRB(20, 28, 20, 24), children: [
            Icon(Icons.workspace_premium, size: 64, color: dourado),
            const SizedBox(height: 10),
            const Text('Seu teste grátis terminou', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            Text('Assine para continuar usando a sua agenda, o financeiro e as comissões de todas as barbearias.',
                textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
            const SizedBox(height: 18),
            for (final t in const [
              'Agenda de todas as barbearias em um só lugar (dia, semana e mês)',
              'Aceitar, recusar e reagendar atendimentos',
              'Financeiro individual e comissões a receber',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [const Icon(Icons.check_circle, color: verdeOk, size: 20), const SizedBox(width: 8), Expanded(child: Text(t))]),
              ),
            const SizedBox(height: 16),
            PlanosBarbeiro(servico: servico),
            const SizedBox(height: 18),
            TextButton.icon(
              onPressed: () async {
                if (await confirmar(context, 'Sair da sua conta?', ok: 'Sair')) await sairDaConta();
              },
              icon: const Icon(Icons.logout),
              label: const Text('Sair da conta'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Escolha do plano do barbeiro: mensal R$ 9,90 ou anual R$ 89,90 (Google Play).
class PlanosBarbeiro extends StatefulWidget {
  final AssinaturaProService servico;
  const PlanosBarbeiro({super.key, required this.servico});
  @override
  State<PlanosBarbeiro> createState() => _PlanosBarbeiroState();
}

class _PlanosBarbeiroState extends State<PlanosBarbeiro> {
  bool _anual = true;
  bool _ocupado = false;

  Future<void> _assinar() async {
    setState(() => _ocupado = true);
    try {
      final msg = await widget.servico.comprar(_anual ? produtoBarbeiroAnual : produtoBarbeiroMensal);
      if (msg != null && mounted) aviso(context, msg);
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível abrir o pagamento: $e');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Widget _opcao({required bool anual, required String titulo, required double preco, required String sufixo, String? detalhe, String? selo}) {
    final sel = _anual == anual;
    final cor = azulMarinho;
    return Expanded(
      child: Material(
        color: sel ? cor.withAlpha(22) : superficie,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: sel ? cor : linhaCor, width: sel ? 2 : 1)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => setState(() => _anual = anual),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800))),
                Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off, size: 20, color: sel ? cor : textoSuave),
              ]),
              const SizedBox(height: 6),
              Text(brl(preco), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              Text(sufixo, style: TextStyle(color: textoSuave, fontSize: 12.5)),
              if (detalhe != null) Text(detalhe, style: TextStyle(color: textoSuave, fontSize: 12)),
              if (selo != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: tintVerde, borderRadius: BorderRadius.circular(20)),
                  child: Text(selo, style: const TextStyle(color: verdeOk, fontWeight: FontWeight.w800, fontSize: 11.5)),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final economia = (100 - precoBarbeiroAnual / (precoBarbeiroMensal * 12) * 100).round();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _opcao(anual: false, titulo: 'Mensal', preco: precoBarbeiroMensal, sufixo: 'por mês'),
          const SizedBox(width: 10),
          _opcao(
            anual: true,
            titulo: 'Anual',
            preco: precoBarbeiroAnual,
            sufixo: 'por ano',
            detalhe: 'equivale a ${brl(precoBarbeiroAnual / 12)}/mês',
            selo: 'Economize $economia%',
          ),
        ]),
      ),
      const SizedBox(height: 12),
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
        onPressed: _ocupado ? null : _assinar,
        child: _ocupado
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
            : Text('Assinar ${_anual ? 'anual' : 'mensal'}', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      const SizedBox(height: 6),
      Text(
        kIsWeb
            ? 'No computador não dá para pagar: assine pelo app BarberBills no celular Android, com a mesma conta.'
            : 'Pagamento pelo Google Play. Cancele quando quiser.',
        textAlign: TextAlign.center,
        style: TextStyle(color: textoSuave, fontSize: 12),
      ),
    ]);
  }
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
      ('Novo agendamento', Icons.add_circle_outline, verdeOk, () => novoAgendamentoBarbeiro(context, vinculos)),
      ('Bloquear horário', Icons.block, vermelho, () async {
        final v = await escolherVinculo(context, vinculos, 'Bloquear a agenda de qual barbearia?');
        if (v != null && context.mounted) abrirBloqueio(context, v);
      }),
      ('Agenda da barbearia', Icons.calendar_view_week, const Color(0xFF0E7490), () async {
        final v = await escolherVinculo(context, vinculos, 'Abrir a agenda de qual barbearia?');
        if (v != null && context.mounted) entrarNaBarbearia(context, v);
      }),
      ('Minhas comissões', Icons.paid_outlined, const Color(0xFFB45309), () => abrirTelaAzul(context, 'Minhas comissões', ComissoesBarbeiroPage(vinculos: vinculos))),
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
                if (vinculos.isNotEmpty)
                  PendentesAceite(
                    fontes: [
                      for (final v in vinculos) FontePendentes(barbeariaId: v.barbeariaId, barbeariaNome: v.barbeariaNome, profissionalId: v.profissionalId),
                    ],
                    por: 'barbeiro',
                  ),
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

  Future<void> _novoAgendamento({DateTime? hora, DateTime? dia}) =>
      novoAgendamentoBarbeiro(context, _ativos.isEmpty ? widget.vinculos : _ativos, hora: hora, dia: dia ?? (hora == null ? _dia : null));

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
      if (doDia.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _dia.isBefore(hoje) ? null : () => _novoAgendamento(dia: _dia),
              icon: const Icon(Icons.add),
              label: const Text('Agendar neste dia'),
            ),
          ),
        ),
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
      floatingActionButton: widget.vinculos.isEmpty
          ? null
          : FloatingActionButton.extended(onPressed: () => _novoAgendamento(), icon: const Icon(Icons.add), label: const Text('Agendar')),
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
                            PendentesAceite(
                              fontes: [
                                for (final v in _ativos) FontePendentes(barbeariaId: v.barbeariaId, barbeariaNome: v.barbeariaNome, profissionalId: v.profissionalId),
                              ],
                              por: 'barbeiro',
                            ),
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
              'Assim que cadastrarem, a agenda delas aparece aqui automaticamente.\n\nEnquanto isso, você pode usar o seu financeiro.',
              textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
        ]),
      );
}

// ============================================================================ Barbearias

// ============================================================================ Financeiro

/// Financeiro do barbeiro, simples: mês, saldo, 3 números e a lista de entradas e saídas.
/// Comissões e aluguéis entram sozinhos (só leitura); o "Financeiro completo" continua disponível no topo.
class _FinanceiroBarbeiro extends StatefulWidget {
  final List<Vinculo> vinculos;
  const _FinanceiroBarbeiro({required this.vinculos});
  @override
  State<_FinanceiroBarbeiro> createState() => _FinanceiroBarbeiroState();
}

class _FinanceiroBarbeiroState extends State<_FinanceiroBarbeiro> {
  DateTime _mes = inicioMes(DateTime.now());
  String _filtro = 'tudo'; // tudo | entradas | saidas
  late FinanceiroEspaco _espaco;
  String _chave = '';
  StreamSubscription? _s1, _s2;
  List<Lanc> _proprios = [];
  List<Lanc> _extras = [];
  bool _carregou = false;

  void _assinar() {
    final chave = widget.vinculos.map((v) => '${v.barbeariaId}:${v.profissionalId}').join(',');
    if (chave == _chave) return;
    _chave = chave;
    _s1?.cancel();
    _s2?.cancel();
    _espaco = espacoBarbeiro(widget.vinculos, podeEditar: true);
    _s1 = _espaco.lancamentos.snapshots().listen((q) {
      _proprios = [for (final d in q.docs) Lanc.de(d.data(), doc: d)];
      if (mounted) setState(() => _carregou = true);
    }, onError: (_) {
      if (mounted) setState(() => _carregou = true);
    });
    _s2 = _espaco.extras?.listen((l) {
      _extras = [for (final m in l) Lanc.de(m)];
      if (mounted) setState(() {});
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _s1?.cancel();
    _s2?.cancel();
    super.dispose();
  }

  Widget _numero(String rotulo, double valor, Color cor, IconData ic) => Expanded(
        child: _cartao(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(ic, size: 16, color: cor),
              const SizedBox(width: 5),
              Expanded(child: Text(rotulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12, fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(brl(valor), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: cor)),
            ),
          ]),
        ),
      );

  Future<void> _novo() async {
    final receita = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.south_west, color: verdeOk),
            title: const Text('Entrada'),
            subtitle: const Text('Algo que você recebe ou vai receber'),
            onTap: () => Navigator.pop(c, true),
          ),
          ListTile(
            leading: const Icon(Icons.north_east, color: vermelho),
            title: const Text('Despesa'),
            subtitle: const Text('Algo que você paga ou vai pagar'),
            onTap: () => Navigator.pop(c, false),
          ),
        ]),
      ),
    );
    if (receita == null || !mounted) return;
    await editarLancamentoHankx(context, _espaco, receita: receita);
  }

  Future<void> _abrir(Lanc l) async {
    final hoje = inicioDia(DateTime.now());
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(l.descricao.isEmpty ? l.categoria : l.descricao, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${l.receita ? 'Entrada' : 'Despesa'} • ${brl(l.valor)} • ${fmtData(l.venc)}'
                '\n${l.pago ? (l.receita ? 'Recebido' : 'Pago') : (l.venc.isBefore(hoje) ? 'Vencido' : 'Em aberto')}'
                '${str(l.m['origemTxt']).isEmpty ? '' : '\n${str(l.m['origemTxt'])}'}'),
            isThreeLine: true,
          ),
          if (l.somenteLeitura && l.categoria == 'Comissões')
            ListTile(
              leading: const Icon(Icons.payments_outlined),
              title: const Text('Ver minhas comissões'),
              onTap: () {
                Navigator.pop(c);
                abrirTelaAzul(context, 'Minhas comissões', ComissoesBarbeiroPage(vinculos: widget.vinculos));
              },
            ),
          if (!l.somenteLeitura && !l.pago)
            ListTile(
              leading: const Icon(Icons.check_circle, color: verdeOk),
              title: Text(l.receita ? 'Marcar como recebido' : 'Marcar como pago'),
              onTap: () {
                Navigator.pop(c);
                baixarLancamento(context, l.doc!);
              },
            ),
          if (!l.somenteLeitura)
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Editar'),
              onTap: () {
                Navigator.pop(c);
                editarLancamentoHankx(context, _espaco, doc: l.doc, receita: l.receita);
              },
            ),
          if (!l.somenteLeitura)
            ListTile(
              leading: const Icon(Icons.delete_outline, color: vermelho),
              title: const Text('Excluir'),
              onTap: () async {
                Navigator.pop(c);
                if (await confirmar(context, 'Excluir "${l.descricao}"?', ok: 'Excluir')) {
                  await l.doc!.reference.delete();
                }
              },
            ),
          if (l.somenteLeitura && l.categoria != 'Comissões')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('Este item vem da barbearia e é atualizado por ela.', style: TextStyle(color: textoSuave, fontSize: 12.5)),
            ),
        ]),
      ),
    );
  }

  Widget _linhaLanc(Lanc l) {
    final hoje = inicioDia(DateTime.now());
    final vencido = !l.pago && l.venc.isBefore(hoje);
    final cor = l.receita ? verdeOk : vermelho;
    final situacao = l.pago ? (l.receita ? 'Recebido' : 'Pago') : (vencido ? 'Vencido' : 'Em aberto');
    return InkWell(
      onTap: () => _abrir(l),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: cor.withAlpha(28), shape: BoxShape.circle),
            child: Icon(l.receita ? Icons.south_west : Icons.north_east, color: cor, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.descricao.isEmpty ? l.categoria : l.descricao, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${fmtDataCurta(l.data)} • ${l.categoria}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${l.receita ? '+' : '−'} ${brl(l.valor)}', style: TextStyle(fontWeight: FontWeight.w900, color: cor)),
            Text(situacao, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: vencido ? vermelho : (l.pago ? textoSuave : laranja))),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _assinar();
    final doMes = [..._proprios, ..._extras].where((l) => !l.cancelado && l.data.year == _mes.year && l.data.month == _mes.month).toList()
      ..sort((a, b) => b.data.compareTo(a.data));
    double soma(bool Function(Lanc) f) => doMes.where(f).fold<double>(0, (s, l) => s + l.valor);
    final recebido = soma((l) => l.receita && l.pago);
    final aReceber = soma((l) => l.receita && !l.pago);
    final despesas = soma((l) => !l.receita);
    final despesasPagas = soma((l) => !l.receita && l.pago);
    final saldo = recebido - despesasPagas;
    final lista = doMes.where((l) => _filtro == 'tudo' || (_filtro == 'entradas') == l.receita).toList();
    final cor = azulMarinho;
    return Scaffold(
      appBar: barraAzul(context, 'Meu financeiro', acoes: [
        IconButton(
          tooltip: 'Comissões',
          icon: const Icon(Icons.payments_outlined),
          onPressed: () => abrirTelaAzul(context, 'Minhas comissões', ComissoesBarbeiroPage(vinculos: widget.vinculos)),
        ),
        IconButton(
          tooltip: 'Financeiro completo (gráficos e relatórios)',
          icon: const Icon(Icons.insights_outlined),
          onPressed: () => abrirTelaAzul(context, 'Financeiro completo', FinanceiroHankxPage(espaco: _espaco)),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _novo, icon: const Icon(Icons.add), label: const Text('Lançar')),
      body: !_carregou
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 96), children: [
              _largura(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  IconButton(tooltip: 'Mês anterior', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month - 1))),
                  Expanded(child: Text(fmtMes(_mes), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
                  IconButton(tooltip: 'Próximo mês', icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month + 1))),
                ]),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: cor, borderRadius: BorderRadius.circular(18)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Saldo do mês', style: TextStyle(color: _sobre(cor).withAlpha(200), fontWeight: FontWeight.w700)),
                    Text(brl(saldo), style: TextStyle(color: _sobre(cor), fontSize: 28, fontWeight: FontWeight.w900)),
                    Text('O que entrou menos as despesas já pagas', style: TextStyle(color: _sobre(cor).withAlpha(170), fontSize: 12)),
                  ]),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  _numero('Recebido', recebido, verdeOk, Icons.south_west),
                  const SizedBox(width: 8),
                  _numero('A receber', aReceber, corEntrada, Icons.schedule),
                  const SizedBox(width: 8),
                  _numero('Despesas', despesas, vermelho, Icons.north_east),
                ]),
                const SizedBox(height: 14),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'tudo', label: Text('Tudo')),
                    ButtonSegment(value: 'entradas', label: Text('Entradas')),
                    ButtonSegment(value: 'saidas', label: Text('Despesas')),
                  ],
                  selected: {_filtro},
                  onSelectionChanged: (s) => setState(() => _filtro = s.first),
                ),
                const SizedBox(height: 10),
                if (lista.isEmpty)
                  _cartao(
                    child: Column(children: [
                      Icon(Icons.receipt_long_outlined, size: 40, color: textoSuave),
                      const SizedBox(height: 6),
                      Text('Nada lançado em ${fmtMes(_mes).toLowerCase()}.', style: TextStyle(color: textoSuave)),
                      const SizedBox(height: 4),
                      Text('Comissões das barbearias aparecem aqui sozinhas.', textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                    ]),
                  )
                else
                  _cartao(
                    padding: EdgeInsets.zero,
                    child: Column(children: [
                      for (var k = 0; k < lista.length; k++) ...[
                        if (k > 0) Divider(height: 1, indent: 64, color: linhaCor),
                        _linhaLanc(lista[k]),
                      ],
                    ]),
                  ),
              ])),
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
  final AssinaturaProService servico;
  final List<Vinculo> vinculos;
  const _PerfilBarbeiroHub({required this.conta, required this.servico, required this.vinculos});

  @override
  Widget build(BuildContext context) {
    final nome = str(auth.currentUser?.displayName).trim().isEmpty ? 'Barbeiro' : auth.currentUser!.displayName!.trim();
    final pago = assinaturaBarbeiroPaga(conta);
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
            _secao('Assinatura'),
            _cartao(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Icon(pago ? Icons.verified : Icons.hourglass_top, color: pago ? verdeOk : laranja),
                  const SizedBox(width: 8),
                  Expanded(child: Text(situacaoBarbeiro(conta), style: const TextStyle(fontWeight: FontWeight.w800))),
                ]),
                if (!pago) ...[
                  const SizedBox(height: 4),
                  Text('Depois do teste: ${brl(precoBarbeiroMensal)} por mês ou ${brl(precoBarbeiroAnual)} por ano.', style: TextStyle(color: textoSuave, fontSize: 13)),
                  const SizedBox(height: 14),
                  PlanosBarbeiro(servico: servico),
                ],
                if (pago && !kIsWeb && str(conta?['assinaturaProduto']).isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => launchUrl(
                        Uri.parse('https://play.google.com/store/account/subscriptions?package=com.barberbill.pro&sku=${str(conta?['assinaturaProduto'])}'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Gerenciar ou cancelar no Google Play'),
                    ),
                  ),
              ]),
            ),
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
