import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../admin/clientes_page.dart';
import '../admin/config_page.dart';
import '../admin/equipe_page.dart';
import '../admin/estoque_page.dart';
import '../admin/faturamento_page.dart';
import '../admin/financeiro_page.dart';
import '../admin/fluxo_caixa_page.dart';
import '../admin/produtos_page.dart';
import '../admin/servicos_page.dart';
import '../auth/login_page.dart';
import '../chat/chat_pages.dart';
import '../core/abas.dart';
import '../core/conta.dart';
import '../core/pendentes.dart';
import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/perfil.dart' show BotaoTrocarPerfilDestaque, perfilAtual, escolherPerfil, sairDaConta;
import '../core/planos.dart';
import '../core/vinculos.dart';
import '../core/demo.dart';
import '../core/notificacoes.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'admin_saas_page.dart';
import 'agenda_equipe.dart';
import 'agenda_pro.dart';
import 'assinatura_pro.dart';
import '../aluguel/aluguel.dart';
import 'barbeiro_app.dart';
import '../barbeiro/barbeiro_hub.dart';
import 'bloqueio_page.dart';
import 'caixa_page.dart';
import 'comandas_page.dart';
import 'gestao_pacotes_page.dart';
import 'recorrencia_page.dart';
import 'jornada_page.dart';
import 'lembretes_page.dart';
import 'inicio_cards.dart';

/// Porta de entrada do BarberBills Pro: login → barbearia → assinatura → app.
class ProGate extends StatelessWidget {
  final bool barbeiro; // app único: entrou pelo perfil "Barbeiro"
  final bool appUnico;
  const ProGate({super.key, this.barbeiro = false, this.appUnico = false});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: auth.authStateChanges(),
      builder: (context, s) {
        if (s.connectionState == ConnectionState.waiting) return const Carregando();
        final user = s.data;
        if (user == null) return LoginPage(pro: true, barbeiro: barbeiro, podeTrocarPerfil: appUnico);
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: usersRef.doc(user.uid).snapshots(),
          builder: (context, us) {
            final sair = TextButton.icon(onPressed: sairDaConta, icon: const Icon(Icons.logout), label: const Text('Sair'));
            if (us.hasError) return Carregando(texto: 'Erro ao abrir sua conta.', acao: sair);
            if (!us.hasData || !us.data!.exists) return Carregando(texto: 'Preparando sua conta...', acao: sair);
            final dados = us.data!.data()!;
            final bid = str(dados['barbeariaId']);
            // App único, perfil "Barbeiro": área do barbeiro com todas as barbearias ligadas ao e-mail dele.
            if (barbeiro) {
              limparProfissional();
              return const BarbeiroHub();
            }
            // App único, perfil "Barbearia": só a barbearia de que este e-mail é dono.
            // O mesmo e-mail pode ser cliente e/ou barbeiro: isso não muda o que aparece aqui.
            if (appUnico) {
              limparProfissional();
              return _BarbeariaDoDono(uid: user.uid, bidSalva: dados['role'] == 'dono' ? bid : '', sair: sair);
            }
            if (dados['role'] == 'barbeiro' && bid.isNotEmpty) {
              meuProfissionalId = str(dados['profissionalId']);
              return BarbeariaScope(
                id: bid,
                builder: (context, cfg) {
                  if (!cfg.existe) return Carregando(texto: 'Carregando a barbearia...', acao: sair);
                  return BarbeiroShell(key: ValueKey('b$bid'));
                },
              );
            }
            limparProfissional();
            if (dados['role'] != 'dono' || bid.isEmpty) return const _SemBarbearia();
            return BarbeariaScope(
              id: bid,
              builder: (context, cfg) {
                if (!cfg.existe) return Carregando(texto: 'Carregando a barbearia...', acao: sair);
                return ProShell(key: ValueKey(bid));
              },
            );
          },
        );
      },
    );
  }
}

/// Perfil "Barbearia" do app único: abre a barbearia cujo dono é este usuário.
/// Se ainda não tem barbearia, mostra o cadastro (o convite de barbeiro fica no perfil "Barbeiro").
class _BarbeariaDoDono extends StatelessWidget {
  final String uid;
  final String bidSalva;
  final Widget sair;
  const _BarbeariaDoDono({required this.uid, required this.bidSalva, required this.sair});

  Widget _abrir(String bid) => BarbeariaScope(
        id: bid,
        builder: (context, cfg) {
          if (!cfg.existe) return Carregando(texto: 'Carregando a barbearia...', acao: sair);
          return ProShell(key: ValueKey(bid));
        },
      );

  @override
  Widget build(BuildContext context) {
    if (bidSalva.isNotEmpty) return _abrir(bidSalva);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('barbearias').where('donoUid', isEqualTo: uid).limit(1).snapshots(),
      builder: (c, s) {
        if (s.hasError) return Carregando(texto: 'Erro ao abrir sua barbearia.', acao: sair);
        if (!s.hasData) return const Carregando(texto: 'Procurando sua barbearia...');
        // Sem barbearia própria: barbeiro ligado a alguma barbearia abre a área do barbeiro
        // (a opção "Sou barbeiro" saiu da escolha de perfil); senão, convite ou cadastro da barbearia.
        if (s.data!.docs.isEmpty) {
          return StreamBuilder<List<Vinculo>>(
            stream: meusVinculos(),
            builder: (c, v) {
              if (v.hasError) return const _SemBarbearia();
              if (!v.hasData) return const Carregando(texto: 'Procurando sua barbearia...');
              if (v.data!.isNotEmpty) {
                limparProfissional();
                return const BarbeiroHub();
              }
              return const _SemBarbearia();
            },
          );
        }
        final bid = s.data!.docs.first.id;
        // Guarda no cadastro para as próximas entradas (o e-mail continua podendo ser cliente/barbeiro).
        usersRef.doc(uid).set({'role': 'dono', 'barbeariaId': bid}, SetOptions(merge: true)).catchError((_) {});
        return _abrir(bid);
      },
    );
  }
}

/// Conta sem barbearia: se o e-mail foi convidado por uma barbearia, mostra o convite; senão, o cadastro da barbearia.
class _SemBarbearia extends StatefulWidget {
  const _SemBarbearia();
  @override
  State<_SemBarbearia> createState() => _SemBarbeariaState();
}

class _SemBarbeariaState extends State<_SemBarbearia> {
  bool _recusou = false;

  @override
  Widget build(BuildContext context) {
    final email = (auth.currentUser?.email ?? '').toLowerCase();
    if (_recusou || email.isEmpty) return const CriarBarbeariaPage();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: convitesRef.doc(email).snapshots(),
      builder: (c, s) {
        if (!s.hasData && !s.hasError) return const Carregando(texto: 'Preparando sua conta...');
        final convite = s.data?.data();
        if (convite == null) return const CriarBarbeariaPage();
        return ConviteBarbeiroPage(convite: convite, onRecusar: () => setState(() => _recusou = true));
      },
    );
  }
}

/// Quem já tem conta (ex.: de cliente) e quer cadastrar uma barbearia.
class CriarBarbeariaPage extends StatefulWidget {
  const CriarBarbeariaPage({super.key});
  @override
  State<CriarBarbeariaPage> createState() => _CriarBarbeariaPageState();
}

class _CriarBarbeariaPageState extends State<CriarBarbeariaPage> {
  final _nome = TextEditingController();
  final _tel = TextEditingController();
  bool _ocupado = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cadastre sua barbearia'),
        actions: [
          if (perfilAtual.value != null)
            IconButton(tooltip: 'Trocar perfil', onPressed: () => escolherPerfil(null), icon: const Icon(Icons.swap_horiz)),
          IconButton(tooltip: 'Sair', onPressed: sairDaConta, icon: const Icon(Icons.logout)),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text('Você entrou com ${auth.currentUser?.email ?? 'seu e-mail'} no perfil Barbearia. '
            'Este e-mail ainda não tem barbearia: cadastre a sua abaixo. '
            'Se você é cliente ou barbeiro, toque em "Trocar perfil" no topo.',
            style: TextStyle(color: textoSuave)),
        espaco,
        const Text('Comece seu teste grátis de 30 dias.', style: TextStyle(fontSize: 16)),
        espaco,
        TextField(controller: _nome, textCapitalization: TextCapitalization.words, decoration: rotulo('Nome da barbearia')),
        espaco,
        TextField(controller: _tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone / WhatsApp')),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _ocupado
              ? null
              : () async {
                  setState(() => _ocupado = true);
                  try {
                    await criarBarbearia(nomeBarbearia: _nome.text, telefone: _tel.text);
                  } catch (e) {
                    if (context.mounted) aviso(context, 'Erro: $e');
                  } finally {
                    if (mounted) setState(() => _ocupado = false);
                  }
                },
          child: const Text('Começar teste grátis'),
        ),
      ]),
    );
  }
}

