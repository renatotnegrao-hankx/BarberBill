import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

import '../admin/servicos_page.dart' show resumoPacote;
import '../auth/login_page.dart';
import '../chat/chat_pages.dart';
import '../core/agenda_service.dart';
import '../core/config.dart';
import '../core/seletor_horario.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Marca a barbearia como favorita (ou tira dos favoritos) e avisa a barbearia
/// (ela passa a ver o cliente em "Clientes").
Future<void> favoritar(String bid, Map<String, dynamic> dados, bool sim) async {
  final u = auth.currentUser!;
  final batch = db.batch();
  batch.update(usersRef.doc(u.uid), {
    'favoritas': sim ? FieldValue.arrayUnion([bid]) : FieldValue.arrayRemove([bid]),
  });
  final ref = db.collection('barbearias').doc(bid).collection('clientes').doc(u.uid);
  if (sim) {
    batch.set(ref, {
      'nome': str(dados['nome']),
      'telefone': str(dados['telefone']),
      'email': u.email,
      'desde': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  } else {
    batch.delete(ref);
  }
  await batch.commit();
}

/// Porta de entrada do app BarberBill (cliente, grátis):
/// logo esmaecendo → login → minhas barbearias favoritas → barbearia escolhida.
class ClienteGate extends StatefulWidget {
  const ClienteGate({super.key});
  @override
  State<ClienteGate> createState() => _ClienteGateState();
}

class _ClienteGateState extends State<ClienteGate> {
  bool _abertura = true;
  String? _aberta;
  String? _uidAberta;

  void _voltarParaLista() {
    setState(() => _aberta = null);
    barbeariaAtual.value = '';
    temaAtual.value = 'azul';
  }

  @override
  Widget build(BuildContext context) {
    if (_abertura) return AberturaLogo(aoTerminar: () => setState(() => _abertura = false));
    return StreamBuilder<User?>(
      stream: auth.authStateChanges(),
      builder: (context, s) {
        if (s.connectionState == ConnectionState.waiting) return const Carregando();
        final user = s.data;
        if (user == null) return const LoginPage(pro: false);
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: usersRef.doc(user.uid).snapshots(),
          builder: (context, us) {
            final sair = TextButton.icon(onPressed: () => auth.signOut(), icon: const Icon(Icons.logout), label: const Text('Sair'));
            if (us.hasError) return Carregando(texto: 'Erro ao abrir sua conta.', acao: sair);
            if (!us.hasData || !us.data!.exists) return Carregando(texto: 'Preparando sua conta...', acao: sair);
            final dados = us.data!.data()!;
            final bid = _uidAberta == user.uid ? _aberta : null;
            if (bid == null) {
              return MinhasBarbeariasPage(
                dados: dados,
                aoAbrir: (id) => setState(() {
                  _aberta = id;
                  _uidAberta = user.uid;
                }),
              );
            }
            return BarbeariaScope(
              id: bid,
              builder: (context, cfg) {
                if (!cfg.existe) return Carregando(texto: 'Carregando a barbearia...', acao: sair);
                return ClienteShell(key: ValueKey(bid), uid: user.uid, dados: dados, aoVoltar: _voltarParaLista);
              },
            );
          },
        );
      },
    );
  }
}

/// Abertura: logo do app aparecendo e esmaecendo.
class AberturaLogo extends StatefulWidget {
  final VoidCallback aoTerminar;
  const AberturaLogo({super.key, required this.aoTerminar});
  @override
  State<AberturaLogo> createState() => _AberturaLogoState();
}

class _AberturaLogoState extends State<AberturaLogo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  late final Animation<double> _opacidade = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOut)), weight: 35),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 30),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeIn)), weight: 35),
  ]).animate(_c);
  late final Animation<double> _escala = Tween(begin: .85, end: 1.0).animate(CurvedAnimation(parent: _c, curve: const Interval(0, .5, curve: Curves.easeOut)));

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((st) {
      if (st == AnimationStatus.completed) widget.aoTerminar();
    });
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(gradient: LinearGradient(colors: [azulMarinho, azulMedio], begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        child: FadeTransition(
          opacity: _opacidade,
          child: ScaleTransition(
            scale: _escala,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              ClipOval(child: Image.asset('assets/logo.png', width: 190, height: 190, fit: BoxFit.cover)),
              const SizedBox(height: 16),
              const Text('BarberBill', style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Minhas barbearias: favoritas no topo e busca/filtro para encontrar outras.
class MinhasBarbeariasPage extends StatefulWidget {
  final Map<String, dynamic> dados;
  final ValueChanged<String> aoAbrir;
  const MinhasBarbeariasPage({super.key, required this.dados, required this.aoAbrir});
  @override
  State<MinhasBarbeariasPage> createState() => _MinhasBarbeariasPageState();
}

class _MinhasBarbeariasPageState extends State<MinhasBarbeariasPage> {
  String _busca = '';
  bool _abertasHoje = false;

  Widget _logo(AppConfig b) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 54,
          height: 54,
          child: b.logo != null
              ? Image.memory(b.logo!, fit: BoxFit.cover)
              : Container(
                  color: corDoNome(b.nome),
                  alignment: Alignment.center,
                  child: Text(b.nome.split(' ').where((x) => x.isNotEmpty).take(2).map((x) => x[0].toUpperCase()).join(),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
                ),
        ),
      );

  Widget _item(AppConfig b, bool fav) => Card(
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          leading: _logo(b),
          title: Text(b.nome, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text([b.endereco, if (b.telefone.isNotEmpty) b.telefone].where((x) => x.isNotEmpty).join('\n')),
          trailing: IconButton(
            tooltip: fav ? 'Tirar dos favoritos' : 'Favoritar',
            icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? const Color(0xFFF2B01E) : null),
            onPressed: () => favoritar(b.id, widget.dados, !fav),
          ),
          onTap: () => widget.aoAbrir(b.id),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final favoritas = ((widget.dados['favoritas'] as List?) ?? const []).map((e) => str(e)).toSet();
    final nome = str(widget.dados['nome']).split(' ').first;
    return Scaffold(
      appBar: AppBar(
        leading: Padding(
          padding: const EdgeInsets.all(9),
          child: ClipOval(child: Image.asset('assets/logo.png', width: 38, height: 38, fit: BoxFit.cover)),
        ),
        title: const Text('Minhas barbearias'),
        actions: [IconButton(tooltip: 'Sair', onPressed: () => auth.signOut(), icon: const Icon(Icons.logout))],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('barbearias').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final todas = s.data!.docs.where((d) => d.data()['demo'] != true).map((d) => AppConfig.fromMap(d.id, d.data())).where((b) => b.ativa).toList()
            ..sort((a, b) => a.nome.compareTo(b.nome));
          final favs = todas.where((b) => favoritas.contains(b.id)).toList();
          final hoje = DateTime.now().weekday;
          final outras = todas
              .where((b) => !favoritas.contains(b.id))
              .where((b) => _busca.isEmpty || '${b.nome} ${b.endereco}'.toLowerCase().contains(_busca))
              .where((b) => !_abertasHoje || b.dias.contains(hoje))
              .toList();
          return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Olá${nome.isEmpty ? '' : ', $nome'}!', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Toque numa barbearia para agendar. A estrela guarda nas suas favoritas.', style: TextStyle(color: Color(0xFF6B7684))),
            ),
            const Secao('Favoritas'),
            if (favs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Você ainda não tem favoritas. Encontre sua barbearia abaixo e toque na estrela.'),
              ),
            for (final b in favs) _item(b, true),
            const Secao('Encontrar outras barbearias'),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Filtrar por nome, bairro ou cidade'),
                onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(spacing: 8, children: [
                FilterChip(label: const Text('Abertas hoje'), selected: _abertasHoje, onSelected: (v) => setState(() => _abertasHoje = v)),
              ]),
            ),
            if (outras.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nenhuma barbearia encontrada com esse filtro.')),
            for (final b in outras) _item(b, false),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('O app do cliente é grátis. Sua barbearia não aparece? Peça para ela usar o BarberBill Pro.',
                  style: TextStyle(color: Color(0xFF6B7684), fontSize: 13)),
            ),
          ]);
        },
      ),
    );
  }
}

