import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../aluguel/aluguel.dart' show alugueisRef, cobrancasRef, chaveMes, nomeMes, taxaDe, taxaAluguelPct, tiposAluguel, descricaoItens;
import '../core/config.dart';
import '../core/planos.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import '../core/perfil.dart' show irParaSitePublico;
import '../pro/admin_saas_page.dart' show AdminSistemaPage, souAdminSistema;

/// Financeiro do dono do BarberBills (só administradores leem e gravam — veja firestore.rules).
CollectionReference<Map<String, dynamic>> get finAdminRef => db.collection('admin_financeiro');

/// Sair da área restrita: encerra a sessão e vai para a página pública do site.
Future<void> _sair() async {
  try {
    await auth.signOut();
  } catch (_) {}
  irParaSitePublico();
}

/// Lança no financeiro do administrador (usado também pelo painel de barbearias ao registrar Pix).
Future<void> lancarFinanceiroAdmin({
  required String tipo, // receber | pagar
  required String descricao,
  required String categoria,
  required double valor,
  DateTime? vencimento,
  bool pago = false,
  String? barbeariaId,
  String? barbeariaNome,
  String origem = 'manual',
  String? chave, // id fixo (evita lançar duas vezes a mesma coisa)
}) async {
  final dados = {
    'tipo': tipo,
    'descricao': descricao,
    'categoria': categoria,
    'valor': valor,
    'vencimento': Timestamp.fromDate(vencimento ?? DateTime.now()),
    'status': pago ? 'pago' : 'aberto',
    if (pago) 'pagoEm': FieldValue.serverTimestamp(),
    if (barbeariaId != null) 'barbeariaId': barbeariaId,
    if (barbeariaNome != null) 'barbeariaNome': barbeariaNome,
    'origem': origem,
    'criadoEm': FieldValue.serverTimestamp(),
    'criadoPor': auth.currentUser?.email,
  };
  if (chave != null) {
    await finAdminRef.doc(chave).set(dados, SetOptions(merge: true));
  } else {
    await finAdminRef.add(dados);
  }
}

const categoriasReceber = ['Assinatura (Google Play)', 'Assinatura (Pix / por fora)', 'Comissão aluguel de cadeira', 'Outras receitas'];
const categoriasPagar = ['Google Play / taxas', 'Servidor e e-mail', 'Impostos', 'Marketing', 'Contador', 'Outras despesas'];

/// Painel do administrador (computador e tablet; no celular abre a versão compacta): abre pelo link "Área restrita" no rodapé do site
/// (barberbills.com.br/app/?admin=1). Só entra quem está em admins/{e-mail}.
class PainelAdminGate extends StatefulWidget {
  const PainelAdminGate({super.key});
  @override
  State<PainelAdminGate> createState() => _PainelAdminGateState();
}

class _PainelAdminGateState extends State<PainelAdminGate> {
  final _email = TextEditingController();
  final _senha = TextEditingController();
  bool _ocupado = false;
  String _erro = '';

  Future<void> _entrar({bool criar = false}) async {
    setState(() {
      _ocupado = true;
      _erro = '';
    });
    try {
      final e = _email.text.trim().toLowerCase();
      if (criar) {
        await auth.createUserWithEmailAndPassword(email: e, password: _senha.text);
      } else {
        await auth.signInWithEmailAndPassword(email: e, password: _senha.text);
      }
      _senha.clear();
    } on FirebaseAuthException catch (x) {
      _erro = switch (x.code) {
        'invalid-credential' || 'wrong-password' || 'user-not-found' || 'invalid-email' => 'E-mail ou senha incorretos.',
        'email-already-in-use' => 'Este e-mail já tem login. Use "Entrar".',
        'weak-password' => 'Senha fraca: use pelo menos 6 caracteres.',
        _ => 'Não foi possível entrar (${x.code}).',
      };
    } catch (x) {
      _erro = 'Não foi possível entrar: $x';
    }
    if (mounted) setState(() => _ocupado = false);
  }