/// App da barbearia: Início, Comanda, Agenda (centro), Caixa e Menu.

/// Faixa amarela no topo enquanto a conta é de demonstração.
class _FaixaDemo extends StatelessWidget {
  final bool topo;
  const _FaixaDemo({this.topo = true});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF2B33D),
      child: SafeArea(
        bottom: false,
        top: topo,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
          child: Row(children: [
            const Icon(Icons.play_circle_outline, color: Color(0xFF0A1A31), size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Modo demonstração — dados fictícios',
                  style: TextStyle(color: Color(0xFF0A1A31), fontWeight: FontWeight.w700)),
            ),
            TextButton(
              onPressed: sairDaConta,
              style: TextButton.styleFrom(foregroundColor: const Color(0xFF0A1A31)),
              child: const Text('Sair da demo'),
            ),
          ]),
        ),
      ),
    );
  }
}

class ProShell extends StatefulWidget {
  const ProShell({super.key});
  @override
  State<ProShell> createState() => _ProShellState();
}

class _ProShellState extends State<ProShell> {
  int _aba = 0;
  // seção/aba abertas, para voltar à mesma tela quando as telas são remontadas (troca de cores)
  static int _abaSalva = 0, _secaoSalva = 0;
  final _assinatura = AssinaturaProService();