class ClienteShell extends StatefulWidget {
  final String uid;
  final Map<String, dynamic> dados;
  final VoidCallback aoVoltar;
  const ClienteShell({super.key, required this.uid, required this.dados, required this.aoVoltar});
  @override
  State<ClienteShell> createState() => _ClienteShellState();
}

class _ClienteShellState extends State<ClienteShell> {
  int _aba = 0;

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final nome = str(widget.dados['nome']);
    final paginas = <Widget>[
      _Inicio(irPara: (i) => setState(() => _aba = i), uid: widget.uid, nome: nome),
      _Agendar(uid: widget.uid, dados: widget.dados, aoConcluir: () => setState(() => _aba = 2)),
      _MeusHorarios(uid: widget.uid),
      ChatPage(clienteUid: widget.uid, titulo: cfg.nome, souAdmin: false, clienteNome: nome, comAppBar: false),
      _Perfil(uid: widget.uid, dados: widget.dados, aoVoltar: widget.aoVoltar),
    ];
    const titulos = ['', 'Agendar horário', 'Meus horários', 'Fale com a barbearia', 'Perfil'];
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: 'Minhas barbearias', icon: const Icon(Icons.arrow_back), onPressed: widget.aoVoltar),
        title: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(8), child: const LogoBarbearia(tamanho: 32)),
          const SizedBox(width: 10),
          Expanded(child: Text(_aba == 0 ? cfg.nome : titulos[_aba], overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          Builder(builder: (context) {
            final fav = ((widget.dados['favoritas'] as List?) ?? const []).contains(cfg.id);
            return IconButton(
              tooltip: fav ? 'Tirar dos favoritos' : 'Favoritar',
              icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? const Color(0xFFF2B01E) : Colors.white),
              onPressed: () => favoritar(cfg.id, widget.dados, !fav),
            );
          }),
        ],
      ),
      body: paginas[_aba],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _aba,
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFE8F1FC),
        onDestinationSelected: (i) => setState(() => _aba = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Início'),
          NavigationDestination(icon: Icon(Icons.calendar_month), label: 'Agendar'),
          NavigationDestination(icon: Icon(Icons.event_note), label: 'Horários'),
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Perfil'),
        ],
      ),
    );
  }
}