  Widget _cartao(List<Widget> filhos) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Image.asset(temaEscuro.value ? 'assets/logo_horizontal_claro.png' : 'assets/logo_horizontal.png', height: 110),
                const SizedBox(height: 8),
                const Text('Área restrita — Administração', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                const SizedBox(height: 18),
                ...filhos,
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: auth.authStateChanges(),
      builder: (c, s) {
        final u = s.data;
        if (s.connectionState == ConnectionState.waiting) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        if (u == null || u.isAnonymous) {
          return Scaffold(
            body: _cartao([
              TextField(controller: _email, decoration: rotulo('E-mail'), keyboardType: TextInputType.emailAddress, autofillHints: const [], enableSuggestions: false, autocorrect: false),
              espaco,
              TextField(controller: _senha, obscureText: true, decoration: rotulo('Senha'), onSubmitted: (_) => _entrar()),
              if (_erro.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_erro, style: const TextStyle(color: vermelho))),
              const SizedBox(height: 16),
              FilledButton(onPressed: _ocupado ? null : _entrar, child: Text(_ocupado ? 'Entrando...' : 'Entrar')),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _ocupado ? null : () => _entrar(criar: true),
                child: const Text('Primeiro acesso: criar o login com o e-mail e a senha digitados'),
              ),
            ]),
          );
        }
        return FutureBuilder<bool>(
          key: ValueKey(u.uid),
          future: souAdminSistema(),
          builder: (c, a) {
            if (!a.hasData) return const Scaffold(body: Center(child: CircularProgressIndicator()));
            if (a.data != true) {
              return Scaffold(
                body: _cartao([
                  Text('A conta ${u.email} não tem acesso ao painel do administrador.', textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  OutlinedButton(onPressed: _sair, child: const Text('Sair')),
                ]),
              );
            }
            // Celular (ex.: Safari do iPhone): versão compacta com a lista de barbearias, cortesias e IA.
            if (MediaQuery.sizeOf(c).width < 700) {
              return Scaffold(
                appBar: AppBar(
                  title: const Text('Admin — Barbearias'),
                  actions: [IconButton(tooltip: 'Sair', onPressed: _sair, icon: const Icon(Icons.logout))],
                ),
                body: const AdminSistemaPage(),
              );
            }
            return const PainelAdminPage();
          },
        );
      },
    );
  }
}

class PainelAdminPage extends StatefulWidget {
  const PainelAdminPage({super.key});
  @override
  State<PainelAdminPage> createState() => _PainelAdminPageState();
}

class _PainelAdminPageState extends State<PainelAdminPage> {
  int _aba = 0;
  static const _abas = [
    (Icons.dashboard_outlined, 'Visão geral'),
    (Icons.storefront_outlined, 'Barbearias'),
    (Icons.content_cut, 'Barbeiros'),
    (Icons.chair_outlined, 'Aluguel de cadeiras'),
    (Icons.account_balance_wallet_outlined, 'Financeiro'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          extended: true,
          minExtendedWidth: 230,
          selectedIndex: _aba,
          onDestinationSelected: (i) => setState(() => _aba = i),
          leading: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
            child: Column(children: [
              Image.asset(temaEscuro.value ? 'assets/logo_horizontal_claro.png' : 'assets/logo_horizontal.png', height: 72),
              const SizedBox(height: 4),
              Text('Administração', style: TextStyle(color: textoSuave, fontWeight: FontWeight.w700)),
            ]),
          ),
          trailing: Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Column(children: [
              Text(str(auth.currentUser?.email), style: TextStyle(color: textoSuave, fontSize: 12)),
              TextButton.icon(onPressed: _sair, icon: const Icon(Icons.logout, size: 18), label: const Text('Sair')),
            ]),
          ),
          destinations: [for (final a in _abas) NavigationRailDestination(icon: Icon(a.$1), label: Text(a.$2))],
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
              child: Text(_abas[_aba].$2, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: switch (_aba) {
                0 => const _VisaoGeral(),
                1 => const AdminSistemaPage(),
                2 => const _Barbeiros(),
                3 => const _Alugueis(),
                _ => const _FinanceiroAdmin(),
              },
            ),
          ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- visão geral

double _precoBarbearia(AppConfig cfg) {
  final p = planoAtual(cfg) ?? planoPorId('premium')!;
  return cfg.assinaturaCiclo == 'anual' ? p.anual : p.mensal;
}

double _mensalEquivalente(AppConfig cfg) {
  final p = planoAtual(cfg) ?? planoPorId('premium')!;
  return cfg.assinaturaCiclo == 'anual' ? p.anual / 12 : p.mensal;
}

class _Kpi extends StatelessWidget {
  final String titulo, valor;
  final String? rodape;
  final IconData icone;
  final Color? cor;
  const _Kpi(this.titulo, this.valor, this.icone, {this.rodape, this.cor});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 250,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icone, color: cor ?? douradoTexto, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(titulo, style: TextStyle(color: textoSuave, fontWeight: FontWeight.w600))),
              ]),
              const SizedBox(height: 8),
              Text(valor, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: cor)),
              if (rodape != null) Text(rodape!, style: TextStyle(color: textoSuave, fontSize: 12)),
            ]),
          ),
        ),
      );
}

Widget _tabela(List<String> cab, List<List<String>> linhas, {List<bool>? numero}) => Card(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingTextStyle: const TextStyle(fontWeight: FontWeight.w800),
          columns: [for (var i = 0; i < cab.length; i++) DataColumn(label: Text(cab[i]), numeric: numero?[i] ?? false)],
          rows: [for (final l in linhas) DataRow(cells: [for (final c in l) DataCell(Text(c))])],
        ),
      ),
    );

Future<void> _copiarTabela(BuildContext context, List<String> cab, List<List<String>> linhas) async {
  final t = [cab, ...linhas].map((l) => l.join('\t')).join('\n');
  await Clipboard.setData(ClipboardData(text: t));
  if (context.mounted) aviso(context, 'Tabela copiada. Cole no Excel ou no Google Planilhas.');
}