  @override
  void initState() {
    super.initState();
    _assinatura
      ..onMensagem = (m) {
        if (mounted) aviso(context, m);
      }
      ..iniciar();
    // Garante o vínculo (por e-mail) de cada barbeiro da equipe — permite o barbeiro atender em várias barbearias.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || emDemonstracao) return;
      final cfg = ConfigScope.of(context);
      sincronizarVinculos(barbeariaNome: cfg.nome, endereco: cfg.endereco);
      // avisos no celular do dono: novo agendamento e pacote vendido
      final uid = auth.currentUser?.uid;
      if (uid != null && cfg.donoUid == uid) registrarNotificacoes(uid);
    });
  }

  @override
  void dispose() {
    _assinatura.encerrar();
    super.dispose();
  }

  late final _pilhas = PilhasAbas(5, () {
    if (mounted) setState(() {});
  });
  bool _iniciou = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_iniciou) return;
    final cfg = ConfigScope.of(context);
    if (!cfg.existe) return;
    _iniciou = true;
    final remontou = remontouCoresEm != null && DateTime.now().difference(remontouCoresEm!).inSeconds < 10;
    if (remontou) {
      _aba = _abaSalva;
      _secao = _secaoSalva;
      return;
    }
  }

  void _ir(int i) {
    if (i == _aba) {
      _pilhas.irParaRaiz(i); // tocar de novo na aba atual volta ao começo dela
    } else {
      setState(() => _aba = i);
    }
  }
  int _secao = 0;
  final _heroiDesk = MaterialApp.createMaterialHeroController();

  /// Versão para computador (navegador) e tablet deitado: menu lateral com todos os módulos.
  Widget _desktop(AppConfig cfg) {
    late final List<(String?, String, IconData, Widget Function())> secoes;
    secoes = <(String?, String, IconData, Widget Function())>[
      ('OPERAÇÃO', 'Início', Icons.home_outlined, () => InicioProPage(
            semBarra: true,
            assinatura: _assinatura,
            irPara: (i) {
              final alvo = switch (i) { 1 => 'Agendas', 2 => 'Comandas', 3 => 'Caixa', _ => 'Empresa' };
              setState(() => _secao = secoes.indexWhere((x) => x.$2 == alvo));
            },
          )),
      (null, 'Agendas', Icons.calendar_month, () => AgendaInicialPage(assinatura: _assinatura)),
      (null, 'Comandas', Icons.receipt_long_outlined, () => const ComandasPage()),
      (null, 'Caixa', Icons.attach_money, () => const CaixaPage()),
      ('GESTÃO', 'Barbeiros', Icons.groups_outlined, () => const EquipePage()),
      (null, 'Clientes', Icons.people_outline, () => const ClientesPage()),
      (null, 'Gestão de pacotes', Icons.card_giftcard, () => const GestaoPacotesPage()),
      (null, 'Serviços', Icons.content_cut, () => const ServicosSoPage()),
      (null, 'Pacotes', Icons.card_giftcard, () => const PacotesPage()),
      (null, 'Produtos', Icons.sell_outlined, () => const ProdutosPage()),
      (null, 'Estoque', Icons.inventory_2_outlined, () => const EstoquePage()),
      ('FINANCEIRO', 'Financeiro', Icons.account_balance_wallet_outlined, () => const FluxoCaixaPage()),
      (null, 'Contas a pagar', Icons.call_made, () => const FinanceiroPage(inicial: 1)),
      (null, 'Contas a receber', Icons.call_received, () => const FinanceiroPage(inicial: 0)),
      (null, 'Fechamento de comissões', Icons.price_check, () => const FechamentoComissoesPage()),
      (null, 'Relatório do contador', Icons.insert_chart_outlined, () => const FaturamentoPage()),
      ('AJUSTES', 'Empresa', Icons.storefront_outlined, () => const ConfigPage()),
      (null, 'Assinatura', Icons.workspace_premium_outlined, () => AssinaturaProPage(servico: _assinatura)),
    ];
    if (_secao >= secoes.length) _secao = 0;
    final atual = secoes[_secao];
    final temBarraPropria = atual.$2 == 'Comandas' || atual.$2 == 'Caixa';
    final compacto = MediaQuery.sizeOf(context).width < 1100;
    final fundoMenu = corMenuLateral;
    const textoMenu = Color(0xFFC6D3E4);
    const secaoMenu = Color(0xFF8C93A3);
    Widget item(int i) {
      final sel = i == _secao;
      final cor = sel ? Colors.white : textoMenu;
      final conteudo = compacto
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(secoes[i].$3, size: 22, color: sel ? azulAcao : textoMenu),
                const SizedBox(height: 3),
                Text(secoes[i].$2, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cor, fontSize: 10.5, height: 1.1, fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
              ]),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(children: [
                Icon(secoes[i].$3, size: 19, color: sel ? azulAcao : textoMenu),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(secoes[i].$2,
                      style: TextStyle(color: cor, fontSize: 13.5, fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
                ),
              ]),
            );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: sel ? const Color(0x1FFFFFFF) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: sel ? BorderSide(color: azulAcao.withValues(alpha: .55)) : BorderSide.none,
          ),
          child: InkWell(borderRadius: BorderRadius.circular(10), onTap: () => setState(() => _secao = i), child: conteudo),
        ),
      );
    }

    return Scaffold(
      body: Row(children: [
        Container(
          width: compacto ? 92 : 248,
          color: fundoMenu,
          child: SafeArea(
            child: ListView(padding: EdgeInsets.fromLTRB(compacto ? 8 : 12, 14, compacto ? 8 : 12, 14), children: [
              if (compacto)
                Center(child: ClipRRect(borderRadius: BorderRadius.circular(12), child: const LogoBarbearia(tamanho: 44)))
              else
                Row(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(12), child: const LogoBarbearia(tamanho: 44)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(cfg.nome, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
                      const Text('BarberBills Pro', style: TextStyle(color: secaoMenu, fontSize: 12)),
                    ]),
                  ),
                ]),
              const Divider(color: Color(0x22FFFFFF), height: 26),
              for (var i = 0; i < secoes.length; i++) ...[
                if (secoes[i].$1 != null)
                  compacto
                      ? (i == 0 ? const SizedBox() : const Divider(color: Color(0x22FFFFFF), height: 14, indent: 14, endIndent: 14))
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
                          child: Text(secoes[i].$1!,
                              style: const TextStyle(color: secaoMenu, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .8)),
                        ),
                item(i),
              ],
              const Divider(color: Color(0x22FFFFFF), height: 26),
              compacto
                  ? IconButton(tooltip: 'Trocar senha', onPressed: () => trocarSenha(context), icon: const Icon(Icons.lock_reset, color: textoMenu))
                  : TextButton.icon(
                      onPressed: () => trocarSenha(context),
                      icon: const Icon(Icons.lock_reset, color: textoMenu, size: 18),
                      label: const Text('Trocar senha', style: TextStyle(color: textoMenu)),
                    ),
              if (perfilAtual.value != null)
                compacto
                    ? IconButton(tooltip: 'Trocar perfil', onPressed: () => escolherPerfil(null), icon: const Icon(Icons.swap_horiz, color: textoMenu))
                    : TextButton.icon(
                        onPressed: () => escolherPerfil(null),
                        icon: const Icon(Icons.swap_horiz, color: textoMenu, size: 18),
                        label: const Text('Trocar perfil', style: TextStyle(color: textoMenu)),
                      ),
              compacto
                  ? IconButton(tooltip: 'Sair', onPressed: sairDaConta, icon: const Icon(Icons.logout, color: textoMenu))
                  : TextButton.icon(
                      onPressed: sairDaConta,
                      icon: const Icon(Icons.logout, color: textoMenu, size: 18),
                      label: const Text('Sair', style: TextStyle(color: textoMenu)),
                    ),
            ]),
          ),
        ),
        Expanded(
          child: Column(children: [
            Container(
              decoration: BoxDecoration(color: superficie, border: Border(bottom: BorderSide(color: linhaCor))),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 18, 12),
                child: Row(children: [
                  Expanded(
                    child: Text(temBarraPropria ? '' : atual.$2,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                  if (!emDemonstracao && (!cfg.ativa || cfg.emTeste))
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: Icon(cfg.ativa ? Icons.hourglass_bottom : Icons.lock_outline,
                            size: 16, color: cfg.ativa ? azulAcao : Colors.white),
                        backgroundColor: cfg.ativa ? azulAcao.withValues(alpha: .12) : vermelho,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        label: Text(
                          cfg.ativa ? (compacto ? 'Teste: ${cfg.diasRestantesTeste} dias' : 'Teste grátis: faltam ${cfg.diasRestantesTeste} dias') : 'Vencido: assinar',
                          style: TextStyle(color: cfg.ativa ? azulMarinho : Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                        onPressed: () => setState(() => _secao = secoes.length - 1),
                      ),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(40, 42)),
                    onPressed: () async {
                      final id = await AgendaService.abrirComanda();
                      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ComandaPage(id: id)));
                    },
                    icon: const Icon(Icons.receipt_long, size: 18),
                    label: const Text('Nova comanda'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(40, 42)),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => NovoAgendamentoProPage(dia: inicioDia(DateTime.now()))),
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Agendar'),
                  ),
                ]),
              ),
            ),
            if (emDemonstracao) const _FaixaDemo(topo: false),
            Expanded(
              child: Container(
                color: superficie2,
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: atual.$2 == 'Agendas' ? double.infinity : 1180),
                  child: Material(
                    color: fundoApp,
                    // Telas abertas dentro da seção ficam na área de conteúdo: o menu lateral continua visível.
                    child: navegadorInterno(
                      chave: ValueKey('secao_$_secao'),
                      heroi: _heroiDesk,
                      raiz: MaterialPage<void>(key: ValueKey('raiz_secao_$_secao'), child: atual.$4()),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    _abaSalva = _aba;
    _secaoSalva = _secao;
    final cfg = ConfigScope.of(context);
    final tela = MediaQuery.sizeOf(context);
    // Computador (>= 1000) ou tablet (lado menor >= 600): menu lateral; celular: menu de baixo.
    if (tela.width >= 1000 || (tela.shortestSide >= 600 && tela.width >= 700)) return _desktop(cfg);
    // Abre no Início; a Agenda fica no botão ao lado.
    final paginas = [
      InicioProPage(assinatura: _assinatura, irPara: _ir),
      Scaffold(appBar: barraAzul(context, 'Agenda'), body: AgendaInicialPage(assinatura: _assinatura)),
      const ComandasPage(),
      const CaixaPage(),
      MenuProPage(assinatura: _assinatura),
    ];
    return _pilhas.comVoltar(aba: _aba, irParaPrimeira: () => setState(() => _aba = 0), child: Scaffold(
      body: Column(children: [
        if (emDemonstracao) const _FaixaDemo(),
        if (!cfg.ativa)
          Material(
            color: vermelho,
            child: SafeArea(
              bottom: false,
              child: InkWell(
                onTap: () => abrirTelaAzul(context, 'Assinatura', AssinaturaProPage(servico: _assinatura)),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(children: [
                    Icon(Icons.lock_outline, color: Colors.white),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Teste/assinatura vencido: modo consulta. Toque para assinar e voltar a registrar.',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: !cfg.ativa || emDemonstracao,
            child: IndexedStack(index: _aba, children: [for (var i = 0; i < paginas.length; i++) _pilhas.aba(i, paginas[i])]),
          ),
        ),
      ]),
      bottomNavigationBar: _BarraInferior(aba: _aba, onTap: _ir),
    ));
  }
}

class _BarraInferior extends StatelessWidget {
  final int aba;
  final ValueChanged<int> onTap;
  const _BarraInferior({required this.aba, required this.onTap});

  Widget _item(int i, IconData icone, String rotulo) {
    final sel = aba == i;
    return Expanded(
      child: InkWell(
        onTap: () => onTap(i),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icone, color: sel ? azulAcao : const Color(0xFF8A94A0)),
            Text(rotulo, style: TextStyle(fontSize: 11, color: sel ? azulAcao : const Color(0xFF8A94A0))),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: superficie,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            _item(0, Icons.home_outlined, 'Início'),
            _item(1, Icons.calendar_month, 'Agenda'),
            _item(2, Icons.receipt_long_outlined, 'Comandas'),
            _item(3, Icons.attach_money, 'Caixa'),
            _item(4, Icons.menu, 'Menu'),
          ]),
        ),
      ),
    );
  }
}

/// Barra superior azul-marinho com o logo (estilo Appsico).
PreferredSizeWidget barraAzul(BuildContext context, String titulo, {List<Widget>? acoes}) {
  return AppBar(
    backgroundColor: fundoApp,
    foregroundColor: textoApp,
    centerTitle: false,
    titleTextStyle: TextStyle(color: textoApp, fontSize: 19, fontWeight: FontWeight.w700),
    iconTheme: IconThemeData(color: textoApp),
    automaticallyImplyLeading: false,
    title: Text(titulo),
    actions: [...?acoes, if (perfilAtual.value != null) const BotaoTrocarPerfilDestaque()],
  );
}

void abrirTelaAzul(BuildContext context, String titulo, Widget corpo) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(
          backgroundColor: fundoApp,
          foregroundColor: textoApp,
          centerTitle: false,
          iconTheme: IconThemeData(color: textoApp),
          titleTextStyle: TextStyle(color: textoApp, fontSize: 18, fontWeight: FontWeight.w700),
          title: Text(titulo),
        ),
        body: corpo,
      ),
    ),
  );
}