class _Inicio extends StatelessWidget {
  final ValueChanged<int> irPara;
  final String uid;
  final String nome;
  const _Inicio({required this.irPara, required this.uid, required this.nome});

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      const CapaPerfil(),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton.icon(onPressed: () => irPara(1), icon: const Icon(Icons.calendar_month), label: const Text('Agendar horário')),
        ]),
      ),
      const Secao('Pacotes'),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('pacotes').snapshots(),
        builder: (c, s) {
          final docs = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false).toList();
          if (docs.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('Nenhum pacote no momento.'));
          return Column(children: [
            for (final d in docs)
              ListTile(
                title: Text(str(d.data()['nome']), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(resumoPacote(d.data())),
                isThreeLine: true,
                trailing: Text(brl(toDouble(d.data()['preco'])), style: const TextStyle(fontWeight: FontWeight.w800)),
                onTap: () async {
                  if (!await confirmar(context, 'Enviar à barbearia seu interesse no pacote "${d.data()['nome']}"?', ok: 'Enviar')) return;
                  await enviarMensagem(
                    clienteUid: uid,
                    clienteNome: nome,
                    souAdmin: false,
                    texto: 'Olá! Tenho interesse no pacote "${d.data()['nome']}" (${brl(toDouble(d.data()['preco']))}).',
                  );
                  if (context.mounted) aviso(context, 'Pedido enviado no chat.');
                },
              ),
          ]);
        },
      ),
      const Secao('Serviços e preços'),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('servicos').orderBy('nome').snapshots(),
        builder: (c, s) => Column(children: [
          for (final d in (s.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false))
            ListTile(
              title: Text(str(d.data()['nome'])),
              subtitle: Text('${toInt(d.data()['duracaoMin'])} min'),
              trailing: Text(brl(toDouble(d.data()['preco'])), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ]),
      ),
    ]);
  }
}

class _Agendar extends StatefulWidget {
  final String uid;
  final Map<String, dynamic> dados;
  final VoidCallback aoConcluir;
  const _Agendar({required this.uid, required this.dados, required this.aoConcluir});
  @override
  State<_Agendar> createState() => _AgendarState();
}

class _AgendarState extends State<_Agendar> {
  Doc? _servico;
  Doc? _prof;
  DateTime _dia = inicioDia(DateTime.now());
  DateTime? _hora;
  bool _salvando = false;

