import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/abas.dart';
import '../core/conta.dart';
import '../core/pendentes.dart';
import '../core/config.dart';
import '../core/perfil.dart' show ItemTema;
import '../core/util.dart';
import '../core/widgets.dart';
import '../aluguel/aluguel.dart';
import 'agenda_pro.dart';
import 'bloqueio_page.dart';
import 'pro_app.dart' show barraAzul, abrirTelaAzul;

/// Convite pendente: o dono cadastrou este e-mail na equipe. O barbeiro aceita e entra no perfil "barbeiro".
class ConviteBarbeiroPage extends StatefulWidget {
  final Map<String, dynamic> convite;
  final VoidCallback onRecusar;
  const ConviteBarbeiroPage({super.key, required this.convite, required this.onRecusar});
  @override
  State<ConviteBarbeiroPage> createState() => _ConviteBarbeiroPageState();
}

class _ConviteBarbeiroPageState extends State<ConviteBarbeiroPage> {
  bool _ocupado = false;

  Future<void> _aceitar() async {
    setState(() => _ocupado = true);
    try {
      await usersRef.doc(auth.currentUser!.uid).update({
        'role': 'barbeiro',
        'barbeariaId': str(widget.convite['barbeariaId']),
        'profissionalId': str(widget.convite['profissionalId']),
      });
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível entrar na equipe: $e');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.convite;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradEscuro, begin: Alignment.topCenter, end: Alignment.bottomCenter),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Icon(Icons.content_cut, color: Colors.white, size: 56),
                  const SizedBox(height: 14),
                  Text('Convite da ${str(c['barbeariaNome'])}', textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text('Você foi cadastrado como barbeiro (${str(c['nome'])}). '
                      'No app você vai ver a sua agenda, marcar e bloquear horários e acompanhar as suas comissões.',
                      textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFC6D3E4))),
                  const SizedBox(height: 22),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFFF2B33D), foregroundColor: const Color(0xFF0A1A31)),
                    onPressed: _ocupado ? null : _aceitar,
                    child: _ocupado
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Entrar na equipe'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(backgroundColor: superficie),
                    onPressed: widget.onRecusar,
                    child: const Text('Não, quero cadastrar minha própria barbearia'),
                  ),
                  TextButton(
                    onPressed: () => auth.signOut(),
                    child: const Text('Sair', style: TextStyle(color: Colors.white)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// App Pro no perfil "barbeiro": só a agenda dele, as comissões dele e o perfil.
class BarbeiroShell extends StatefulWidget {
  final bool voltar; // aberto a partir da área do barbeiro (várias barbearias)
  const BarbeiroShell({super.key, this.voltar = false});
  @override
  State<BarbeiroShell> createState() => _BarbeiroShellState();
}

class _BarbeiroShellState extends State<BarbeiroShell> {
  int _aba = 0;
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
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final paginas = [
      Scaffold(
        appBar: barraAzul(context, 'Minha agenda', acoes: [
          IconButton(
            tooltip: 'Bloquear agenda',
            icon: const Icon(Icons.block),
            onPressed: () => abrirTelaAzul(context, 'Bloquear minha agenda', BloqueioAgendaPage(profissionalId: meuProfissionalId)),
          ),
        ]),
        body: Column(children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .45),
            child: SingleChildScrollView(
              child: PendentesAceite(fontes: [FontePendentes(barbeariaId: barbeariaId, profissionalId: meuProfissionalId)], por: 'barbeiro'),
            ),
          ),
          const _ProximoClienteBarbeiro(),
          Expanded(child: AgendaProPage(profissionalId: meuProfissionalId, fixo: true)),
        ]),
      ),
      Scaffold(appBar: barraAzul(context, 'Minhas comissões'), body: const MinhasComissoesPage()),
      const LocatarioHomePage(),
      Scaffold(appBar: barraAzul(context, 'Perfil'), body: const _PerfilBarbeiro()),
    ];
    return _pilhas.comVoltar(aba: _aba, irParaPrimeira: () => setState(() => _aba = 0), child: Scaffold(
      body: Column(children: [
        if (widget.voltar)
          Material(
            color: superficie2,
            child: SafeArea(
              bottom: false,
              child: InkWell(
                onTap: () => Navigator.maybePop(context),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
                  child: Row(children: [
                    const Icon(Icons.arrow_back),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Todas as barbearias  ·  ${cfg.nome}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  ]),
                ),
              ),
            ),
          ),
        if (!cfg.ativa)
          Material(
            color: vermelho,
            child: const SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('A assinatura da barbearia venceu: agenda só para consulta. Avise o dono.',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: !cfg.ativa || widget.voltar,
            child: IndexedStack(index: _aba, children: [for (var i = 0; i < paginas.length; i++) _pilhas.aba(i, paginas[i])]),
          ),
        ),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _aba,
        onDestinationSelected: _ir,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Agenda'),
          NavigationDestination(icon: Icon(Icons.payments_outlined), selectedIcon: Icon(Icons.payments), label: 'Comissões'),
          NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront), label: 'Espaços'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Perfil'),
        ],
      ),
    ));
  }
}