/// Tela inicial da barbearia: a Agenda, com os pedidos de clientes para aceitar/recusar
/// e os avisos importantes (teste acabando, estoque baixo) no topo.
class AgendaInicialPage extends StatelessWidget {
  final AssinaturaProService assinatura;
  const AgendaInicialPage({super.key, required this.assinatura});

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final alto = MediaQuery.sizeOf(context).height;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: alto * .42),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (cfg.emTeste && !emDemonstracao && cfg.diasRestantesTeste <= 5)
              Material(
                color: tintVermelho,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.hourglass_bottom, color: vermelho),
                  title: Text('Seu teste grátis termina em ${cfg.diasRestantesTeste} dia(s).',
                      style: const TextStyle(color: vermelho, fontWeight: FontWeight.w700)),
                  trailing: Text('Assinar', style: TextStyle(color: azulAcao, fontWeight: FontWeight.w700)),
                  onTap: () => abrirTelaAzul(context, 'Assinatura', AssinaturaProPage(servico: assinatura)),
                ),
              ),
            PendentesAceite(
              fontes: [FontePendentes(barbeariaId: barbeariaId, profissionalId: meuProfissionalId)],
              por: meuProfissionalId == null ? 'barbearia' : 'barbeiro',
            ),
            AlertaEstoque(onTap: () => abrirTelaAzul(context, 'Estoque', const EstoquePage())),
          ]),
        ),
      ),
      const Expanded(child: AgendaProPage()),
    ]);
  }
}

/// Início (como no Appsico): saudação, cartões do dia, lembretes e atalhos.
class InicioProPage extends StatelessWidget {
  final ValueChanged<int> irPara;
  final AssinaturaProService assinatura;
  final bool semBarra;
  const InicioProPage({super.key, required this.irPara, required this.assinatura, this.semBarra = false});

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final agora = DateTime.now();
    final hoje = inicioDia(agora);
    final saudacao = agora.hour < 12 ? 'Bom dia' : (agora.hour < 18 ? 'Boa tarde' : 'Boa noite');
    final nome = str(auth.currentUser?.displayName).split(' ').first;
    final data = DateFormat("EEEE, d 'de' MMMM", 'pt_BR').format(agora);

    final atalhos = <(String, IconData, List<Color>, VoidCallback)>[
      ('Novo agendamento', Icons.add, _azul, () => Navigator.push(context, MaterialPageRoute(builder: (_) => NovoAgendamentoProPage(dia: hoje)))),
      ('Clientes', Icons.people_outline, _azul, () => abrirTelaAzul(context, 'Clientes', const ClientesPage())),
      ('Agenda', Icons.calendar_month, _azul, () => irPara(1)),
      ('Comandas', Icons.receipt_long, _azul, () => irPara(2)),
      ('Caixa', Icons.attach_money, _azul, () => irPara(3)),
      ('Estoque', Icons.inventory_2_outlined, _azul, () => abrirTelaAzul(context, 'Estoque', const EstoquePage())),
      ('Financeiro', Icons.account_balance_wallet_outlined, _azul, () => abrirTelaAzul(context, 'Financeiro', const FluxoCaixaPage())),
      ('Contas a pagar', Icons.call_made, _azul, () => abrirTelaAzul(context, 'Contas a pagar', const FinanceiroPage(inicial: 1))),
      ('Contas a receber', Icons.call_received, _azul, () => abrirTelaAzul(context, 'Contas a receber', const FinanceiroPage(inicial: 0))),
      ('Relatório do contador', Icons.insert_chart_outlined, _azul, () => abrirTelaAzul(context, 'Relatório do contador', const FaturamentoPage())),
      ('Fechamento de comissões', Icons.price_check, _azul, () => abrirTelaAzul(context, 'Fechamento de comissões', const FechamentoComissoesPage())),
      ('Serviços e pacotes', Icons.content_cut, _azul, () => abrirTelaAzul(context, 'Serviços e pacotes', const ServicosPage())),
      ('Configurações', Icons.settings_outlined, _azul, () => irPara(4)),
    ];

    return Scaffold(
      appBar: semBarra ? null : barraAzul(context, 'Início'),
      backgroundColor: superficie2,
      body: LayoutBuilder(builder: (context, box) {
        // Tela larga (tablet deitado / computador): duas colunas, conteúdo centralizado.
        final largo = box.maxWidth >= 900;
        final faixaTeste = (cfg.emTeste && !semBarra && !emDemonstracao)
            ? Material(
                color: superficie2,
                child: InkWell(
                  onTap: () => abrirTelaAzul(context, 'Assinatura', AssinaturaProPage(servico: assinatura)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                            cfg.diasRestantesTeste <= 5
                                ? 'Seu teste grátis termina em ${cfg.diasRestantesTeste} dia(s). Assine para não perder o acesso.'
                                : 'Teste grátis: faltam ${cfg.diasRestantesTeste} dias',
                            style: TextStyle(color: cfg.diasRestantesTeste <= 5 ? vermelho : azulMarinho, fontWeight: FontWeight.w600)),
                      ),
                      Text('Assinar', style: TextStyle(color: azulAcao, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              )
            : null;
        final saudacaoW = Padding(
          padding: EdgeInsets.fromLTRB(largo ? 12 : 16, 14, 16, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(data[0].toUpperCase() + data.substring(1), style: TextStyle(color: textoSuave)),
            Text('$saudacao${nome.isEmpty ? '' : ', $nome'}!', style: TextStyle(fontSize: largo ? 28 : 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            SeloAberto(cfg: ConfigScope.of(context)),
          ]),
        );
        // Agendamentos de clientes esperando "aceitar/recusar" (de todos os barbeiros).
        final pendentes = PendentesAceite(
          fontes: [FontePendentes(barbeariaId: barbeariaId, profissionalId: meuProfissionalId)],
          por: meuProfissionalId == null ? 'barbearia' : 'barbeiro',
        );
        Widget tituloSecao(String t) => Padding(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 2),
              child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            );
        // Atalhos no mesmo estilo em todos os aparelhos (ícone ao lado do nome), com a agenda logo abaixo.
        // No celular aparecem os 8 primeiros e "Mais atalhos" mostra o resto, para a agenda ficar à vista.
        Widget tile((String, IconData, List<Color>, VoidCallback) a) => Material(
              color: superficie,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: linhaCor)),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: a.$4,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(gradient: LinearGradient(colors: a.$3), borderRadius: BorderRadius.circular(11)),
                      child: Icon(a.$2, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(a.$1, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                  ]),
                ),
              ),
            );
        final gradeAtalhos = Padding(
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(builder: (context, c) {
            final celular = !largo && c.maxWidth < 560;
            return ValueListenableBuilder<bool>(
              valueListenable: _todosAtalhos,
              builder: (context, todos, _) {
                final lista = celular && !todos ? atalhos.take(8).toList() : atalhos;
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  GridView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: celular ? 260 : 230, mainAxisExtent: 62, mainAxisSpacing: 8, crossAxisSpacing: 8),
                    children: [for (final a in lista) tile(a)],
                  ),
                  if (celular)
                    TextButton.icon(
                      onPressed: () => _todosAtalhos.value = !todos,
                      icon: Icon(todos ? Icons.expand_less : Icons.expand_more),
                      label: Text(todos ? 'Menos atalhos' : 'Mais atalhos (${atalhos.length - 8})'),
                    ),
                ]);
              },
            );
          }),
        );
        final painel = StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: col('agendamentos')
              .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(hoje))
              .where('data', isLessThan: Timestamp.fromDate(hoje.add(const Duration(days: 2))))
              .orderBy('data')
              .snapshots(),
          builder: (c, s) {
            final docs = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['status'] != 'cancelado' && d.data()['tipo'] != 'bloqueio').toList();
            final deHoje = docs.where((d) => mesmoDia(toDate(d.data()['data'])!, hoje)).toList();
            final indicadores = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: largo ? double.infinity : 760), child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    child: ValueListenableBuilder<String?>(
                      valueListenable: barbeiroEmFoco,
                      builder: (context, foco, _) {
                        final doDia = foco == null ? deHoje : deHoje.where((d) => d.data()['profissionalId'] == foco).toList();
                        final feitos = doDia.where((d) => d.data()['status'] == 'concluido').length;
                        return InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => irPara(1),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(gradient: LinearGradient(colors: _azul), borderRadius: BorderRadius.circular(16)),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(foco == null ? 'Atendimentos hoje' : 'Clientes hoje', style: const TextStyle(color: Colors.white70)),
                              Text('${doDia.length}', style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
                              Text(doDia.isEmpty ? 'agenda livre' : '$feitos concluído(s)', style: const TextStyle(color: Colors.white70)),
                            ]),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ValueListenableBuilder<String?>(
                      valueListenable: barbeiroEmFoco,
                      builder: (context, foco, _) => ProximoClienteCard(profissionalId: foco),
                    ),
                  ),
                ]),
              ))),
            );
            final alertas = <Widget>[
              AlertaEstoque(onTap: () => abrirTelaAzul(context, 'Estoque', const EstoquePage())),
            ];
            // Cartões de caixa e contas: só para o dono (o barbeiro não vê o financeiro da barbearia).
            final financeiro = <Widget>[
              if (meuProfissionalId == null) ...[
                CaixaHojeCard(onTap: () => irPara(3)),
                ContasVencendoCard(receber: false, onTap: () => abrirTelaAzul(context, 'Contas a pagar', const FinanceiroPage(inicial: 1))),
                ContasVencendoCard(receber: true, onTap: () => abrirTelaAzul(context, 'Contas a receber', const FinanceiroPage(inicial: 0))),
              ],
            ];
            if (box.maxWidth < 600) {
              // Celular: mesma organização do computador, uma coluna só (tablet usa as duas colunas do computador)
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _ProximosPorBarbeiro(agendamentosHoje: deHoje),
                const _AgendaDoBarbeiroEmFoco(),
                ...alertas,
                indicadores,
                ...financeiro,
                const _PacotesHojeCard(),
                const _MovimentoDoDia(),
              ]);
            }
            // Computador: próximos clientes de cada barbeiro em cima; embaixo a agenda do dia e, ao lado,
            // vendas de pacotes, avisos e o movimento do dia (novos agendamentos e confirmações).
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _ProximosPorBarbeiro(agendamentosHoje: deHoje),
              const SizedBox(height: 6),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Coluna da esquerda: agenda e, abaixo dela, números do dia, caixa, contas e atalhos.
                Expanded(
                  flex: 3,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const _AgendaDoBarbeiroEmFoco(),
                    indicadores,
                    tituloSecao('Acesso rápido'),
                    gradeAtalhos,
                  ]),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const _PacotesHojeCard(),
                    ...alertas,
                    ...financeiro,
                    const _MovimentoDoDia(),
                  ]),
                ),
              ]),
            ]);
          },
        );
        if (!largo) {
          final soCelular = box.maxWidth < 600;
          return ListView(padding: const EdgeInsets.only(bottom: 20), children: [
            if (faixaTeste != null) faixaTeste,
            saudacaoW,
            pendentes,
            painel,
            if (soCelular) tituloSecao('Acesso rápido'),
            if (soCelular) gradeAtalhos,
          ]);
        }
        return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 28), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (faixaTeste != null) faixaTeste,
                saudacaoW,
                pendentes,
                painel,
              ]),
            ),
          ),
        ]);
      }),
    );
  }
}