  late final Future<List<List<Doc>>> _dados = Future.wait([
    col('servicos').orderBy('nome').get().then((s) => s.docs.where((d) => d.data()['ativo'] != false).toList()),
    col('profissionais').orderBy('nome').get().then((s) => s.docs.where((d) => d.data()['ativo'] != false).toList()),
  ]);

  Future<void> _confirmar() async {
    if (_servico == null || _prof == null || _hora == null) return;
    final ok = await confirmar(
      context,
      '${_servico!.data()['nome']} com ${_prof!.data()['nome']}\n${fmtData(_hora!)} às ${fmtHora(_hora!)}\nValor: ${brl(toDouble(_servico!.data()['preco']))}',
    );
    if (!ok) return;
    setState(() => _salvando = true);
    try {
      await AgendaService.criar(
        clienteUid: widget.uid,
        clienteNome: str(widget.dados['nome']),
        clienteTelefone: str(widget.dados['telefone']),
        servico: _servico!.data(),
        servicoId: _servico!.id,
        profissional: _prof!.data(),
        profissionalId: _prof!.id,
        inicio: _hora!,
      );
      try {
        await favoritar(barbeariaId, widget.dados, true);
      } catch (_) {}
      if (!mounted) return;
      aviso(context, 'Horário agendado!');
      setState(() => _hora = null);
      widget.aoConcluir();
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível agendar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<List<Doc>>>(
      future: _dados,
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final servicos = s.data![0], profs = s.data![1];
        if (servicos.isEmpty || profs.isEmpty) return const Vazio('Agendamento ainda não disponível nesta barbearia.');
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Text('1. Serviço', style: TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final sv in servicos)
              ChoiceChip(
                label: Text('${sv.data()['nome']} · ${brl(toDouble(sv.data()['preco']))}'),
                labelStyle: TextStyle(color: _servico?.id == sv.id ? Colors.white : null),
                selectedColor: azulMarinho,
                checkmarkColor: Colors.white,
                selected: _servico?.id == sv.id,
                onSelected: (_) => setState(() {
                  _servico = sv;
                  _hora = null;
                }),
              ),
          ]),
          const SizedBox(height: 14),
          const Text('2. Barbeiro', style: TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final p in profs)
              ChoiceChip(
                avatar: AvatarProf(p.data(), raio: 12),
                label: Text(str(p.data()['nome'])),
                labelStyle: TextStyle(color: _prof?.id == p.id ? Colors.white : null),
                selectedColor: azulMarinho,
                checkmarkColor: Colors.white,
                selected: _prof?.id == p.id,
                onSelected: (_) => setState(() {
                  _prof = p;
                  _hora = null;
                }),
              ),
          ]),
          const SizedBox(height: 14),
          const Text('3. Dia', style: TextStyle(fontWeight: FontWeight.w700)),
          TableCalendar(
            locale: 'pt_BR',
            firstDay: inicioDia(DateTime.now()),
            lastDay: DateTime.now().add(const Duration(days: 60)),
            focusedDay: _dia,
            calendarFormat: CalendarFormat.twoWeeks,
            availableCalendarFormats: const {CalendarFormat.twoWeeks: '2 semanas'},
            startingDayOfWeek: StartingDayOfWeek.sunday,
            selectedDayPredicate: (d) => mesmoDia(d, _dia),
            onDaySelected: (sel, foc) => setState(() {
              _dia = inicioDia(sel);
              _hora = null;
            }),
            headerStyle: const HeaderStyle(titleCentered: true, formatButtonVisible: false),
            calendarStyle: CalendarStyle(
              selectedDecoration: BoxDecoration(color: azulMarinho, shape: BoxShape.circle),
              todayDecoration: BoxDecoration(color: Color(0xFF9DB6D6), shape: BoxShape.circle),
            ),
          ),
          const SizedBox(height: 10),
          const Text('4. Horário livre', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (_servico == null || _prof == null)
            const Text('Escolha serviço e barbeiro para ver os horários.', style: TextStyle(color: Color(0xFF6B7684)))
          else
            SeletorHorario(
              profissionalId: _prof!.id,
              dia: _dia,
              duracaoMin: toInt(_servico!.data()['duracaoMin']) <= 0 ? 30 : toInt(_servico!.data()['duracaoMin']),
              selecionado: _hora,
              onSelect: (h) => setState(() => _hora = h),
            ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: (_hora == null || _salvando) ? null : _confirmar,
            child: Text(_hora == null ? 'Escolha um horário' : 'Agendar ${fmtData(_hora!)} às ${fmtHora(_hora!)}'),
          ),
        ]);
      },
    );
  }
}