class _VisaoGeral extends StatelessWidget {
  const _VisaoGeral();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('barbearias').snapshots(),
      builder: (c, sb) {
        if (sb.hasError) return ErroTela(sb.error);
        if (!sb.hasData) return const Center(child: CircularProgressIndicator());
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db.collection('barbeiros').snapshots(),
          builder: (c, sp) {
            final agora = DateTime.now();
            final barbs = sb.data!.docs.where((d) => d.data()['demo'] != true).toList();
            final cfgs = [for (final d in barbs) (d, AppConfig.fromMap(d.id, d.data()))];
            final novas30 = cfgs.where((e) => e.$2.trialInicio?.isAfter(agora.subtract(const Duration(days: 30))) ?? false).length;
            final ativas = cfgs.where((e) => e.$2.assinaturaAte?.isAfter(agora) ?? false).toList();
            final teste = cfgs.where((e) => e.$2.emTeste).length;
            final vencidas = cfgs.length - ativas.length - teste;
            // assinantes por plano × ciclo × origem
            final grupos = <String, (String, String, String, int, double)>{};
            double mrr = 0;
            int renova = 0, vencem30 = 0;
            for (final e in ativas) {
              final origem = str(e.$1.data()['assinaturaOrigem']);
              final cortesia = origem == 'cortesia';
              final p = planoAtual(e.$2) ?? planoPorId('premium')!;
              final ciclo = e.$2.assinaturaCiclo == 'anual' ? 'anual' : 'mensal';
              final rotOrigem = cortesia ? 'Cortesia' : (origem == 'pix' ? 'Pix / por fora' : 'Google Play');
              final k = '${p.nome}|$ciclo|$rotOrigem';
              final preco = cortesia ? 0.0 : _precoBarbearia(e.$2);
              final g = grupos[k] ?? (p.nome, ciclo, rotOrigem, 0, preco);
              grupos[k] = (g.$1, g.$2, g.$3, g.$4 + 1, preco);
              if (!cortesia) mrr += _mensalEquivalente(e.$2);
              if (e.$1.data()['assinaturaRenova'] == true) renova++;
              if (e.$2.assinaturaAte!.isBefore(agora.add(const Duration(days: 30)))) vencem30++;
            }
            // plano do barbeiro
            final contasBarbeiro = sp.data?.docs ?? <Doc>[];
            int barbAssin = 0, barbTeste = 0;
            for (final d in contasBarbeiro) {
              final m = d.data();
              final ate = toDate(m['assinaturaAte']);
              if (ate?.isAfter(agora) ?? false) {
                barbAssin++;
                final anual = str(m['assinaturaCiclo']) == 'anual';
                final cortesia = str(m['assinaturaOrigem']) == 'cortesia';
                final k = 'Barbeiro|${anual ? 'anual' : 'mensal'}|${cortesia ? 'Cortesia' : 'Google Play'}';
                final preco = cortesia ? 0.0 : (anual ? precoBarbeiroAnual : precoBarbeiroMensal);
                final g = grupos[k] ?? ('Barbeiro', anual ? 'anual' : 'mensal', cortesia ? 'Cortesia' : 'Google Play', 0, preco);
                grupos[k] = (g.$1, g.$2, g.$3, g.$4 + 1, preco);
                if (!cortesia) mrr += anual ? precoBarbeiroAnual / 12 : precoBarbeiroMensal;
                if (m['assinaturaRenova'] == true) renova++;
              } else if (toDate(m['trialAte'])?.isAfter(agora) ?? false) {
                barbTeste++;
              }
            }
            final linhasPlanos = (grupos.values.toList()..sort((a, b) => '${a.$1}${a.$2}'.compareTo('${b.$1}${b.$2}')))
                .map((g) => [g.$1, g.$2, g.$3, '${g.$4}', brl(g.$5), brl(g.$5 * g.$4)])
                .toList();
            const cabPlanos = ['Plano', 'Ciclo', 'Origem', 'Assinantes', 'Preço', 'Total por ciclo'];
            return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                _Kpi('Barbearias cadastradas', '${cfgs.length}', Icons.storefront, rodape: '$novas30 nos últimos 30 dias'),
                _Kpi('Barbearias assinantes', '${ativas.length}', Icons.verified, cor: verdeOk, rodape: '$teste em teste • $vencidas sem assinatura'),
                _Kpi('Barbeiros (contas)', '${contasBarbeiro.length}', Icons.content_cut, rodape: '$barbAssin assinantes • $barbTeste em teste'),
                const _KpiClientes(),
                _Kpi('Receita recorrente mensal', brl(mrr), Icons.autorenew, cor: verdeOk, rodape: 'anuais divididos por 12; sem cortesias'),
                _Kpi('Receita anual projetada', brl(mrr * 12), Icons.trending_up, rodape: 'antes da taxa do Google Play'),
                _Kpi('Renovação automática ligada', '$renova', Icons.repeat, rodape: '$vencem30 barbearia(s) vencem em 30 dias'),
                _BarbeirosNasBarbearias(ids: [for (final d in barbs) d.id]),
              ]),
              const SizedBox(height: 20),
              Row(children: [
                const Expanded(child: Text('Assinantes por plano', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                TextButton.icon(
                  onPressed: () => _copiarTabela(context, cabPlanos, linhasPlanos),
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copiar tabela'),
                ),
              ]),
              if (linhasPlanos.isEmpty)
                const Padding(padding: EdgeInsets.all(12), child: Text('Nenhum assinante ativo ainda.'))
              else
                _tabela(cabPlanos, linhasPlanos, numero: const [false, false, false, true, true, true]),
              const SizedBox(height: 8),
              Text('Preços de tabela do app. O Google Play desconta a taxa dele (normalmente 15%) antes de repassar.',
                  style: TextStyle(color: textoSuave, fontSize: 12)),
              const SizedBox(height: 20),
              const Text('Vencimentos e testes acabando', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              _tabela(
                const ['Barbearia', 'Dono', 'Situação', 'Até'],
                [
                  for (final e in (cfgs.where((e) {
                    final ate = (e.$2.assinaturaAte?.isAfter(agora) ?? false) ? e.$2.assinaturaAte : (e.$2.emTeste ? e.$2.trialAte : null);
                    return ate != null && ate.isBefore(agora.add(const Duration(days: 15)));
                  }).toList()
                    ..sort((a, b) => (a.$2.assinaturaAte ?? a.$2.trialAte ?? agora).compareTo(b.$2.assinaturaAte ?? b.$2.trialAte ?? agora))))
                    [
                      e.$2.nome,
                      str(e.$1.data()['donoEmail']),
                      (e.$2.assinaturaAte?.isAfter(agora) ?? false) ? 'Assinatura vence' : 'Teste acaba',
                      fmtData(((e.$2.assinaturaAte?.isAfter(agora) ?? false) ? e.$2.assinaturaAte : e.$2.trialAte)!),
                    ],
                ],
              ),
            ]);
          },
        );
      },
    );
  }
}