/// Celular: mostrar todos os atalhos do Início (ou só os 8 primeiros).
final _todosAtalhos = ValueNotifier<bool>(false);

/// Barbeiro selecionado no Início (lado a lado). A agenda logo abaixo e o "Próximo cliente" acompanham.
final barbeiroEmFoco = ValueNotifier<String?>(null);

class _BarbeirosHoje extends StatefulWidget {
  final List<Doc> agendamentosHoje;
  const _BarbeirosHoje({required this.agendamentosHoje});
  @override
  State<_BarbeirosHoje> createState() => _BarbeirosHojeState();
}

/// Cores no estilo Google (fundo claro + cor forte) para os cartões dos barbeiros.
final _coresGoogle = [
  (superficie2, Color(0xFF1A73E8)),
  (tintVermelho, Color(0xFFD93025)),
  (tintAmarelo, Color(0xFFE37400)),
  (tintVerde, Color(0xFF188038)),
];

/// Anel de 4 cores (azul, vermelho, amarelo e verde) em volta da foto.
class _AnelGoogle extends StatelessWidget {
  final Widget child;
  const _AnelGoogle({required this.child});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3.5),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(colors: [
            Color(0xFF4285F4), Color(0xFF4285F4), Color(0xFFEA4335), Color(0xFFEA4335),
            Color(0xFFFBBC04), Color(0xFFFBBC04), Color(0xFF34A853), Color(0xFF34A853),
          ], stops: [0, .25, .25, .5, .5, .75, .75, 1]),
        ),
        child: Container(padding: const EdgeInsets.all(2), decoration: BoxDecoration(color: fundoApp, shape: BoxShape.circle), child: child),
      );
}