/// Comissões do próprio barbeiro: a receber (ainda não fechadas) e já fechadas.
class MinhasComissoesPage extends StatelessWidget {
  const MinhasComissoesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('comissoes').where('profissionalId', isEqualTo: meuProfissionalId).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs.toList()
          ..sort((a, b) => (toDate(b.data()['data']) ?? DateTime(2000)).compareTo(toDate(a.data()['data']) ?? DateTime(2000)));
        final abertas = docs.where((d) => str(d.data()['fechamentoId']).isEmpty).toList();
        final aReceber = abertas.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        final ini = inicioMes(DateTime.now());
        final doMes = docs
            .where((d) => !(toDate(d.data()['data'])?.isBefore(ini) ?? true))
            .fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        if (docs.isEmpty) return const Vazio('Suas comissões aparecem aqui quando a barbearia fechar as O.S. dos seus atendimentos.', icone: Icons.payments);
        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Row(children: [
            Expanded(child: Indicador(titulo: 'A receber', valor: brl(aReceber), icone: Icons.savings_outlined, cor: verdeOk)),
            Expanded(child: Indicador(titulo: 'Neste mês', valor: brl(doMes), icone: Icons.calendar_today)),
          ]),
          const Secao('Atendimentos'),
          for (final d in docs.take(150))
            ListTile(
              dense: true,
              title: Text(str(d.data()['descricao'])),
              subtitle: Text('${fmtData(toDate(d.data()['data']) ?? DateTime.now())} • '
                  '${fmtNum(toDouble(d.data()['pct']))}% de ${brl(toDouble(d.data()['valorBase']))}'
                  '${str(d.data()['fechamentoId']).isEmpty ? '' : ' • fechada'}'),
              trailing: Text(brl(toDouble(d.data()['valor'])), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ]);
      },
    );
  }
}

class _PerfilBarbeiro extends StatelessWidget {
  const _PerfilBarbeiro();

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').doc(meuProfissionalId).snapshots(),
      builder: (c, s) {
        final p = s.data?.data() ?? {};
        return ListView(padding: const EdgeInsets.all(20), children: [
          Center(child: AvatarProf(p, raio: 48)),
          const SizedBox(height: 10),
          Text(str(p['nome']), textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          Text('Barbeiro na ${cfg.nome}', textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
          const SizedBox(height: 16),
          Card(
            child: Column(children: [
              ListTile(leading: const Icon(Icons.percent), title: const Text('Comissão'), trailing: Text('${fmtNum(toDouble(p['comissaoPct']))}%')),
              ListTile(leading: const Icon(Icons.email_outlined), title: const Text('E-mail de acesso'), subtitle: Text(str(auth.currentUser?.email))),
            ]),
          ),
          const SizedBox(height: 8),
          Text('Nome, foto, comissão e Pix são alterados pelo dono da barbearia.',
              textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12)),
          const SizedBox(height: 20),
          const ItemTema(),
          const ItensConta(),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: () => auth.signOut(), icon: const Icon(Icons.logout), label: const Text('Sair')),
          TextButton(
            onPressed: () async {
              if (!await confirmar(context, 'Sair da equipe da ${cfg.nome}? Você deixa de ver a agenda dela.')) return;
              await usersRef.doc(auth.currentUser!.uid).update({'role': 'cliente', 'barbeariaId': '', 'profissionalId': ''});
            },
            child: const Text('Sair da equipe', style: TextStyle(color: vermelho)),
          ),
        ]);
      },
    );
  }
}


/// Próximo cliente do próprio barbeiro, no topo da agenda dele.
class _ProximoClienteBarbeiro extends StatelessWidget {
  const _ProximoClienteBarbeiro();

  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    final hoje = inicioDia(agora);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('agendamentos')
          .where('profissionalId', isEqualTo: meuProfissionalId)
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(agora))
          .orderBy('data')
          .limit(10)
          .snapshots(),
      builder: (c, s) {
        final prox = primeiroOuNulo((s.data?.docs ?? <Doc>[])
            .where((d) => d.data()['status'] == 'agendado' && d.data()['tipo'] != 'bloqueio'));
        final quando = prox == null ? null : toDate(prox.data()['data'])!;
        final dia = quando == null
            ? ''
            : mesmoDia(quando, hoje)
                ? 'Hoje'
                : mesmoDia(quando, hoje.add(const Duration(days: 1)))
                    ? 'Amanhã'
                    : fmtData(quando);
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: superficie,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: dourado.withAlpha(120)),
          ),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: dourado, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.person, color: corSobreAcao),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Próximo cliente', style: TextStyle(color: textoSuave, fontSize: 13)),
                Text(prox == null ? 'Nenhum horário marcado' : str(prox.data()['clienteNome']),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                if (prox != null)
                  Text('$dia às ${fmtHora(quando!)} · ${str(prox.data()['servicoNome'])}',
                      style: TextStyle(color: douradoTexto, fontWeight: FontWeight.w600, fontSize: 13)),
              ]),
            ),
          ]),
        );
      },
    );
  }
}