class _KpiClientes extends StatelessWidget {
  const _KpiClientes();
  @override
  Widget build(BuildContext context) => FutureBuilder<AggregateQuerySnapshot>(
        future: db.collection('users').where('role', isEqualTo: 'cliente').count().get(),
        builder: (c, s) => _Kpi('Clientes cadastrados', s.hasData ? '${s.data!.count ?? 0}' : '…', Icons.people_outline,
            rodape: 'contas do app do cliente'),
      );
}

/// Soma os barbeiros ativos cadastrados nas equipes das barbearias (mesmo e-mail conta uma vez por barbearia).
class _BarbeirosNasBarbearias extends StatelessWidget {
  final List<String> ids;
  const _BarbeirosNasBarbearias({required this.ids});
  static final _cache = <String, Future<(int, int)>>{};

  Future<(int, int)> _contar() async {
    var total = 0;
    final emails = <String>{};
    await Future.wait(ids.map((bid) async {
      try {
        final q = await db.collection('barbearias').doc(bid).collection('profissionais').get();
        final ativos = q.docs.map((d) => d.data()).where((m) => m['ativo'] != false).toList();
        total += contarBarbeiros(ativos);
        for (final m in ativos) {
          final e = str(m['email']).trim().toLowerCase();
          if (e.isNotEmpty) emails.add(e);
        }
      } catch (_) {}
    }));
    return (total, emails.length);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(int, int)>(
        future: _cache.putIfAbsent(ids.join(','), _contar),
        builder: (c, s) => _Kpi('Barbeiros nas equipes', s.hasData ? '${s.data!.$1}' : '…', Icons.groups_outlined,
            rodape: s.hasData ? '${s.data!.$2} com e-mail (pessoas diferentes)' : 'somando as barbearias'),
      );
}

// ---------------------------------------------------------------- barbeiros

class _Barbeiros extends StatelessWidget {
  const _Barbeiros();
  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('barbeiros').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final agora = DateTime.now();
          final docs = s.data!.docs.toList()..sort((a, b) => str(a.data()['nome']).compareTo(str(b.data()['nome'])));
          String sit(Map<String, dynamic> m) {
            final ate = toDate(m['assinaturaAte']);
            if (ate?.isAfter(agora) ?? false) return 'Assinante (${str(m['assinaturaCiclo']).isEmpty ? 'mensal' : str(m['assinaturaCiclo'])}) até ${fmtData(ate!)}';
            final t = toDate(m['trialAte']);
            if (t?.isAfter(agora) ?? false) return 'Teste até ${fmtData(t!)}';
            return 'Sem plano (usa grátis pela barbearia)';
          }

          final cab = ['Nome', 'E-mail', 'Situação', 'Desde'];
          final linhas = [
            for (final d in docs)
              [
                str(d.data()['nome']).isEmpty ? '—' : str(d.data()['nome']),
                str(d.data()['email']),
                sit(d.data()),
                toDate(d.data()['trialInicio'] ?? d.data()['criadoEm']) == null ? '' : fmtData(toDate(d.data()['trialInicio'] ?? d.data()['criadoEm'])!),
              ],
          ];
          return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            Row(children: [
              Expanded(child: Text('${docs.length} barbeiro(s) com conta própria no app', style: TextStyle(color: textoSuave))),
              TextButton.icon(onPressed: () => _copiarTabela(context, cab, linhas), icon: const Icon(Icons.copy, size: 18), label: const Text('Copiar tabela')),
            ]),
            _tabela(cab, linhas),
          ]);
        },
      );
}