class _BarbeirosHojeState extends State<_BarbeirosHoje> {
  void _mudouFoco() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    barbeiroEmFoco.addListener(_mudouFoco);
  }

  @override
  void dispose() {
    barbeiroEmFoco.removeListener(_mudouFoco);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, s) {
        final profs = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false).toList();
        if (profs.isEmpty) return const SizedBox();
        final idFoco = profs.any((p) => p.id == barbeiroEmFoco.value) ? barbeiroEmFoco.value! : profs.first.id;
        if (barbeiroEmFoco.value != idFoco) {
          WidgetsBinding.instance.addPostFrameCallback((_) => barbeiroEmFoco.value = idFoco);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Barbeiros', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Text('Toque no barbeiro para ver a agenda dele aqui embaixo', style: TextStyle(color: textoSuave, fontSize: 12)),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (context, box) {
              const espacoEntre = 8.0;
              final n = profs.length;
              final largura = ((box.maxWidth - espacoEntre * (n - 1)) / n).clamp(84.0, 150.0);
              final linha = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var i = 0; i < n; i++) ...[
                  if (i > 0) const SizedBox(width: espacoEntre),
                  SizedBox(width: largura, child: _cartao(profs[i], i, profs[i].id == idFoco, agora)),
                ],
              ]);
              final cabe = largura * n + espacoEntre * (n - 1) <= box.maxWidth + .5;
              return cabe ? linha : SingleChildScrollView(scrollDirection: Axis.horizontal, child: linha);
            }),
          ]),
        );
      },
    );
  }

  Widget _cartao(Doc p, int i, bool sel, DateTime agora) {
    final nome = str(p.data()['nome']).split(' ').first;
    final meus = widget.agendamentosHoje.where((a) => a.data()['profissionalId'] == p.id).toList()
      ..sort((a, b) => toDate(a.data()['data'])!.compareTo(toDate(b.data()['data'])!));
    final prox = primeiroOuNulo(meus.where((a) => a.data()['status'] == 'agendado' && toDate(a.data()['data'])!.isAfter(agora)));
    final (fundo, forte) = _coresGoogle[i % _coresGoogle.length];
    return Material(
      color: sel ? fundo : superficie,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: sel ? forte : linhaCor, width: sel ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => barbeiroEmFoco.value = p.id,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            sel ? _AnelGoogle(child: AvatarProf(p.data(), raio: 24)) : Padding(padding: const EdgeInsets.all(5.5), child: AvatarProf(p.data(), raio: 24)),
            const SizedBox(height: 4),
            Text(nome, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: sel ? forte : textoApp)),
            Text('${meus.length} hoje', style: TextStyle(color: textoSuave, fontSize: 11.5)),
            Text(prox == null ? 'Livre' : 'Próx. ${fmtHora(toDate(prox.data()['data'])!)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: prox == null ? verdeOk : azulAcao, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

List<Color> get _azul => gradTema;
const _verde = [Color(0xFF1FB456), Color(0xFF4CD07A)];
const _vermelho = [Color(0xFFE5455A), Color(0xFFF26B7D)];

/// Menu: capa com logo, dados da conta e cartões de cada módulo.
class MenuProPage extends StatefulWidget {
  final AssinaturaProService assinatura;
  const MenuProPage({super.key, required this.assinatura});
  @override
  State<MenuProPage> createState() => _MenuProPageState();
}

class _MenuProPageState extends State<MenuProPage> {
  bool _admin = false;

  @override
  void initState() {
    super.initState();
    souAdminSistema().then((v) {
      if (mounted) setState(() => _admin = v);
    });
  }

  Future<void> _trocarLogo() async {
    final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 600, maxHeight: 600, imageQuality: 85);
    if (img == null) return;
    final bytes = await img.readAsBytes();
    if (bytes.length > 700 * 1024) {
      if (mounted) aviso(context, 'Imagem muito grande. Use uma de até 700 KB.');
      return;
    }
    await configRef.update({'logoB64': base64Encode(bytes)});
  }

  /// Capa: uma foto da fachada ou do salão.
  Future<void> _trocarCapa() async {
    final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200, maxHeight: 700, imageQuality: 70);
    if (img == null) return;
    final bytes = await img.readAsBytes();
    if (bytes.length > 600 * 1024) {
      if (mounted) aviso(context, 'Foto muito grande. Tente outra.');
      return;
    }
    await configRef.update({'capaB64': base64Encode(bytes)});
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final u = auth.currentUser;
    void abrir(String t, Widget w) => abrirTelaAzul(context, t, w);
    return Scaffold(
      appBar: barraAzul(context, 'Menu'),
      backgroundColor: superficie2,
      body: ListView(padding: const EdgeInsets.only(bottom: 20), children: [
        CapaPerfil(onTrocarCapa: _trocarCapa, onTrocarLogo: _trocarLogo),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person)),
            title: Text(str(u?.displayName).isEmpty ? cfg.nome : u!.displayName!, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(str(u?.email)),
          ),
        ),
        CartaoMenu(
          cor: azulMarinho,
          icone: Icons.workspace_premium,
          titulo: cfg.emTeste ? 'Teste grátis: ${cfg.diasRestantesTeste} dias' : 'Assinatura BarberBills Pro',
          subtitulo: cfg.emTeste ? 'Depois, planos a partir de R\$ 14,90/mês' : '${nomePlanoBarbearia(cfg)} até ${cfg.assinaturaAte == null ? '-' : fmtData(cfg.assinaturaAte!)}',
          destaque: cfg.emTeste,
          onTap: () => abrir('Assinatura', AssinaturaProPage(servico: widget.assinatura)),
        ),
        const _TituloMenu('Gestão'),
        CartaoMenu(cor: const Color(0xFFC2412D), icone: Icons.groups_outlined, titulo: 'Barbeiros', subtitulo: 'Equipe, fotos, comissões e acesso dos barbeiros', onTap: () => abrir('Barbeiros', const EquipePage())),
        CartaoMenu(cor: const Color(0xFF1B4A7A), icone: Icons.people_outline, titulo: 'Clientes', subtitulo: 'Clientes da barbearia', onTap: () => abrir('Clientes', const ClientesPage())),
        CartaoMenu(cor: const Color(0xFFB8820A), icone: Icons.card_giftcard, titulo: 'Gestão de pacotes', subtitulo: 'Pacotes dos clientes, pagamentos pendentes, créditos usados e relatório', onTap: () => abrir('Gestão de pacotes', const GestaoPacotesPage())),
        CartaoMenu(cor: const Color(0xFF8FB33A), icone: Icons.content_cut, titulo: 'Serviços', subtitulo: 'Preço, duração e descrição', onTap: () => abrir('Serviços', const ServicosSoPage())),
        CartaoMenu(cor: const Color(0xFFD08A1E), icone: Icons.card_giftcard, titulo: 'Pacotes', subtitulo: 'Combos de serviços com condições', onTap: () => abrir('Pacotes', const PacotesPage())),
        CartaoMenu(cor: const Color(0xFF0E7C86), icone: Icons.sell_outlined, titulo: 'Produtos', subtitulo: 'Produtos à venda e materiais', onTap: () => abrir('Produtos', const ProdutosPage())),
        CartaoMenu(cor: const Color(0xFF1F6FBF), icone: Icons.inventory_2_outlined, titulo: 'Estoque', subtitulo: 'Nota fiscal, entrada manual e baixa de consumo', onTap: () => abrir('Estoque', const EstoquePage())),
        const _TituloMenu('Financeiro'),
        CartaoMenu(cor: const Color(0xFF6B2FB5), icone: Icons.account_balance_wallet_outlined, titulo: 'Financeiro', subtitulo: 'Visão geral, fluxo de caixa, gráficos e relatórios', onTap: () => abrir('Financeiro', const FluxoCaixaPage())),
        CartaoMenu(cor: const Color(0xFFC2412D), icone: Icons.call_made, titulo: 'Contas a pagar', subtitulo: 'Despesas, comissões e vencimentos', onTap: () => abrir('Contas a pagar', const FinanceiroPage(inicial: 1))),
        CartaoMenu(cor: const Color(0xFF1E6FD9), icone: Icons.call_received, titulo: 'Contas a receber', subtitulo: 'O que os clientes e parceiros ainda vão pagar', onTap: () => abrir('Contas a receber', const FinanceiroPage(inicial: 0))),
        CartaoMenu(cor: const Color(0xFFC2412D), icone: Icons.price_check, titulo: 'Fechamento de comissões', subtitulo: 'Um valor consolidado por barbeiro e período', onTap: () => abrir('Fechamento de comissões', const FechamentoComissoesPage())),
        CartaoMenu(cor: const Color(0xFFD08A1E), icone: Icons.insert_chart_outlined, titulo: 'Relatório do contador', subtitulo: 'Recebimentos e despesas do mês', onTap: () => abrir('Relatório do contador', const FaturamentoPage())),
        const _TituloMenu('Ajustes'),
        CartaoMenu(cor: const Color(0xFF3AA64C), icone: Icons.storefront_outlined, titulo: 'Empresa', subtitulo: 'Dados, cores do app, horário de trabalho, bloqueios e recorrência', onTap: () => abrir('Empresa', const ConfigPage())),
        const ItensConta(),
        if (_admin)
          CartaoMenu(cor: const Color(0xFF3F3F46), icone: Icons.admin_panel_settings_outlined, titulo: 'Painel do administrador', subtitulo: 'Barbearias, testes, assinaturas e cortesias', onTap: () => abrir('Painel do administrador', const AdminSistemaPage())),
        const SizedBox(height: 8),
        Center(
          child: TextButton.icon(
            onPressed: () async {
              if (await confirmar(context, 'Sair da sua conta?', ok: 'Sair')) await sairDaConta();
            },
            icon: const Icon(Icons.logout, color: vermelho),
            label: const Text('Sair', style: TextStyle(color: vermelho)),
          ),
        ),
      ]),
    );
  }
}


class _TituloMenu extends StatelessWidget {
  final String texto;
  const _TituloMenu(this.texto);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
        child: Text(texto.toUpperCase(), style: TextStyle(color: textoSuave, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6)),
      );
}


/// Agenda de hoje do barbeiro escolhido no carrossel do Início.
/// Agenda do barbeiro selecionado no carrossel. Sempre abre no dia de hoje; dá para navegar entre os dias.
class _AgendaDoBarbeiroEmFoco extends StatefulWidget {
  const _AgendaDoBarbeiroEmFoco();
  @override
  State<_AgendaDoBarbeiroEmFoco> createState() => _AgendaDoBarbeiroEmFocoState();
}

class _AgendaDoBarbeiroEmFocoState extends State<_AgendaDoBarbeiroEmFoco> {
  DateTime _dia = inicioDia(DateTime.now());

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, s) {
        final profs = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false).toList();
        if (profs.isEmpty) return const SizedBox();
        return ValueListenableBuilder<String?>(
          valueListenable: barbeiroEmFoco,
          builder: (context, foco, _) {
            final p = profs.firstWhere((d) => d.id == foco, orElse: () => profs.first);
            final primeiro = str(p.data()['nome']).split(' ').first;
            final hoje = mesmoDia(_dia, DateTime.now());
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Container(
                    decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 4, 0),
                        child: Row(children: [
                          AvatarProf(p.data(), raio: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('Agenda de $primeiro', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          ),
                          TextButton(
                            onPressed: () => abrirTelaAzul(context, 'Agenda de $primeiro', AgendaProPage(profissionalId: p.id)),
                            child: const Text('Abrir agenda'),
                          ),
                        ]),
                      ),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        IconButton(
                          tooltip: 'Dia anterior',
                          icon: Icon(Icons.chevron_left, color: azulAcao),
                          onPressed: () => setState(() => _dia = _dia.subtract(const Duration(days: 1))),
                        ),
                        TextButton(
                          onPressed: () async {
                            final d = await escolherData(context, _dia);
                            if (d != null) setState(() => _dia = inicioDia(d));
                          },
                          child: Text('${hoje ? 'Hoje, ' : '${fmtDiaSemana(_dia)}, '}${fmtData(_dia)}',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        IconButton(
                          tooltip: 'Próximo dia',
                          icon: Icon(Icons.chevron_right, color: azulAcao),
                          onPressed: () => setState(() => _dia = _dia.add(const Duration(days: 1))),
                        ),
                        if (!hoje)
                          TextButton(onPressed: () => setState(() => _dia = inicioDia(DateTime.now())), child: const Text('Hoje')),
                      ]),
                      const Divider(height: 1),
                      AgendaDiaLista(key: ValueKey('ag_${p.id}_${_dia.millisecondsSinceEpoch}'), profissionalId: p.id, dia: _dia),
                    ]),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Lista dos atendimentos de um barbeiro num dia (horário, cliente, serviço e status).