class _MeusHorarios extends StatelessWidget {
  final String uid;
  const _MeusHorarios({required this.uid});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('agendamentos').where('clienteUid', isEqualTo: uid).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final agora = DateTime.now();
        final docs = s.data!.docs.toList()..sort((a, b) => toDate(a.data()['data'])!.compareTo(toDate(b.data()['data'])!));
        final proximos = docs.where((d) => d.data()['status'] == 'agendado' && toDate(d.data()['data'])!.isAfter(agora)).toList();
        final historico = docs.reversed.where((d) => !proximos.contains(d)).take(30).toList();
        if (docs.isEmpty) return const Vazio('Você ainda não tem horários. Toque em "Agendar".', icone: Icons.event);
        return ListView(children: [
          const Secao('Próximos'),
          if (proximos.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nenhum horário marcado.')),
          for (final d in proximos)
            LinhaBorda(
              cor: azulMarinho,
              titulo: '${fmtData(toDate(d.data()['data'])!)} às ${fmtHora(toDate(d.data()['data'])!)}',
              subtitulo: '${d.data()['servicoNome']} com ${d.data()['profissionalNome']}${d.data()['confirmado'] == true ? ' • confirmado' : ''}',
              trailing: TextButton(
                onPressed: () async {
                  if (await confirmar(context, 'Cancelar este horário?', ok: 'Cancelar horário')) await AgendaService.cancelar(d.id);
                },
                child: const Text('Cancelar', style: TextStyle(color: vermelho)),
              ),
            ),
          const Secao('Histórico'),
          for (final d in historico)
            ListTile(
              dense: true,
              title: Text('${fmtData(toDate(d.data()['data'])!)} • ${d.data()['servicoNome']}'),
              subtitle: Text(switch (str(d.data()['status'])) {
                'concluido' => 'Concluído',
                'cancelado' => 'Cancelado',
                _ => 'Pendente',
              }),
            ),
        ]);
      },
    );
  }
}

class _Perfil extends StatelessWidget {
  final String uid;
  final Map<String, dynamic> dados;
  final VoidCallback aoVoltar;
  const _Perfil({required this.uid, required this.dados, required this.aoVoltar});

  @override
  Widget build(BuildContext context) {
    final nome = TextEditingController(text: str(dados['nome']));
    final tel = TextEditingController(text: str(dados['telefone']));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(str(dados['email']), style: const TextStyle(color: Color(0xFF6B7684))),
      espaco,
      TextField(controller: nome, textCapitalization: TextCapitalization.words, decoration: rotulo('Nome')),
      espaco,
      TextField(controller: tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone / WhatsApp', ajuda: 'Usado para os lembretes do seu horário')),
      espaco,
      FilledButton(
        onPressed: () async {
          await usersRef.doc(uid).update({'nome': nome.text.trim(), 'telefone': tel.text.trim()});
          // Atualiza o cadastro nas barbearias favoritas
          for (final bid in ((dados['favoritas'] as List?) ?? const []).map((e) => str(e))) {
            try {
              await db.collection('barbearias').doc(bid).collection('clientes').doc(uid).set(
                {'nome': nome.text.trim(), 'telefone': tel.text.trim()},
                SetOptions(merge: true),
              );
            } catch (_) {}
          }
          if (context.mounted) aviso(context, 'Dados salvos.');
        },
        child: const Text('Salvar'),
      ),
      const SizedBox(height: 24),
      OutlinedButton.icon(
        onPressed: aoVoltar,
        icon: const Icon(Icons.storefront),
        label: const Text('Minhas barbearias'),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: () => auth.signOut(),
        icon: const Icon(Icons.logout, color: vermelho),
        label: const Text('Sair', style: TextStyle(color: vermelho)),
      ),
      const SizedBox(height: 16),
      const Text('O app BarberBill é grátis para clientes.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B7684))),
    ]);
  }
}