// ---------------------------------------------------------------- aluguel de cadeiras

class _Alugueis extends StatefulWidget {
  const _Alugueis();
  @override
  State<_Alugueis> createState() => _AlugueisState();
}

class _AlugueisState extends State<_Alugueis> {
  DateTime _mes = DateTime(DateTime.now().year, DateTime.now().month);
  final _abertas = <String>{}; // barbearias com o detalhe aberto

  String _chave(String bid) => 'aluguel_${bid}_${chaveMes(_mes)}';

  Future<void> _lancarAReceber(String bid, String nome, double comissao) => lancarFinanceiroAdmin(
        tipo: 'receber',
        descricao: 'Comissão aluguel de cadeiras — $nome — ${nomeMes(_mes)}',
        categoria: 'Comissão aluguel de cadeira',
        valor: comissao,
        vencimento: DateTime(_mes.year, _mes.month + 1, 10),
        barbeariaId: bid,
        barbeariaNome: nome,
        origem: 'aluguel',
        chave: _chave(bid),
      );

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('barbearias').snapshots(),
        builder: (c, sb) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: alugueisRef.where('status', isEqualTo: 'confirmado').snapshots(),
          builder: (c, s) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: finAdminRef.where('origem', isEqualTo: 'aluguel').snapshots(),
            builder: (c, sf) {
              if (s.hasError) return ErroTela(s.error);
              if (!s.hasData || !sb.hasData) return const Center(child: CircularProgressIndicator());
              final barbs = sb.data!.docs.where((d) => d.data()['demo'] != true).toList();
              final cfg = {for (final d in barbs) d.id: AppConfig.fromMap(d.id, d.data())};
              final lanc = {for (final d in sf.data?.docs ?? <Doc>[]) d.id: d.data()};
              // aluguéis confirmados no mês, por barbearia
              final porBarb = <String, List<Map<String, dynamic>>>{};
              for (final d in s.data!.docs) {
                final ce = toDate(d.data()['confirmadoEm']);
                if (ce == null || ce.year != _mes.year || ce.month != _mes.month) continue;
                final bid = str(d.data()['barbeariaId']);
                if (!cfg.containsKey(bid)) continue;
                porBarb.putIfAbsent(bid, () => []).add(d.data());
              }
              double alugado(String bid) => (porBarb[bid] ?? const []).fold<double>(0, (a, m) => a + toDouble(m['valor']));
              double comissao(String bid) => (porBarb[bid] ?? const []).fold<double>(0, (a, m) => a + taxaDe(m));
              // todas as barbearias: as que alugaram primeiro
              final ids = cfg.keys.toList()
                ..sort((a, b) {
                  final x = comissao(b).compareTo(comissao(a));
                  return x != 0 ? x : cfg[a]!.nome.toLowerCase().compareTo(cfg[b]!.nome.toLowerCase());
                });
              final totalAlug = ids.fold<double>(0, (a, b) => a + alugado(b));
              final totalTaxa = ids.fold<double>(0, (a, b) => a + comissao(b));
              final semLancar = [for (final b in ids) if (comissao(b) > 0 && !lanc.containsKey(_chave(b))) b];
              final cab = ['Barbearia', 'Razão social', 'CNPJ', 'Aluguéis', 'Valor alugado', 'Comissão BarberBills (${fmtNum(taxaAluguelPct)}%)', 'Situação'];
              String situacao(String bid) {
                final l = lanc[_chave(bid)];
                if (comissao(bid) == 0) return 'Sem aluguel';
                if (l == null) return 'Não lançada';
                return l['status'] == 'pago' ? 'Recebida' : 'A receber';
              }

              final linhas = [
                for (final b in ids)
                  [cfg[b]!.nome, cfg[b]!.razaoSocial, cfg[b]!.cnpj, '${porBarb[b]?.length ?? 0}', brl(alugado(b)), brl(comissao(b)), situacao(b)],
              ];
              return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
                Row(children: [
                  IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month - 1)), icon: const Icon(Icons.chevron_left)),
                  Text(nomeMes(_mes), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                  IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month + 1)), icon: const Icon(Icons.chevron_right)),
                  const Spacer(),
                  TextButton.icon(onPressed: () => _copiarTabela(context, cab, linhas), icon: const Icon(Icons.copy, size: 18), label: const Text('Copiar para nota fiscal')),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: semLancar.isEmpty
                        ? null
                        : () async {
                            final total = semLancar.fold<double>(0, (a, b) => a + comissao(b));
                            if (!await confirmar(context,
                                'Lançar ${semLancar.length} comissão(ões) de ${nomeMes(_mes)} (${brl(total)}) como contas a receber no seu financeiro?\nVencimento: dia 10 do mês seguinte.',
                                ok: 'Lançar')) {
                              return;
                            }
                            for (final b in semLancar) {
                              await _lancarAReceber(b, cfg[b]!.nome, comissao(b));
                            }
                            if (context.mounted) aviso(context, 'Contas a receber lançadas no Financeiro.');
                          },
                    icon: const Icon(Icons.playlist_add),
                    label: Text(semLancar.isEmpty ? 'Tudo lançado' : 'Gerar contas a receber (${semLancar.length})'),
                  ),
                ]),
                Wrap(spacing: 8, children: [
                  _Kpi('Total alugado no mês', brl(totalAlug), Icons.chair),
                  _Kpi('Comissão a faturar', brl(totalTaxa), Icons.receipt_long, cor: verdeOk, rodape: 'emitir nota fiscal por barbearia'),
                  _Kpi('Barbearias', '${ids.length}', Icons.storefront, rodape: '${porBarb.length} alugaram neste mês'),
                ]),
                const SizedBox(height: 12),
                if (ids.isEmpty)
                  const Padding(padding: EdgeInsets.all(12), child: Text('Nenhuma barbearia cadastrada.'))
                else
                  Card(
                    child: Column(children: [
                      for (final b in ids)
                        Builder(builder: (context) {
                          final nome = cfg[b]!.nome;
                          final cnpj = cfg[b]!.cnpj;
                          final itens = (porBarb[b] ?? const <Map<String, dynamic>>[]).toList()
                            ..sort((x, y) => (toDate(x['confirmadoEm']) ?? _mes).compareTo(toDate(y['confirmadoEm']) ?? _mes));
                          final sit = situacao(b);
                          final cor = switch (sit) { 'Recebida' => verdeOk, 'A receber' => laranja, 'Não lançada' => vermelho, _ => textoSuave };
                          final aberto = _abertas.contains(b);
                          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                            ListTile(
                              onTap: () => setState(() => aberto ? _abertas.remove(b) : _abertas.add(b)),
                              leading: Icon(sit == 'Recebida' ? Icons.check_circle : (sit == 'Sem aluguel' ? Icons.remove_circle_outline : Icons.schedule), color: cor),
                              title: Text('$nome — comissão ${brl(comissao(b))}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('${itens.length} aluguel(éis) • ${brl(alugado(b))} alugado • CNPJ: ${cnpj.isEmpty ? 'não informado' : cnpj} • $sit',
                                  style: TextStyle(color: sit == 'Não lançada' ? vermelho : null)),
                              trailing: Icon(aberto ? Icons.expand_less : Icons.expand_more),
                            ),
                            if (aberto)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                              if (itens.isEmpty) Text('Nenhum aluguel confirmado em ${nomeMes(_mes)}.', style: TextStyle(color: textoSuave)),
                              for (final a in itens)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.chair_outlined),
                                  title: Text('${str(a['locatarioNome']).isEmpty ? 'Barbeiro' : a['locatarioNome']} — ${str(a['cadeiraNome'])}'),
                                  subtitle: Text('${tiposAluguel[a['tipo']] ?? str(a['tipo'])}: ${_descricaoSegura(a)} • confirmado em ${toDate(a['confirmadoEm']) == null ? '—' : fmtData(toDate(a['confirmadoEm'])!)}'),
                                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                                    Text(brl(toDouble(a['valor'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                                    Text('comissão ${brl(taxaDe(a))}', style: TextStyle(color: textoSuave, fontSize: 12)),
                                  ]),
                                ),
                              if (comissao(b) > 0)
                                Wrap(spacing: 8, children: [
                                  if (!lanc.containsKey(_chave(b)))
                                    OutlinedButton.icon(
                                      onPressed: () => _lancarAReceber(b, nome, comissao(b)),
                                      icon: const Icon(Icons.playlist_add, size: 18),
                                      label: const Text('Lançar a receber'),
                                    ),
                                  if (sit != 'Recebida')
                                    FilledButton.tonal(
                                      onPressed: () async {
                                        if (!await confirmar(context, 'Marcar a comissão de $nome (${brl(comissao(b))}) de ${nomeMes(_mes)} como recebida?', ok: 'Recebida')) return;
                                        await cobrancasRef.doc('${b}_${chaveMes(_mes)}').set({
                                          'barbeariaId': b,
                                          'mes': chaveMes(_mes),
                                          'valor': comissao(b),
                                          'pago': true,
                                          'pagoEm': FieldValue.serverTimestamp(),
                                        });
                                        await lancarFinanceiroAdmin(
                                          tipo: 'receber',
                                          descricao: 'Comissão aluguel de cadeiras — $nome — ${nomeMes(_mes)}',
                                          categoria: 'Comissão aluguel de cadeira',
                                          valor: comissao(b),
                                          vencimento: DateTime(_mes.year, _mes.month + 1, 10),
                                          pago: true,
                                          barbeariaId: b,
                                          barbeariaNome: nome,
                                          origem: 'aluguel',
                                          chave: _chave(b),
                                        );
                                      },
                                      child: const Text('Marcar recebida'),
                                    ),
                                ]),
                                ]),
                              ),
                            const Divider(height: 1),
                          ]);
                        }),
                    ]),
                  ),
              ]);
            },
          ),
        ),
      );
}