class AgendaDiaLista extends StatelessWidget {
  final String profissionalId;
  final DateTime dia;
  const AgendaDiaLista({super.key, required this.profissionalId, required this.dia});

  @override
  Widget build(BuildContext context) {
    final ini = inicioDia(dia);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: agendamentosQ()
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(ini))
          .where('data', isLessThan: Timestamp.fromDate(ini.add(const Duration(days: 1))))
          .orderBy('data')
          .snapshots(),
      builder: (c, s) {
        if (s.hasError) return Padding(padding: const EdgeInsets.all(12), child: ErroTela(s.error));
        if (!s.hasData) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
        final itens = s.data!.docs.where((d) => d.data()['profissionalId'] == profissionalId && !const ['cancelado', 'recusado'].contains(d.data()['status'])).toList();
        if (itens.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Text('Nenhum atendimento neste dia.', style: TextStyle(color: textoSuave)),
          );
        }
        return Column(children: [
          for (final d in itens) LinhaAgendamento(doc: d),
        ]);
      },
    );
  }
}

/// Uma linha de agendamento com a cor do status. Tocar abre as ações.
class LinhaAgendamento extends StatelessWidget {
  final Doc doc;
  final String? extra; // ex.: nome da barbearia na agenda unificada do barbeiro
  final VoidCallback? onTap;
  const LinhaAgendamento({super.key, required this.doc, this.extra, this.onTap});

  @override
  Widget build(BuildContext context) {
    final m = doc.data();
    final ini = toDate(m['data'])!;
    final fim = toDate(m['fim']);
    final (fundo, borda, nomeStatus) = estiloStatus(statusDe(m));
    final bloqueio = m['tipo'] == 'bloqueio';
    return InkWell(
      onTap: onTap ?? () => acoesAgendamento(context, doc),
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: fundo,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: borda, width: 4)),
        ),
        child: Row(children: [
          SizedBox(
            width: 52,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fmtHora(ini), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              if (fim != null) Text(fmtHora(fim), style: TextStyle(color: textoSuave, fontSize: 12)),
            ]),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(bloqueio ? 'Horário bloqueado' : str(m['clienteNome']),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                [if (str(m['servicoNome']).isNotEmpty) str(m['servicoNome']), if (extra != null && extra!.isNotEmpty) extra!].join(' • '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: textoSuave, fontSize: 13),
              ),
            ]),
          ),
          if (!bloqueio)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(20), border: Border.all(color: borda)),
              child: Text(nomeStatus, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: borda)),
            ),
        ]),
      ),
    );
  }
}

/// Próximo cliente do barbeiro selecionado: o próximo atendimento futuro, em qualquer dia.
class ProximoClienteCard extends StatelessWidget {
  final String? profissionalId;
  const ProximoClienteCard({super.key, this.profissionalId});

  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: agendamentosQ()
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(agora.subtract(const Duration(minutes: 1))))
          .orderBy('data')
          .limit(400)
          .snapshots(),
      builder: (c, s) {
        final prox = primeiroOuNulo((s.data?.docs ?? <Doc>[]).where((d) {
          final m = d.data();
          return m['tipo'] != 'bloqueio' &&
              m['status'] == 'agendado' &&
              (profissionalId == null || m['profissionalId'] == profissionalId) &&
              toDate(m['data'])!.isAfter(agora);
        }));
        final hoje = inicioDia(agora);
        String quando(DateTime d) {
          final dd = inicioDia(d).difference(hoje).inDays;
          final dia = dd == 0 ? 'Hoje' : (dd == 1 ? 'Amanhã' : '${fmtDiaSemana(d)}, ${fmtDataCurta(d)}');
          return '$dia às ${fmtHora(d)}';
        }

        return Container(
          key: ValueKey('prox_${profissionalId ?? ''}_${prox?.id ?? ''}'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Próximo cliente', style: TextStyle(color: textoSuave)),
            const SizedBox(height: 4),
            if (!s.hasData)
              const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
            else if (prox == null)
              Text('Nenhum atendimento futuro agendado', style: TextStyle(color: textoSuave))
            else ...[
              Text(str(prox.data()['clienteNome']),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              Text(quando(toDate(prox.data()['data'])!),
                  style: TextStyle(color: azulAcao, fontWeight: FontWeight.w700, fontSize: 13)),
              Text(str(prox.data()['servicoNome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 13)),
              const SizedBox(height: 2),
              Text(estiloStatus(statusDe(prox.data())).$3,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: estiloStatus(statusDe(prox.data())).$2)),
            ],
          ]),
        );
      },
    );
  }
}


/// Início no computador: um cartão por barbeiro com a foto grande e o próximo cliente dele.
/// Tocar no cartão escolhe o barbeiro da agenda logo abaixo.
class _ProximosPorBarbeiro extends StatefulWidget {
  final List<Doc> agendamentosHoje;
  const _ProximosPorBarbeiro({required this.agendamentosHoje});
  @override
  State<_ProximosPorBarbeiro> createState() => _ProximosPorBarbeiroState();
}