// ---------------------------------------------------------------- financeiro do administrador

class _FinanceiroAdmin extends StatefulWidget {
  const _FinanceiroAdmin();
  @override
  State<_FinanceiroAdmin> createState() => _FinanceiroAdminState();
}

class _FinanceiroAdminState extends State<_FinanceiroAdmin> {
  DateTime _mes = DateTime(DateTime.now().year, DateTime.now().month);
  String _filtro = 'todos'; // todos | receber | pagar | aberto

  Future<void> _editar({Doc? doc, String tipo = 'receber'}) async {
    final m = doc?.data() ?? {};
    tipo = str(m['tipo']).isEmpty ? tipo : str(m['tipo']);
    final desc = TextEditingController(text: str(m['descricao']));
    final valor = TextEditingController(text: m['valor'] == null ? '' : fmtNum(toDouble(m['valor'])));
    var venc = toDate(m['vencimento']) ?? DateTime.now();
    final cats = tipo == 'receber' ? categoriasReceber : categoriasPagar;
    var cat = cats.contains(str(m['categoria'])) ? str(m['categoria']) : cats.first;
    var pago = m['status'] == 'pago';
    var repetir = 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(doc != null ? 'Editar lançamento' : (tipo == 'receber' ? 'Nova conta a receber' : 'Nova conta a pagar')),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: desc, decoration: rotulo('Descrição')),
              espaco,
              DropdownButtonFormField<String>(
                initialValue: cat,
                decoration: rotulo('Categoria'),
                items: [for (final k in cats) DropdownMenuItem(value: k, child: Text(k))],
                onChanged: (v) => set(() => cat = v ?? cat),
              ),
              espaco,
              TextField(controller: valor, keyboardType: tecladoValor, decoration: rotulo('Valor', prefixo: r'R$ ')),
              espaco,
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text('Vencimento: ${fmtData(venc)}'),
                onTap: () async {
                  final d = await showDatePicker(context: c, initialDate: venc, firstDate: DateTime(2024), lastDate: DateTime(2035));
                  if (d != null) set(() => venc = d);
                },
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: pago, onChanged: (v) => set(() => pago = v), title: Text(tipo == 'receber' ? 'Já recebido' : 'Já pago')),
              if (doc == null)
                Row(children: [
                  const Text('Repetir por'),
                  const SizedBox(width: 10),
                  DropdownButton<int>(
                    value: repetir,
                    items: [for (final n in const [1, 2, 3, 6, 12]) DropdownMenuItem(value: n, child: Text(n == 1 ? 'só este mês' : '$n meses'))],
                    onChanged: (v) => set(() => repetir = v ?? 1),
                  ),
                ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final v = parseNum(valor.text);
    if (desc.text.trim().isEmpty || v <= 0) {
      if (mounted) aviso(context, 'Preencha a descrição e um valor maior que zero.');
      return;
    }
    try {
      if (doc != null) {
        await doc.reference.update({
          'descricao': desc.text.trim(),
          'categoria': cat,
          'valor': v,
          'vencimento': Timestamp.fromDate(venc),
          'status': pago ? 'pago' : 'aberto',
          'pagoEm': pago ? (m['pagoEm'] ?? FieldValue.serverTimestamp()) : null,
        });
      } else {
        for (var i = 0; i < repetir; i++) {
          await lancarFinanceiroAdmin(
            tipo: tipo,
            descricao: repetir > 1 ? '${desc.text.trim()} (${i + 1}/$repetir)' : desc.text.trim(),
            categoria: cat,
            valor: v,
            vencimento: DateTime(venc.year, venc.month + i, venc.day),
            pago: pago && i == 0,
          );
        }
      }
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível salvar: $e');
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: finAdminRef.snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final agora = DateTime.now();
          final todos = s.data!.docs.toList();
          bool noMes(DateTime? d) => d != null && d.year == _mes.year && d.month == _mes.month;
          double soma(Iterable<Doc> l) => l.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
          final recebidoMes = soma(todos.where((d) => d.data()['tipo'] == 'receber' && d.data()['status'] == 'pago' && noMes(toDate(d.data()['pagoEm']) ?? toDate(d.data()['vencimento']))));
          final pagoMes = soma(todos.where((d) => d.data()['tipo'] == 'pagar' && d.data()['status'] == 'pago' && noMes(toDate(d.data()['pagoEm']) ?? toDate(d.data()['vencimento']))));
          final aReceber = todos.where((d) => d.data()['tipo'] == 'receber' && d.data()['status'] != 'pago').toList();
          final aPagar = todos.where((d) => d.data()['tipo'] == 'pagar' && d.data()['status'] != 'pago').toList();
          final vencidas = [...aReceber, ...aPagar].where((d) => toDate(d.data()['vencimento'])?.isBefore(DateTime(agora.year, agora.month, agora.day)) ?? false).length;
          final assinaturasMes = soma(todos.where((d) =>
              d.data()['tipo'] == 'receber' && str(d.data()['categoria']).startsWith('Assinatura') && d.data()['status'] == 'pago' && noMes(toDate(d.data()['pagoEm']) ?? toDate(d.data()['vencimento']))));
          final lista = todos.where((d) {
            final m = d.data();
            final v = toDate(m['vencimento']);
            // do mês: vence no mês, foi pago/recebido no mês (mesma regra dos totais) ou está atrasado
            final doMes = noMes(v) ||
                (m['status'] == 'pago' && noMes(toDate(m['pagoEm']))) ||
                (m['status'] != 'pago' && (v?.isBefore(DateTime(_mes.year, _mes.month)) ?? false));
            if (!doMes) return false;
            return switch (_filtro) {
              'receber' => m['tipo'] == 'receber',
              'pagar' => m['tipo'] == 'pagar',
              'aberto' => m['status'] != 'pago',
              _ => true,
            };
          }).toList()
            ..sort((a, b) => (toDate(a.data()['vencimento']) ?? agora).compareTo(toDate(b.data()['vencimento']) ?? agora));
          return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            Row(children: [
              IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month - 1)), icon: const Icon(Icons.chevron_left)),
              Text(nomeMes(_mes), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
              IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month + 1)), icon: const Icon(Icons.chevron_right)),
              const Spacer(),
              FilledButton.icon(onPressed: () => _editar(tipo: 'receber'), icon: const Icon(Icons.add), label: const Text('Conta a receber')),
              const SizedBox(width: 8),
              OutlinedButton.icon(onPressed: () => _editar(tipo: 'pagar'), icon: const Icon(Icons.remove), label: const Text('Conta a pagar')),
            ]),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _Kpi('Recebido no mês', brl(recebidoMes), Icons.call_received, cor: verdeOk, rodape: '${brl(assinaturasMes)} de assinaturas'),
              _Kpi('Pago no mês', brl(pagoMes), Icons.call_made, cor: vermelho),
              _Kpi('Saldo do mês', brl(recebidoMes - pagoMes), Icons.account_balance, cor: recebidoMes - pagoMes < 0 ? vermelho : verdeOk),
              _Kpi('A receber (em aberto)', brl(soma(aReceber)), Icons.schedule, rodape: '${aReceber.length} conta(s)'),
              _Kpi('A pagar (em aberto)', brl(soma(aPagar)), Icons.schedule_send, rodape: '$vencidas vencida(s) no total'),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final f in const [('todos', 'Todos'), ('receber', 'A receber'), ('pagar', 'A pagar'), ('aberto', 'Em aberto')])
                ChoiceChip(label: Text(f.$2), selected: _filtro == f.$1, onSelected: (_) => setState(() => _filtro = f.$1)),
            ]),
            const SizedBox(height: 8),
            if (lista.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('Nenhum lançamento neste mês.'))
            else
              Card(
                child: Column(children: [
                  for (final d in lista)
                    Builder(builder: (context) {
                      final m = d.data();
                      final receber = m['tipo'] == 'receber';
                      final pago = m['status'] == 'pago';
                      final venc = toDate(m['vencimento']);
                      final atrasado = !pago && (venc?.isBefore(DateTime(agora.year, agora.month, agora.day)) ?? false);
                      return ListTile(
                        leading: Icon(receber ? Icons.arrow_downward : Icons.arrow_upward, color: receber ? verdeOk : vermelho),
                        title: Text(str(m['descricao']), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${str(m['categoria'])} • vence ${venc == null ? '—' : fmtData(venc)}'
                            '${pago ? ' • ${receber ? 'recebido' : 'pago'}${toDate(m['pagoEm']) != null ? ' em ${fmtData(toDate(m['pagoEm'])!)}' : ''}' : (atrasado ? ' • VENCIDO' : '')}',
                            style: TextStyle(color: atrasado ? vermelho : null)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(brl(toDouble(m['valor'])), style: TextStyle(fontWeight: FontWeight.w800, color: receber ? verdeOk : vermelho)),
                          const SizedBox(width: 8),
                          if (!pago)
                            TextButton(
                              onPressed: () => d.reference.update({'status': 'pago', 'pagoEm': FieldValue.serverTimestamp()}),
                              child: Text(receber ? 'Recebi' : 'Paguei'),
                            )
                          else
                            TextButton(onPressed: () => d.reference.update({'status': 'aberto', 'pagoEm': null}), child: const Text('Desfazer')),
                          IconButton(tooltip: 'Editar', onPressed: () => _editar(doc: d), icon: const Icon(Icons.edit_outlined, size: 20)),
                          IconButton(
                            tooltip: 'Excluir',
                            onPressed: () async {
                              if (await confirmar(context, 'Excluir "${str(m['descricao'])}"?', ok: 'Excluir')) await d.reference.delete();
                            },
                            icon: const Icon(Icons.delete_outline, size: 20),
                          ),
                        ]),
                      );
                    }),
                ]),
              ),
            const SizedBox(height: 10),
            Text('Dica: o "Registrar pagamento por Pix" da aba Barbearias e o "Marcar recebida" dos aluguéis já lançam aqui sozinhos.',
                style: TextStyle(color: textoSuave, fontSize: 12)),
          ]);
        },
      );
}

String _descricaoSegura(Map<String, dynamic> a) {
  try {
    return descricaoItens(a);
  } catch (_) {
    return '';
  }
}