class _ProximosPorBarbeiroState extends State<_ProximosPorBarbeiro> {
  void _mudou() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    barbeiroEmFoco.addListener(_mudou);
  }

  @override
  void dispose() {
    barbeiroEmFoco.removeListener(_mudou);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, sp) {
        final profs = (sp.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false).toList();
        if (profs.isEmpty) return const SizedBox();
        final idFoco = profs.any((p) => p.id == barbeiroEmFoco.value) ? barbeiroEmFoco.value! : profs.first.id;
        if (barbeiroEmFoco.value != idFoco) {
          WidgetsBinding.instance.addPostFrameCallback((_) => barbeiroEmFoco.value = idFoco);
        }
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: agendamentosQ()
              .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(agora.subtract(const Duration(minutes: 1))))
              .orderBy('data')
              .limit(400)
              .snapshots(),
          builder: (c, sa) {
            final futuros = (sa.data?.docs ?? <Doc>[])
                .where((d) => d.data()['tipo'] != 'bloqueio' && d.data()['status'] == 'agendado' && toDate(d.data()['data'])!.isAfter(agora))
                .toList();
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: LayoutBuilder(builder: (context, box) {
                const gap = 10.0;
                final n = profs.length;
                // Celular: cartões em pé (foto em cima), 3 por tela; tablet e computador: deitados, todos lado a lado
                // quando couber. A foto acompanha o tamanho do cartão para tudo ficar visível.
                final emPe = box.maxWidth < 600;
                final porTela = emPe ? (n < 3 ? n : 3) : n;
                final w = emPe
                    ? ((box.maxWidth - gap * (porTela - 1)) / porTela).clamp(96.0, 200.0)
                    : ((box.maxWidth - gap * (n - 1)) / n).clamp(190.0, 320.0);
                final linha = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var i = 0; i < n; i++) ...[
                    if (i > 0) const SizedBox(width: gap),
                    SizedBox(width: w, child: _cartao(profs[i], i, profs[i].id == idFoco, futuros, agora, largura: w, emPe: emPe)),
                  ],
                ]);
                final cabe = w * n + gap * (n - 1) <= box.maxWidth + .5;
                return cabe ? linha : SingleChildScrollView(scrollDirection: Axis.horizontal, child: linha);
              }),
            );
          },
        );
      },
    );
  }

  Widget _cartao(Doc p, int i, bool sel, List<Doc> futuros, DateTime agora, {double largura = 260, bool emPe = false}) {
    final (fundo, forte) = _coresGoogle[i % _coresGoogle.length];
    final hoje = widget.agendamentosHoje.where((a) => a.data()['profissionalId'] == p.id).toList();
    final prox = primeiroOuNulo(futuros.where((a) => a.data()['profissionalId'] == p.id));
    String quando(DateTime d) {
      final dd = inicioDia(d).difference(inicioDia(agora)).inDays;
      return '${dd == 0 ? 'Hoje' : (dd == 1 ? 'Amanhã' : '${fmtDiaSemana(d)} ${fmtDataCurta(d)}')} às ${fmtHora(d)}';
    }

    // foto proporcional ao cartão
    final raio = emPe ? (largura * .27).clamp(22.0, 40.0) : (largura * .15).clamp(26.0, 42.0);
    final foto = sel ? _AnelGoogle(child: AvatarProf(p.data(), raio: raio)) : Padding(padding: const EdgeInsets.all(5.5), child: AvatarProf(p.data(), raio: raio));
    if (emPe) {
      return Material(
        color: sel ? fundo : superficie,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: sel ? forte : linhaCor, width: sel ? 2 : 1)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => barbeiroEmFoco.value = p.id,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
            child: Column(children: [
              foto,
              const SizedBox(height: 6),
              Text(str(p.data()['nome']), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: sel ? forte : textoApp)),
              Text('${hoje.length} hoje', style: TextStyle(color: textoSuave, fontSize: 11.5)),
              const SizedBox(height: 4),
              if (prox == null)
                const Text('Sem próximo cliente', textAlign: TextAlign.center, maxLines: 2,
                    style: TextStyle(color: verdeOk, fontWeight: FontWeight.w700, fontSize: 11.5))
              else ...[
                Text(str(prox.data()['clienteNome']), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                Text(fmtHora(toDate(prox.data()['data'])!), style: TextStyle(color: azulAcao, fontWeight: FontWeight.w700, fontSize: 11.5)),
              ],
            ]),
          ),
        ),
      );
    }
    return Material(
      color: sel ? fundo : superficie,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: sel ? forte : linhaCor, width: sel ? 2 : 1)),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => barbeiroEmFoco.value = p.id,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            foto,
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(str(p.data()['nome']), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5, color: sel ? forte : textoApp)),
                Text('${hoje.length} atendimento(s) hoje', style: TextStyle(color: textoSuave, fontSize: 12)),
                const SizedBox(height: 6),
                if (prox == null)
                  const Text('Sem próximo cliente', style: TextStyle(color: verdeOk, fontWeight: FontWeight.w700, fontSize: 13))
                else ...[
                  Text('Próximo: ${str(prox.data()['clienteNome'])}', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                  Text('${quando(toDate(prox.data()['data'])!)} • ${str(prox.data()['servicoNome'])}', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: azulAcao, fontWeight: FontWeight.w700, fontSize: 12.5)),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Aviso de vendas de pacotes no Início: vendidos hoje e pedidos do app esperando pagamento.
class _PacotesHojeCard extends StatelessWidget {
  const _PacotesHojeCard();
  @override
  Widget build(BuildContext context) {
    final hoje = inicioDia(DateTime.now());
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('pacote_movs').where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(hoje)).snapshots(),
      builder: (c, sm) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('pacotes_vendidos').where('status', isEqualTo: 'pendente').snapshots(),
        builder: (c, sp) {
          final vendas = (sm.data?.docs ?? <Doc>[]).where((d) => d.data()['tipo'] == 'venda').toList();
          final usos = (sm.data?.docs ?? <Doc>[]).where((d) => d.data()['tipo'] == 'consumo').fold<int>(0, (a, d) => a + toInt(d.data()['creditos']));
          final total = vendas.fold<double>(0, (a, d) => a + toDouble(d.data()['valorVenda']));
          final pend = sp.data?.docs ?? <Doc>[];
          final cor = pend.isNotEmpty ? laranja : const Color(0xFFB8820A);
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Material(
              color: cor.withAlpha(22),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cor.withAlpha(120))),
              child: ListTile(
                onTap: () => abrirTelaAzul(context, 'Gestão de pacotes', const GestaoPacotesPage()),
                leading: CircleAvatar(backgroundColor: cor, child: const Icon(Icons.card_giftcard, color: Colors.white)),
                title: Text(
                  vendas.isEmpty ? 'Nenhum pacote vendido hoje' : '${vendas.length} pacote(s) vendido(s) hoje • ${brl(total)}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text([
                  if (pend.isNotEmpty) '${pend.length} pedido(s) do app aguardando pagamento',
                  '$usos crédito(s) usado(s) hoje',
                ].join(' • ')),
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Movimento do dia: novos agendamentos e confirmações, o mais recente em cima, com o barbeiro.
/// Só mostra o que aconteceu hoje (no dia seguinte começa vazia).
class _MovimentoDoDia extends StatelessWidget {
  const _MovimentoDoDia();
  @override
  Widget build(BuildContext context) {
    final hoje = Timestamp.fromDate(inicioDia(DateTime.now()));
    Stream<QuerySnapshot<Map<String, dynamic>>> desde(String campo) => col('agendamentos').where(campo, isGreaterThanOrEqualTo: hoje).snapshots();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: desde('criadoEm'),
      builder: (c, s1) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: desde('respondidoEm'),
        builder: (c, s2) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: desde('confirmadoEm'),
          builder: (c, s3) {
            final eventos = <(DateTime, String, Map<String, dynamic>)>[];
            final novos = (s1.data?.docs ?? <Doc>[]).where((d) => d.data()['tipo'] != 'bloqueio').toList();
            for (final d in novos) {
              final t = toDate(d.data()['criadoEm']);
              if (t != null) eventos.add((t, 'novo', d.data()));
            }
            for (final d in s2.data?.docs ?? <Doc>[]) {
              final t = toDate(d.data()['respondidoEm']);
              if (t != null) eventos.add((t, d.data()['resposta'] == 'recusado' ? 'recusado' : 'confirmado', d.data()));
            }
            for (final d in s3.data?.docs ?? <Doc>[]) {
              final t = toDate(d.data()['confirmadoEm']);
              if (t != null && toDate(d.data()['respondidoEm']) == null) eventos.add((t, 'confirmado', d.data()));
            }
            eventos.sort((a, b) => b.$1.compareTo(a.$1));
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Container(
                decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                    child: Row(children: [
                      const Expanded(child: Text('Movimento de hoje', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(color: azulAcao.withAlpha(28), borderRadius: BorderRadius.circular(20)),
                        child: Text('${novos.length} agendamento(s) hoje',
                            style: TextStyle(color: azulAcao, fontWeight: FontWeight.w800, fontSize: 12)),
                      ),
                    ]),
                  ),
                  if (eventos.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                      child: Text('Nenhum agendamento ou confirmação hoje. Aparecem aqui assim que acontecerem.', style: TextStyle(color: textoSuave)),
                    ),
                  for (final e in eventos.take(5)) ...[
                    Divider(height: 1, color: linhaCor),
                    _linha(e.$1, e.$2, e.$3),
                  ],
                  const SizedBox(height: 4),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _linha(DateTime quando, String tipo, Map<String, dynamic> m) {
    final (cor, icone, rotulo) = switch (tipo) {
      'confirmado' => (verdeOk, Icons.check_circle, 'Confirmou'),
      'recusado' => (vermelho, Icons.cancel, 'Recusado'),
      _ => (azulAcao, Icons.event_available, 'Agendou'),
    };
    final horario = toDate(m['data']);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(children: [
        Icon(icone, color: cor, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$rotulo: ${str(m['clienteNome']).isEmpty ? 'Cliente' : str(m['clienteNome'])}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
            Text(
              [
                if (str(m['profissionalNome']).isNotEmpty) str(m['profissionalNome']),
                if (str(m['servicoNome']).isNotEmpty) str(m['servicoNome']),
                if (horario != null) '${fmtDataCurta(horario)} às ${fmtHora(horario)}',
              ].join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textoSuave, fontSize: 12.5),
            ),
          ]),
        ),
        Text(fmtHora(quando), style: TextStyle(color: textoSuave, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}
