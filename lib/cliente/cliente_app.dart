import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

import '../auth/login_page.dart';
import '../chat/chat_pages.dart';
import '../core/conta.dart';
import '../core/agenda_service.dart';
import '../core/notificacoes.dart';
import 'lembretes.dart';
import '../core/pagamento_app.dart';
import '../core/pendentes.dart' show aguardandoResposta;
import '../core/config.dart';
import '../core/pacotes_service.dart';
import '../core/localizacao.dart';
import '../core/perfil.dart' show BotaoTema, BotaoTrocarPerfilDestaque, ItemTema, sairDaConta;
import '../core/seletor_horario.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'visual_cliente.dart';
import '../core/avaliacoes.dart';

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

/// Guarda o agendamento na lista "últimos agendamentos" do cliente (máx. 10),
/// usada na tela inicial para agendar de novo com um toque.
Future<void> registrarUltimo(String uid, Map<String, dynamic> dados, Map<String, dynamic> item) async {
  final atual = ((dados['ultimos'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  final nova = [item, ...atual].take(10).toList();
  await usersRef.doc(uid).update({'ultimos': nova});
}

/// Porta de entrada do app BarberBills (cliente, grátis):
/// logo esmaecendo → login → minhas barbearias favoritas → barbearia escolhida.
class ClienteGate extends StatefulWidget {
  final bool appUnico; // app único: a abertura e a escolha de perfil já aconteceram
  const ClienteGate({super.key, this.appUnico = false});
  @override
  State<ClienteGate> createState() => _ClienteGateState();
}

class _ClienteGateState extends State<ClienteGate> {
  late bool _abertura = !widget.appUnico;
  String? _aberta;
  String? _uidAberta;
  Map<String, dynamic>? _pre; // serviço/barbeiro já escolhidos ao "agendar de novo"

  void _voltarParaLista() {
    setState(() {
      _aberta = null;
      _pre = null;
    });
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
        if (user == null) return LoginPage(pro: false, podeTrocarPerfil: widget.appUnico);
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: usersRef.doc(user.uid).snapshots(),
          builder: (context, us) {
            final sair = TextButton.icon(onPressed: sairDaConta, icon: const Icon(Icons.logout), label: const Text('Sair'));
            if (us.hasError) return Carregando(texto: 'Erro ao abrir sua conta.', acao: sair);
            if (!us.hasData || !us.data!.exists) return Carregando(texto: 'Preparando sua conta...', acao: sair);
            final dados = us.data!.data()!;
            final bid = _uidAberta == user.uid ? _aberta : null;
            if (bid == null) {
              return MinhasBarbeariasPage(
                dados: dados,
                aoAbrir: (id, [pre]) => setState(() {
                  _aberta = id;
                  _uidAberta = user.uid;
                  _pre = pre;
                }),
              );
            }
            return BarbeariaScope(
              id: bid,
              builder: (context, cfg) {
                if (!cfg.existe) return Carregando(texto: 'Carregando a barbearia...', acao: sair);
                return ClienteShell(key: ValueKey(bid), uid: user.uid, dados: dados, aoVoltar: _voltarParaLista, pre: _pre);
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

class _AberturaLogoState extends State<AberturaLogo> {
  // Só o logo do site, parado e nítido (sem aparecer/esmaecer), por pouco tempo.
  bool _pronto = false;
  bool _terminou = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pronto) return;
    _pronto = true;
    // carrega a imagem antes, para não "piscar"
    final img = AssetImage(temaEscuro.value ? 'assets/logo_vertical_claro.png' : 'assets/logo_vertical.png');
    precacheImage(img, context).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted && !_terminou) {
          _terminou = true;
          widget.aoTerminar();
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final largura = (MediaQuery.sizeOf(context).width * .72).clamp(200.0, 380.0);
    // Abertura no estilo BarberBills: preto, onda vermelha embaixo, logo e "Seu estilo, seu horário."
    return Scaffold(
      backgroundColor: const Color(0xFF0B0B0D),
      body: Stack(children: [
        Positioned.fill(child: CustomPaint(painter: _OndaVermelha(dourado))),
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/logo_vertical_claro.png', width: largura, fit: BoxFit.contain, semanticLabel: 'BarberBills'),
            const SizedBox(height: 22),
            const Text('Seu estilo,\nseu horário.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 24, height: 1.2, fontWeight: FontWeight.w400)),
          ]),
        ),
      ]),
    );
  }
}

/// Onda vermelha da abertura (parte de baixo da tela).
class _OndaVermelha extends CustomPainter {
  final Color cor;
  _OndaVermelha(this.cor);
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final onda = Path()
      ..moveTo(0, h * .70)
      ..cubicTo(w * .35, h * .80, w * .60, h * .58, w, h * .66)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      onda,
      Paint()
        ..shader = LinearGradient(
          colors: [cor, Color.lerp(cor, Colors.black, .65)!],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ).createShader(Offset.zero & size),
    );
    final brilho = Path()
      ..moveTo(0, h * .66)
      ..cubicTo(w * .35, h * .76, w * .60, h * .54, w, h * .62)
      ..lineTo(w, h * .66)
      ..cubicTo(w * .60, h * .58, w * .35, h * .80, 0, h * .70)
      ..close();
    canvas.drawPath(brilho, Paint()..color = Color.lerp(cor, Colors.black, .45)!.withAlpha(150));
  }

  @override
  bool shouldRepaint(_OndaVermelha old) => old.cor != cor;
}

/// Minhas barbearias: favoritas no topo e busca/filtro para encontrar outras.
class MinhasBarbeariasPage extends StatefulWidget {
  final Map<String, dynamic> dados;
  final void Function(String id, [Map<String, dynamic>? pre]) aoAbrir;
  const MinhasBarbeariasPage({super.key, required this.dados, required this.aoAbrir});
  @override
  State<MinhasBarbeariasPage> createState() => _MinhasBarbeariasPageState();
}

class _MinhasBarbeariasPageState extends State<MinhasBarbeariasPage> {
  String _busca = '';
  bool _abertasHoje = false;
  Position? _pos; // posição do cliente (busca "Perto de mim")
  bool _buscandoPos = false;
  double _raioKm = 10;
  bool _semLocalizacao = false; // permissão negada → busca manual por cidade/endereço

  // "Meus agendamentos" do Início: situação real de cada horário, lida das barbearias onde o cliente agenda
  // (a cópia guardada em users.ultimos não sabe se o horário foi cancelado ou concluído depois).
  final _subsAg = <String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>{};
  final _agPorBid = <String, List<Map<String, dynamic>>>{};

  void _acompanharAgendamentos(Set<String> bids) {
    final uid = auth.currentUser?.uid;
    if (uid == null) return;
    for (final bid in bids) {
      if (bid.isEmpty || _subsAg.containsKey(bid)) continue;
      _subsAg[bid] = db.collection('barbearias').doc(bid).collection('agendamentos').where('clienteUid', isEqualTo: uid).snapshots().listen(
        (q) {
          if (!mounted) return;
          setState(() => _agPorBid[bid] = [for (final d in q.docs) {...d.data(), 'id': d.id, 'bid': bid}]);
        },
        onError: (_) {
          if (mounted) setState(() => _agPorBid[bid] = const []);
        },
      );
    }
  }

  @override
  void dispose() {
    for (final s in _subsAg.values) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _pertoDeMim(bool ligar) async {
    if (!ligar) {
      setState(() => _pos = null);
      return;
    }
    setState(() => _buscandoPos = true);
    try {
      final p = await posicaoAtual();
      if (mounted) setState(() {
        _pos = p;
        _semLocalizacao = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _semLocalizacao = true);
        aviso(context, e is String ? e : 'Não foi possível pegar sua localização.');
      }
    } finally {
      if (mounted) setState(() => _buscandoPos = false);
    }
  }

  double? _km(AppConfig b) =>
      (_pos == null || b.lat == null || b.lng == null) ? null : distanciaKm(_pos!.latitude, _pos!.longitude, b.lat!, b.lng!);

  Widget _ultimos(List<Map<String, dynamic>> ultimos, Map<String, AppConfig> porId, Set<String> favoritas) {
    final agora = DateTime.now();
    final bids = {for (final u in ultimos) str(u['bid']), ...favoritas.take(10)}..remove('');
    _acompanharAgendamentos(bids);
    bool ativo(Map<String, dynamic> m) =>
        m['tipo'] != 'bloqueio' &&
        const {'agendado', 'confirmado'}.contains(str(m['status']).isEmpty ? 'agendado' : str(m['status'])) &&
        m['resposta'] != 'recusado' &&
        (toDate(m['data'])?.isAfter(agora) ?? false);
    // Próximos: só horários ainda marcados (cancelado, concluído ou recusado sai da lista)
    final prox = <Map<String, dynamic>>[];
    for (final bid in bids) {
      final l = _agPorBid[bid];
      if (l != null) {
        for (final m in l) {
          if (ativo(m)) prox.add({...m, 'barbeariaNome': porId[bid]?.nome ?? ''});
        }
      } else {
        // ainda carregando esta barbearia: usa o item guardado, se for futuro
        for (final u in ultimos) {
          if (str(u['bid']) == bid && (toDate(u['data'])?.isAfter(agora) ?? false)) prox.add(u);
        }
      }
    }
    prox.sort((a, b) => toDate(a['data'])!.compareTo(toDate(b['data'])!));
    final chavesProx = {for (final m in prox) '${m['bid']}|${toDate(m['data'])?.millisecondsSinceEpoch}'};
    // Anteriores: só os 2 últimos atendimentos concluídos (com "Agendar de novo")
    final ant = <Map<String, dynamic>>[];
    for (final bid in bids) {
      for (final m in _agPorBid[bid] ?? const <Map<String, dynamic>>[]) {
        if (m['status'] == 'concluido' && m['tipo'] != 'bloqueio') ant.add({...m, 'barbeariaNome': porId[bid]?.nome ?? ''});
      }
    }
    ant.sort((a, b) => toDate(b['data'])!.compareTo(toDate(a['data'])!));
    if (ant.length > 2) ant.removeRange(2, ant.length);
    if (prox.isEmpty && ant.isEmpty) return const SizedBox();
    String rotuloStatus(Map<String, dynamic> u, bool futuro) {
      if (futuro && !u.containsKey('status')) return 'Status: aguardando confirmação';
      return switch (str(u['status'])) {
        'concluido' => 'Status: concluído',
        'cancelado' => 'Status: cancelado pela barbearia',
        'recusado' => 'Status: recusado',
        'agendado' || 'confirmado' => !futuro
            ? 'Status: realizado/encerrado'
            : aguardandoResposta(u, agora)
                ? 'Status: aguardando confirmação'
                : 'Status: confirmado',
        _ => 'Status: realizado/encerrado',
      };
    }

    Widget card(Map<String, dynamic> u) {
      final quando = toDate(u['data']);
      final b = porId[str(u['bid'])];
      final futuro = quando != null && quando.isAfter(agora) && prox.contains(u);
      return Card(
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
          leading: CircleAvatar(
            backgroundColor: futuro ? dourado : superficie2,
            child: Icon(futuro ? Icons.event_available : Icons.history, color: futuro ? corSobreAcao : douradoTexto),
          ),
          title: Text(str(u['barbeariaNome']), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text([
            if (quando != null) '${fmtData(quando)} às ${fmtHora(quando)}',
            '${str(u['servicoNome'])}${str(u['profissionalNome']).isEmpty ? '' : ' com ${str(u['profissionalNome'])}'}',
            rotuloStatus(u, futuro),
          ].join('\n')),
          isThreeLine: true,
          trailing: b == null
              ? null
              : TextButton(
                  onPressed: () => widget.aoAbrir(b.id, futuro ? {'aba': 2} : {'servicoId': u['servicoId'], 'profissionalId': u['profissionalId']}),
                  child: Text(futuro ? 'Ver' : 'Agendar\nde novo', textAlign: TextAlign.center),
                ),
          onTap: b == null ? null : () => widget.aoAbrir(b.id),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Secao('Meus agendamentos'),
      if (prox.isNotEmpty) ...[
        Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 2), child: Text('Próximos', style: TextStyle(color: douradoTexto, fontWeight: FontWeight.w800))),
        for (final u in prox) card(u),
      ],
      if (ant.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 2), child: Text('Anteriores', style: TextStyle(color: textoSuave, fontWeight: FontWeight.w800))),
        for (final u in ant) card(u),
      ],
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => HistoricoClientePage(
              uid: auth.currentUser!.uid,
              barbearias: {
                for (final u in ultimos)
                  if (str(u['bid']).isNotEmpty) str(u['bid']): str(u['barbeariaNome']),
                for (final f in ((widget.dados['favoritas'] as List?) ?? const []))
                  if (porId[str(f)] != null) str(f): porId[str(f)]!.nome,
              },
            ),
          )),
          icon: const Icon(Icons.history),
          label: const Text('Ver histórico completo'),
        ),
      ),
    ]);
  }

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

  Widget _item(AppConfig b, bool fav) {
    final km = _km(b);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: linhaCor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => widget.aoAbrir(b.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FotoBarbearia(b: b, largura: 96, altura: 82),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.nome, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5)),
                  const SizedBox(height: 3),
                  NotaDaBarbearia(bid: b.id),
                  const SizedBox(height: 3),
                  if (km != null || b.endereco.isNotEmpty)
                    Row(children: [
                      Icon(Icons.location_on_outlined, size: 15, color: douradoTexto),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text([if (km != null) fmtDistancia(km), if (b.endereco.isNotEmpty) b.endereco].join(' • '),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                      ),
                    ]),
                  const SizedBox(height: 5),
                  SeloAberto(cfg: b),
                ]),
              ),
              IconButton(
                tooltip: fav ? 'Tirar dos favoritos' : 'Favoritar',
                icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? dourado : textoSuave),
                onPressed: () => favoritar(b.id, widget.dados, !fav),
              ),
            ]),
          ),
        ),
        ServicosPrecos(bid: b.id, aoEscolher: (servicoId) => widget.aoAbrir(b.id, {'servicoId': servicoId, 'aba': 1})),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Row(children: [
            TextButton.icon(onPressed: () => widget.aoAbrir(b.id, {'aba': 1}), icon: const Icon(Icons.calendar_month, size: 18), label: const Text('Agendar aqui')),
            if (b.lat != null || b.endereco.isNotEmpty)
              TextButton.icon(
                onPressed: () => abrirRota(lat: b.lat, lng: b.lng, endereco: b.endereco),
                icon: const Icon(Icons.directions, size: 18),
                label: const Text('Como chegar'),
              ),
            const Spacer(),
            TextButton(onPressed: () => widget.aoAbrir(b.id), child: const Text('Ver barbearia')),
          ]),
        ),
      ]),
    );
  }

  int _aba = 0;

  List<String> _idsConhecidos(List<Map<String, dynamic>> ultimos, Set<String> favoritas) => {
        ...favoritas,
        for (final u in ultimos)
          if (str(u['bid']).isNotEmpty) str(u['bid']),
      }.toList();

  Widget _feed(List<AppConfig> todas, Set<String> favoritas, List<Map<String, dynamic>> ultimos, Map<String, AppConfig> porId) {
    final nome = str(widget.dados['nome']).split(' ').first;
    final agendar = _aba == 1;
    final favs = todas.where((b) => favoritas.contains(b.id)).toList();
    final hoje = DateTime.now().weekday;
    final outras = todas
        .where((b) => !favoritas.contains(b.id))
        .where((b) => _busca.isEmpty || '${b.nome} ${b.endereco}'.toLowerCase().contains(_busca))
        .where((b) => !_abertasHoje || b.dias.contains(hoje))
        .where((b) => _pos == null || (_km(b) != null && _km(b)! <= _raioKm))
        .toList();
    if (_pos != null) outras.sort((a, b) => _km(a)!.compareTo(_km(b)!));
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      if (!agendar) AvisosRespostas(uid: auth.currentUser!.uid, todasBarbearias: true),
      if (agendar) ...[
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Text('Onde você quer agendar?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('Toque no preço do serviço para agendar: depois é só escolher o barbeiro, o dia e o horário.',
              style: TextStyle(color: textoSuave)),
        ),
        // "Meus agendamentos" (próximos e anteriores) fica aqui na aba Agendar
        _ultimos(ultimos, porId, favoritas),
      ] else
        SaudacaoCliente(nome: nome),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: TextField(
          decoration: InputDecoration(
            suffixIcon: const Icon(Icons.search),
            hintText: 'Buscar barbearia, cidade ou bairro',
            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide(color: linhaCor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide(color: linhaCor)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide(color: dourado, width: 1.6)),
          ),
          onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
        ),
      ),
      if (!agendar && _busca.isEmpty) ...[
        BannerAgendar(aoTocar: () => setState(() => _aba = 1)),
        CategoriasCliente(aoTocar: () => setState(() => _aba = 1)),
        DestaquesBarbearias(
          barbearias: [...favs, ...todas.where((b) => !favoritas.contains(b.id))].take(8).toList(),
          aoAbrir: (b) => widget.aoAbrir(b.id),
          aoVerTodas: () => setState(() => _aba = 1),
        ),
      ],
      SizedBox(
        height: 46,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), children: [
          FilterChip(
            avatar: _buscandoPos
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.near_me, size: 18),
            label: const Text('Perto de mim'),
            showCheckmark: false,
            selectedColor: dourado,
            labelStyle: TextStyle(color: _pos != null ? corSobreAcao : textoApp, fontWeight: FontWeight.w700),
            selected: _pos != null,
            onSelected: _buscandoPos ? null : _pertoDeMim,
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Abertas hoje'),
            showCheckmark: false,
            selectedColor: dourado,
            labelStyle: TextStyle(color: _abertasHoje ? corSobreAcao : textoApp, fontWeight: FontWeight.w700),
            selected: _abertasHoje,
            onSelected: (v) => setState(() => _abertasHoje = v),
          ),
          if (_pos != null)
            for (final r in const [2.0, 5.0, 10.0, 25.0, 100.0]) ...[
              const SizedBox(width: 8),
              ChoiceChip(label: Text('Até ${r.toInt()} km'), selected: _raioKm == r, onSelected: (_) => setState(() => _raioKm = r)),
            ],
        ]),
      ),
      if (_semLocalizacao && _pos == null)
        Card(
          color: tintAmarelo,
          child: ListTile(
            leading: Icon(Icons.location_off_outlined, color: douradoTexto),
            title: const Text('Localização desativada'),
            subtitle: const Text('Sem problema: digite sua cidade, bairro ou endereço na busca acima.'),
          ),
        ),
      if (favs.isNotEmpty) ...[
        const Secao('⭐ Favoritas'),
        for (final b in favs) _item(b, true),
      ],
      Secao(_pos != null ? 'Perto de você' : (favs.isEmpty ? 'Barbearias' : 'Outras barbearias')),
      if (outras.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_pos != null
              ? 'Nenhuma barbearia com localização marcada até ${_raioKm.toInt()} km. Tente aumentar a distância.'
              : 'Nenhuma barbearia encontrada com esse filtro.'),
        ),
      for (final b in outras) _item(b, false),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text('O app do cliente é grátis. Sua barbearia não aparece? Peça para ela usar o BarberBills.',
            style: TextStyle(color: textoSuave, fontSize: 13)),
      ),
    ]);
  }

  Widget _chats(List<String> ids, Map<String, AppConfig> porId) {
    final lista = ids.map((id) => porId[id]).whereType<AppConfig>().toList();
    if (lista.isEmpty) {
      return const Vazio('Converse com uma barbearia depois de favoritá-la ou agendar com ela. Veja as barbearias em "Início".', icone: Icons.chat_bubble_outline);
    }
    return ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
      const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text('Com qual barbearia você quer conversar?')),
      for (final b in lista)
        Card(
          child: ListTile(
            leading: _logo(b),
            title: Text(b.nome, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Abrir conversa'),
            trailing: const Icon(Icons.chat_bubble_outline),
            onTap: () => widget.aoAbrir(b.id, {'aba': 3}),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final favoritas = ((widget.dados['favoritas'] as List?) ?? const []).map((e) => str(e)).toSet();
    const titulos = ['BarberBills', 'Agendar', 'Meus agendamentos', 'Conversas', 'Meus pacotes', 'Meu perfil'];
    return Scaffold(
      appBar: AppBar(
        // Início: o mesmo logo do site (versão clara no tema escuro); nas outras abas, o nome da aba
        toolbarHeight: _aba == 0 ? 72 : null,
        title: _aba == 0
            ? Image.asset(
                Theme.of(context).brightness == Brightness.dark ? 'assets/logo_horizontal_claro.png' : 'assets/logo_horizontal.png',
                height: 58,
                fit: BoxFit.contain,
                semanticLabel: 'BarberBills',
              )
            : Text(titulos[_aba]),
        // no Início o logo ocupa o espaço (lembretes e tema ficam no Perfil); "Trocar perfil" sempre visível
        actions: [
          if (auth.currentUser != null) BotaoLembretes(uid: auth.currentUser!.uid, dados: widget.dados),
          const BotaoTema(),
          const BotaoTrocarPerfilDestaque(),
        ],
      ),
      bottomNavigationBar: BarraCliente(aba: _aba, busca: true, aoTocar: (i) => setState(() => _aba = i)),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('barbearias').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final todas = s.data!.docs.where((d) => d.data()['demo'] != true).map((d) => AppConfig.fromMap(d.id, d.data())).where((b) => b.ativa).toList()
            ..sort((a, b) => a.nome.compareTo(b.nome));
          final porId = {for (final b in todas) b.id: b};
          final ultimos = ((widget.dados['ultimos'] as List?) ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          final ids = _idsConhecidos(ultimos, favoritas);
          return switch (_aba) {
            2 => HistoricoClientePage(
                key: ValueKey(ids.join(',')),
                uid: auth.currentUser!.uid,
                embutido: true,
                barbearias: {for (final id in ids) id: porId[id]?.nome ?? ''},
              ),
            3 => _chats(ids, porId),
            4 => ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                MeusPacotesCliente(uid: auth.currentUser!.uid, barbearias: {for (final id in ids) id: porId[id]?.nome ?? ''}, mostrarVazio: true),
              ]),
            5 => _Perfil(uid: auth.currentUser!.uid, dados: widget.dados, barbearias: {for (final id in ids) id: porId[id]?.nome ?? ''}),
            _ => _feed(todas, favoritas, ultimos, porId),
          };
        },
      ),
    );
  }
}

/// Barra inferior do cliente: sempre visível (na lista de barbearias e dentro de cada uma).
/// A aba "Atendimento" (conversa com a barbearia) foi retirada do cliente; os índices internos das
/// outras abas continuam os mesmos (Pacotes = 4, Perfil = 5).
class BarraCliente extends StatelessWidget {
  final int aba;
  final ValueChanged<int> aoTocar;
  final bool busca; // na lista de barbearias a 2ª aba é "Buscar"; dentro de uma barbearia é "Agendar"
  const BarraCliente({super.key, required this.aba, required this.aoTocar, this.busca = false});
  static const _abas = [0, 1, 2, 4, 5];
  @override
  Widget build(BuildContext context) => NavigationBar(
        selectedIndex: _abas.contains(aba) ? _abas.indexOf(aba) : 0,
        onDestinationSelected: (i) => aoTocar(_abas[i]),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Início'),
          const NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Agendar'),
          const NavigationDestination(icon: Icon(Icons.event_note_outlined), selectedIcon: Icon(Icons.event_note), label: 'Agendamentos'),
          const NavigationDestination(icon: Icon(Icons.card_giftcard_outlined), selectedIcon: Icon(Icons.card_giftcard), label: 'Pacotes'),
          const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Perfil'),
        ],
      );
}

class ClienteShell extends StatefulWidget {
  final String uid;
  final Map<String, dynamic> dados;
  final VoidCallback aoVoltar;
  final Map<String, dynamic>? pre;
  const ClienteShell({super.key, required this.uid, required this.dados, required this.aoVoltar, this.pre});
  @override
  State<ClienteShell> createState() => _ClienteShellState();
}

class _ClienteShellState extends State<ClienteShell> {
  late int _aba = widget.pre == null ? 0 : (toInt(widget.pre!['aba']) > 0 ? toInt(widget.pre!['aba']) : 1);
  late Map<String, dynamic>? _pre = widget.pre;

  @override
  void initState() {
    super.initState();
    if (!emDemonstracaoCliente) registrarNotificacoes(widget.uid);
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final nome = str(widget.dados['nome']);
    final paginas = <Widget>[
      _Inicio(
        irPara: (i) => setState(() => _aba = i),
        agendarServico: (id) => setState(() {
          _pre = {'servicoId': id, 'profissionalId': _pre?['profissionalId']};
          _aba = 1;
        }),
        uid: widget.uid,
        nome: nome,
      ),
      _Agendar(key: ValueKey('ag${_pre?['servicoId']}'), uid: widget.uid, dados: widget.dados, pre: _pre, aoConcluir: () => setState(() => _aba = 2)),
      _MeusHorarios(uid: widget.uid),
      ChatPage(clienteUid: widget.uid, titulo: cfg.nome, souAdmin: false, clienteNome: nome, comAppBar: false),
      ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
        MeusPacotesCliente(uid: widget.uid, barbearias: {cfg.id: cfg.nome}, mostrarVazio: true),
      ]),
      _Perfil(uid: widget.uid, dados: widget.dados, aoVoltar: widget.aoVoltar),
    ];
    const titulos = ['', 'Agendar horário', 'Meus agendamentos', 'Fale com a barbearia', 'Meus pacotes', 'Perfil'];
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
      bottomNavigationBar: BarraCliente(aba: _aba, aoTocar: (i) => setState(() => _aba = i)),
    );
  }
}

/// Página da barbearia no estilo BarberBills: capa, abas Serviços / Profissionais / Sobre
/// e o botão vermelho "Agendar serviço" sempre à mão embaixo.
class _Inicio extends StatefulWidget {
  final ValueChanged<int> irPara;
  final ValueChanged<String> agendarServico;
  final String uid;
  final String nome;
  const _Inicio({required this.irPara, required this.agendarServico, required this.uid, required this.nome});
  @override
  State<_Inicio> createState() => _InicioState();
}

class _InicioState extends State<_Inicio> {
  int _aba = 0; // 0 serviços, 1 profissionais, 2 sobre

  Widget _abas() {
    Widget aba(int i, String t) {
      final sel = _aba == i;
      return Expanded(
        child: Semantics(
          button: true,
          selected: sel,
          label: t,
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(30),
            onTap: () => setState(() => _aba = i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(vertical: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: sel ? dourado : Colors.transparent, borderRadius: BorderRadius.circular(30)),
              child: Text(t, style: TextStyle(color: sel ? corSobreAcao : textoMedio, fontWeight: sel ? FontWeight.w800 : FontWeight.w600)),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(30), border: Border.all(color: linhaCor)),
        child: Row(children: [aba(0, 'Serviços'), aba(1, 'Profissionais'), aba(2, 'Sobre')]),
      ),
    );
  }

  Widget _profissionais() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('profissionais').orderBy('nome').snapshots(),
        builder: (c, s) {
          final todos = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false).toList();
          if (s.hasData && todos.isEmpty) return const Vazio('Nenhum profissional cadastrado ainda.', icone: Icons.content_cut);
          final q = _sem(_buscaProf.text.trim());
          final profs = q.isEmpty ? todos : todos.where((d) => _sem('${d.data()['nome']} ${d.data()['especialidade']}').contains(q)).toList();
          final bid = ConfigScope.of(c).id;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _campoBusca(_buscaProf, 'Pesquisar profissional...'),
            if (profs.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text('Nenhum profissional encontrado.', textAlign: TextAlign.center, style: TextStyle(color: textoSuave))),
            for (final p in profs)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: linhaCor))),
                child: Row(children: [
                  AvatarProf(p.data(), raio: 29),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(str(p.data()['nome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      if (str(p.data()['especialidade']).isNotEmpty)
                        Text(str(p.data()['especialidade']), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 13)),
                      NotaDaBarbearia(bid: bid, profId: p.id),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                    onPressed: () => _verProf(c, bid, p),
                    child: Text('Ver mais', semanticsLabel: 'Ver mais sobre ${str(p.data()['nome'])}'),
                  ),
                ]),
              ),
          ]);
        },
      );

  void _verProf(BuildContext context, String bid, Doc p) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AvatarProf(p.data(), raio: 44),
              const SizedBox(height: 10),
              Text(str(p.data()['nome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
              if (str(p.data()['especialidade']).isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 2), child: Text(str(p.data()['especialidade']), style: TextStyle(color: textoSuave))),
              const SizedBox(height: 6),
              NotaDaBarbearia(bid: bid, profId: p.id),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(c);
                    widget.irPara(1);
                  },
                  icon: const Icon(Icons.calendar_month),
                  label: Text('Agendar com ${str(p.data()['nome']).split(' ').first}'),
                ),
              ),
            ]),
          ),
        ),
      );

  Widget _sobre(AppConfig cfg) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SeloAberto(cfg: cfg),
          const SizedBox(height: 12),
          if (cfg.endereco.isNotEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.location_on_outlined, color: douradoTexto),
              title: Text(cfg.endereco),
              trailing: TextButton(
                onPressed: () => abrirRota(lat: cfg.lat, lng: cfg.lng, endereco: cfg.endereco),
                child: const Text('Como chegar'),
              ),
            ),
          if (cfg.telefone.isNotEmpty)
            ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.phone_outlined, color: douradoTexto), title: Text(cfg.telefone)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final uid = widget.uid;
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
          const CapaPerfil(),
          AvisosRespostas(uid: uid),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: NotaDaBarbearia(bid: cfg.id, tamanho: 15, comPalavra: true),
          ),
          VitrinePacotes(uid: uid, nome: widget.nome),
          _abas(),
          if (_aba == 1) _profissionais(),
          if (_aba == 2) _sobre(cfg),
          if (_aba == 0) ..._servicos(),
        ]),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
                onPressed: () => widget.irPara(1), icon: const Icon(Icons.calendar_month), label: const Text('Agendar serviço')),
          ),
        ),
      ),
    ]);
  }

  final _buscaServ = TextEditingController();
  final _buscaProf = TextEditingController();
  String? _categoria;
  final Set<String> _abertos = {};

  @override
  void dispose() {
    _buscaServ.dispose();
    _buscaProf.dispose();
    super.dispose();
  }

  static String _sem(String t) => t
      .toLowerCase()
      .replaceAll(RegExp('[áàâã]'), 'a')
      .replaceAll(RegExp('[éê]'), 'e')
      .replaceAll('í', 'i')
      .replaceAll(RegExp('[óôõ]'), 'o')
      .replaceAll('ú', 'u')
      .replaceAll('ç', 'c');

  Widget _campoBusca(TextEditingController c, String dica) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: TextField(
          controller: c,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: dica,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: c.text.isEmpty
                ? null
                : IconButton(tooltip: 'Limpar', icon: const Icon(Icons.close), onPressed: () => setState(c.clear)),
            filled: true,
            fillColor: superficie,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: linhaCor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: linhaCor)),
          ),
        ),
      );

  Widget _miniLogo(AppConfig cfg, {double tam = 58}) => Container(
        width: tam,
        height: tam,
        decoration: BoxDecoration(shape: BoxShape.circle, color: corSecundaria, border: Border.all(color: linhaCor, width: 2)),
        clipBehavior: Clip.antiAlias,
        child: cfg.logo != null
            ? Image.memory(cfg.logo!, fit: BoxFit.cover, gaplessPlayback: true)
            : Icon(Icons.content_cut, color: dourado, size: tam * 0.42),
      );

  List<Widget> _servicos() {
    final uid = widget.uid;
    final agendarServico = widget.agendarServico;
    final cfg = ConfigScope.of(context);
    return [
      _campoBusca(_buscaServ, 'Pesquisar serviço...'),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        // créditos de pacote do cliente: o serviço aparece com o preço normal e o aviso de que o pacote cobre
        stream: PacotesService.vendas.where('clienteUid', isEqualTo: uid).snapshots(),
        builder: (c, sv) {
          final creditos = <String, int>{};
          for (final v in sv.data?.docs ?? <Doc>[]) {
            if (!PacotesService.utilizavel(v.data())) continue;
            for (final it in PacotesService.itensDe(v.data())) {
              final k = str(it['servicoId']);
              creditos[k] = (creditos[k] ?? 0) + toInt(it['qtd']) - toInt(it['usados']);
            }
          }
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: col('servicos').orderBy('nome').snapshots(),
            builder: (c, s) {
              // serviço com preço R$ 0 não aparece para o cliente (evita agendar sem pagar)
              final todos = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false && toDouble(d.data()['preco']) > 0).toList();
              final cats = <String>{for (final d in todos) if (str(d.data()['categoria']).isNotEmpty) str(d.data()['categoria'])}.toList()..sort();
              final q = _sem(_buscaServ.text.trim());
              final lista = todos.where((d) {
                if (_categoria != null && str(d.data()['categoria']) != _categoria) return false;
                if (q.isEmpty) return true;
                return _sem('${d.data()['nome']} ${d.data()['descricao']} ${d.data()['categoria']}').contains(q);
              }).toList();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (cats.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                    child: Text('CATEGORIAS', style: TextStyle(color: textoSuave, fontWeight: FontWeight.w700, letterSpacing: 0.6, fontSize: 12.5)),
                  ),
                  SizedBox(
                    height: 44,
                    child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                      for (final ct in <String?>[null, ...cats])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Text(ct ?? 'Todos'),
                            selected: _categoria == ct,
                            showCheckmark: false,
                            shape: const StadiumBorder(),
                            onSelected: (_) => setState(() => _categoria = ct),
                          ),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 6),
                ],
                if (s.hasData && lista.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(todos.isEmpty ? 'Nenhum serviço cadastrado ainda.' : 'Nenhum serviço encontrado.',
                        textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
                  ),
                for (var i = 0; i < lista.length; i++) _itemServico(cfg, i + 1, lista[i], creditos[lista[i].id] ?? 0, agendarServico),
              ]);
            },
          );
        },
      ),
    ];
  }

  Widget _itemServico(AppConfig cfg, int n, Doc d, int credito, ValueChanged<String> agendar) {
    final m = d.data();
    final desc = str(m['descricao']);
    final aberto = _abertos.contains(d.id);
    final longa = desc.length > 70;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: linhaCor))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        _miniLogo(cfg),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$n. ${str(m['nome'])}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (desc.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(desc, maxLines: aberto ? null : 2, overflow: aberto ? null : TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 13.5)),
              if (longa)
                InkWell(
                  onTap: () => setState(() => aberto ? _abertos.remove(d.id) : _abertos.add(d.id)),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 2),
                    child: Text(aberto ? 'Ver menos' : 'Ver mais', style: TextStyle(color: douradoTexto, fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ),
            ],
            const SizedBox(height: 8),
            Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(brl(toDouble(m['preco'])), style: const TextStyle(color: Color(0xFF22A45D), fontWeight: FontWeight.w800, fontSize: 15)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.schedule, size: 16, color: textoSuave),
                const SizedBox(width: 4),
                Text('${toInt(m['duracaoMin']) <= 0 ? 30 : toInt(m['duracaoMin'])} min', style: TextStyle(color: textoMedio, fontSize: 13.5)),
              ]),
            ]),
            if (credito > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Coberto pelo seu pacote ($credito crédito(s))', style: TextStyle(color: douradoTexto, fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
        const SizedBox(width: 10),
        FilledButton(
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          onPressed: () => agendar(d.id),
          child: Text('Agendar', semanticsLabel: 'Agendar ${str(m['nome'])}'),
        ),
      ]),
    );
  }
}

class _Agendar extends StatefulWidget {
  final String uid;
  final Map<String, dynamic> dados;
  final VoidCallback aoConcluir;
  final Map<String, dynamic>? pre;
  const _Agendar({super.key, required this.uid, required this.dados, required this.aoConcluir, this.pre});
  @override
  State<_Agendar> createState() => _AgendarState();
}

class _AgendarState extends State<_Agendar> {
  Doc? _servico;
  Doc? _prof;
  DateTime _dia = inicioDia(DateTime.now());
  DateTime? _hora;
  bool _salvando = false;
  Doc? _pacote; // pacote que o cliente quer comprar junto (paga na barbearia)

  late final Future<List<List<Doc>>> _dados = Future.wait([
    col('servicos').orderBy('nome').get().then((s) => s.docs.where((d) => d.data()['ativo'] != false && toDouble(d.data()['preco']) > 0).toList()),
    col('profissionais').orderBy('nome').get().then((s) => s.docs.where((d) => d.data()['ativo'] != false).toList()),
    col('pacotes').get().then((s) => s.docs.where((d) => d.data()['ativo'] != false).toList()).catchError((_) => <Doc>[]),
  ]);

  @override
  void initState() {
    super.initState();
    // "Agendar de novo": já deixa marcados o serviço e o barbeiro da última vez
    final pre = widget.pre;
    _dados.then((l) {
      if (!mounted) return;
      setState(() {
        if (pre != null) {
          for (final d in l[0]) {
            if (d.id == str(pre['servicoId'])) _servico = d;
          }
          for (final d in l[1]) {
            if (d.id == str(pre['profissionalId'])) _prof = d;
          }
        }
        // só um barbeiro: já deixa marcado
        if (_prof == null && l[1].length == 1) _prof = l[1].first;
      });
    });
  }

  Future<void> _confirmar() async {
    if (_servico == null || _prof == null || _hora == null) return;
    final cfgB = ConfigScope.of(context);
    final dadosAg = DadosAgendamento(
      barbearia: cfgB,
      servico: str(_servico!.data()['nome']),
      profissional: str(_prof!.data()['nome']),
      inicio: _hora!,
      duracaoMin: toInt(_servico!.data()['duracaoMin']) <= 0 ? 30 : toInt(_servico!.data()['duracaoMin']),
      valor: _pacote == null ? brl(toDouble(_servico!.data()['preco'])) : 'Pacote "${_pacote!.data()['nome']}": ${brl(toDouble(_pacote!.data()['preco']))}',
    );
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ResumoAgendamentoPage(
          d: dadosAg,
          observacao: _pacote == null ? null : 'O pacote é pago na barbearia. Este atendimento já usa 1 crédito do pacote.',
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final nomeBarbearia = cfgB.nome;
    setState(() => _salvando = true);
    try {
      final agId = await AgendaService.criar(
        pagamentoExigido: cfgB.pagamentoApp == 'obrigatorio',
        clienteUid: widget.uid,
        clienteNome: str(widget.dados['nome']),
        clienteTelefone: str(widget.dados['telefone']),
        servico: _servico!.data(),
        servicoId: _servico!.id,
        profissional: _prof!.data(),
        profissionalId: _prof!.id,
        inicio: _hora!,
      );
      if (_pacote != null) {
        try {
          await PacotesService.pedirPeloApp(
            bid: barbeariaId,
            pacote: _pacote!,
            clienteUid: widget.uid,
            clienteNome: str(widget.dados['nome']),
            clienteTelefone: str(widget.dados['telefone']),
            agendamentoId: agId,
          );
        } catch (e) {
          if (mounted) aviso(context, 'Horário agendado, mas o pedido do pacote não foi registrado: $e');
        }
      }
      try {
        await favoritar(barbeariaId, widget.dados, true);
      } catch (_) {}
      try {
        await registrarUltimo(widget.uid, widget.dados, {
          'id': agId,
          'bid': barbeariaId,
          'barbeariaNome': nomeBarbearia,
          'servicoId': _servico!.id,
          'servicoNome': str(_servico!.data()['nome']),
          'profissionalId': _prof!.id,
          'profissionalNome': str(_prof!.data()['nome']),
          'data': Timestamp.fromDate(_hora!),
          'valor': toDouble(_servico!.data()['preco']),
        });
      } catch (_) {}
      if (!mounted) return;
      final comPacote = _pacote != null;
      setState(() {
        _hora = null;
        _pacote = null;
      });
      if (comPacote) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AgendamentoConfirmadoPage(
            d: dadosAg,
            aviso: 'Pague o pacote na barbearia: os créditos aparecem aqui assim que ela confirmar.',
          ),
        ));
      } else if (cfgB.recebePeloApp) {
        final obrig = cfgB.pagamentoObrigatorio;
        final pagar = await showDialog<bool>(
          context: context,
          barrierDismissible: !obrig,
          builder: (c) => AlertDialog(
            title: Text(obrig ? 'Falta pagar para garantir o horário' : 'Horário agendado!'),
            content: Text(obrig
                ? 'Esta barbearia pede o pagamento antecipado. Pague agora pelo Pix ou cartão — o horário fica reservado por $prazoPagamentoMin minutos.'
                : 'Quer já deixar pago pelo app (Pix ou cartão)? Você também pode pagar na barbearia.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(obrig ? 'Pagar depois' : 'Pagar na barbearia')),
              FilledButton.icon(onPressed: () => Navigator.pop(c, true), icon: const Icon(Icons.pix), label: const Text('Pagar agora')),
            ],
          ),
        );
        if (pagar == true && mounted) await pagarAgendamento(context, agId);
      } else {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => AgendamentoConfirmadoPage(d: dadosAg)));
      }
      if (!mounted) return;
      widget.aoConcluir();
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível agendar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  /// Dia em que o barbeiro escolhido (ou a barbearia) atende.
  bool _atende(DateTime d, AppConfig cfg) =>
      _prof == null ? cfg.dias.contains(d.weekday) : periodosDoDia(_prof!.data(), cfg, d.weekday).isNotEmpty;

  /// Se o dia marcado não tem atendimento, pula para o próximo que tenha (até 60 dias).
  void _ajustarDia(AppConfig cfg) {
    if (_atende(_dia, cfg)) return;
    final hoje = inicioDia(DateTime.now());
    for (var i = 0; i <= 60; i++) {
      final d = DateTime(hoje.year, hoje.month, hoje.day + i);
      if (!d.isBefore(_dia) && _atende(d, cfg)) {
        _dia = d;
        return;
      }
    }
  }

  /// Barbeiros em cartões com foto grande, quantos couberem por linha.
  /// "Selecionar profissional": lista com foto, nome e marcador (o escolhido fica em destaque).
  Widget _barbeiros(List<Doc> profs, AppConfig cfg) => Column(children: [
        for (final p in profs)
          Builder(builder: (context) {
            final sel = _prof?.id == p.id;
            final cor = azulMarinho;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: sel ? cor.withAlpha(26) : superficie,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: sel ? cor : linhaCor, width: sel ? 2 : 1),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() {
                    _prof = p;
                    _hora = null;
                    _ajustarDia(cfg);
                  }),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Row(children: [
                      AvatarProf(p.data(), raio: 30, destaque: sel),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(str(p.data()['nome']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: sel ? cor : textoApp)),
                          NotaDaBarbearia(bid: cfg.id, profId: p.id),
                          if (str(p.data()['especialidade']).isNotEmpty)
                            Text(str(p.data()['especialidade']),
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                        ]),
                      ),
                      Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off, color: sel ? cor : textoSuave, size: 26),
                    ]),
                  ),
                ),
              ),
            );
          }),
      ]);

  /// Calendário do mês inteiro; dias sem atendimento ficam apagados.
  Widget _calendario(AppConfig cfg) {
    final cor = azulMarinho;
    final hoje = inicioDia(DateTime.now());
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
      decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
      child: TableCalendar(
        locale: 'pt_BR',
        firstDay: hoje,
        lastDay: hoje.add(const Duration(days: 60)),
        focusedDay: _dia.isBefore(hoje) ? hoje : _dia,
        calendarFormat: CalendarFormat.month,
        availableCalendarFormats: const {CalendarFormat.month: 'Mês'},
        startingDayOfWeek: StartingDayOfWeek.sunday,
        rowHeight: 46,
        daysOfWeekHeight: 26,
        enabledDayPredicate: (d) => _atende(d, cfg),
        selectedDayPredicate: (d) => mesmoDia(d, _dia),
        onDaySelected: (sel, foc) => setState(() {
          _dia = inicioDia(sel);
          _hora = null;
        }),
        headerStyle: HeaderStyle(
          titleCentered: true,
          formatButtonVisible: false,
          titleTextFormatter: (d, l) {
            const m = ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', 'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'];
            return '${m[d.month - 1]} de ${d.year}';
          },
          titleTextStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          leftChevronIcon: Icon(Icons.chevron_left, color: textoApp),
          rightChevronIcon: Icon(Icons.chevron_right, color: textoApp),
        ),
        daysOfWeekStyle: DaysOfWeekStyle(
          weekdayStyle: TextStyle(color: textoSuave, fontWeight: FontWeight.w700, fontSize: 12),
          weekendStyle: TextStyle(color: textoSuave, fontWeight: FontWeight.w700, fontSize: 12),
        ),
        calendarStyle: CalendarStyle(
          outsideDaysVisible: false,
          defaultTextStyle: TextStyle(color: textoApp, fontWeight: FontWeight.w600),
          weekendTextStyle: TextStyle(color: textoApp, fontWeight: FontWeight.w600),
          disabledTextStyle: TextStyle(color: textoSuave.withAlpha(90)),
          selectedDecoration: BoxDecoration(color: cor, shape: BoxShape.circle),
          selectedTextStyle: TextStyle(color: corSobreAcao, fontWeight: FontWeight.w900),
          todayDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cor, width: 1.5)),
          todayTextStyle: TextStyle(color: cor, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<List<Doc>>>(
      future: _dados,
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final servicos = s.data![0], profs = s.data![1], pacotes = s.data![2];
        if (servicos.isEmpty || profs.isEmpty) return const Vazio('Agendamento ainda não disponível nesta barbearia.');
        final cfg = ConfigScope.of(context);
        _ajustarDia(cfg);
        return ListView(padding: paddingFormulario(context), children: [
          const Text('1. Serviço', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final sv in servicos)
              ChoiceChip(
                label: Text('${sv.data()['nome']} · ${brl(toDouble(sv.data()['preco']))}'),
                labelStyle: TextStyle(color: _servico?.id == sv.id ? corSobreAcao : null),
                selectedColor: azulMarinho,
                checkmarkColor: corSobreAcao,
                selected: _servico?.id == sv.id,
                onSelected: (_) => setState(() {
                  _servico = sv;
                  _hora = null;
                  _pacote = null;
                }),
              ),
          ]),
          if (_servico != null)
            _OfertaPacote(
              uid: widget.uid,
              servico: _servico!,
              pacotes: pacotes,
              escolhido: _pacote,
              aoEscolher: (p) => setState(() => _pacote = p),
            ),
          const SizedBox(height: 14),
          const Text('2. Barbeiro', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 8),
          _barbeiros(profs, cfg),
          const SizedBox(height: 16),
          const Text('3. Dia', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 8),
          _calendario(cfg),
          const SizedBox(height: 16),
          Text(_prof == null ? '4. Horários' : '4. Horários de ${fmtData(_dia)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 6),
          if (_servico == null || _prof == null)
            Text('Escolha serviço e barbeiro para ver os horários.', style: TextStyle(color: textoSuave))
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
            child: Text(_hora == null ? 'Escolha um horário' : 'Continuar · ${fmtData(_hora!)} às ${fmtHora(_hora!)}'),
          ),
        ]);
      },
    );
  }
}

/// No agendamento: mostra se o cliente já tem crédito para o serviço escolhido; se não tiver,
/// oferece os pacotes que incluem esse serviço (compra junto, paga na barbearia).
class _OfertaPacote extends StatelessWidget {
  final String uid;
  final Doc servico;
  final List<Doc> pacotes;
  final Doc? escolhido;
  final ValueChanged<Doc?> aoEscolher;
  const _OfertaPacote({required this.uid, required this.servico, required this.pacotes, required this.escolhido, required this.aoEscolher});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: PacotesService.vendas.where('clienteUid', isEqualTo: uid).snapshots(),
      builder: (c, s) {
        final meus = s.data?.docs ?? <Doc>[];
        // já tem crédito (ou pedido aguardando pagamento) para este serviço?
        for (final d in meus) {
          final m = d.data();
          final pend = m['status'] == 'pendente';
          if (!pend && !PacotesService.utilizavel(m)) continue;
          for (final it in PacotesService.itensDe(m)) {
            if (str(it['servicoId']) != servico.id) continue;
            final resta = toInt(it['qtd']) - toInt(it['usados']);
            if (resta <= 0) continue;
            return Card(
              margin: const EdgeInsets.only(top: 10),
              color: verdeOk.withAlpha(25),
              child: ListTile(
                leading: const Icon(Icons.confirmation_number_outlined, color: verdeOk),
                title: Text(pend ? 'Pacote "${m['pacoteNome']}" aguardando pagamento' : 'Você tem $resta crédito(s) de ${it['nome']}',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(pend
                    ? 'Pague na barbearia: este atendimento usa 1 crédito do pacote.'
                    : 'Do pacote "${m['pacoteNome']}". Este atendimento usa 1 crédito (sem custo na comanda).'),
              ),
            );
          }
        }
        final comServico = pacotes.where((p) => ((p.data()['itens'] as List?) ?? []).whereType<Map>().any((i) => str(i['servicoId']) == servico.id)).toList()
          ..sort((a, b) => toDouble(a.data()['preco']).compareTo(toDouble(b.data()['preco'])));
        if (comServico.isEmpty) return const SizedBox();
        final avulso = toDouble(servico.data()['preco']);
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Economize com um pacote (opcional)', style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
            const SizedBox(height: 4),
            for (final p in comServico)
              Builder(builder: (c) {
                final m = p.data();
                final itens = ((m['itens'] as List?) ?? []).whereType<Map>().toList();
                final qtdServ = itens.where((i) => str(i['servicoId']) == servico.id).fold<int>(0, (a, i) => a + toInt(i['qtd']));
                final sel = escolhido?.id == p.id;
                final unico = itens.length == 1 && qtdServ > 0 ? toDouble(m['preco']) / qtdServ : null;
                return Card(
                  margin: const EdgeInsets.only(top: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: sel ? verdeOk : linhaCor, width: sel ? 2 : 1),
                  ),
                  child: CheckboxListTile(
                    value: sel,
                    activeColor: verdeOk,
                    onChanged: (v) => aoEscolher(v == true ? p : null),
                    title: Text('${m['nome']} — ${brl(toDouble(m['preco']))}', style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text([
                      itens.map((i) => '${toInt(i['qtd'])}x ${i['nome']}').join(' + '),
                      if (unico != null && unico < avulso) 'sai ${brl(unico)} cada (avulso ${brl(avulso)})',
                      if (toInt(m['validadeDias']) > 0) 'validade ${toInt(m['validadeDias'])} dias',
                      'Comprar junto e pagar na barbearia',
                    ].join(' • ')),
                  ),
                );
              }),
          ]),
        );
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
        final docs = s.data!.docs.where((d) => !ocultoDoCliente(d.data())).toList()..sort((a, b) => toDate(a.data()['data'])!.compareTo(toDate(b.data()['data'])!));
        final proximos = docs.where((d) => d.data()['status'] == 'agendado' && toDate(d.data()['data'])!.isAfter(agora)).toList();
        final historico = docs.reversed.where((d) => !proximos.contains(d)).take(30).toList();
        if (docs.isEmpty) return const Vazio('Você ainda não tem horários. Toque em "Agendar".', icone: Icons.event);
        return ListView(children: [
          AvisosRespostas(uid: uid),
          const Secao('Próximos'),
          if (proximos.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nenhum horário marcado.')),
          for (final d in proximos)
            _CartaoHorario(d: d),
          const Secao('Histórico'),
          for (final d in historico)
            ListTile(
              dense: true,
              title: Text('${fmtData(toDate(d.data()['data'])!)} • ${d.data()['servicoNome']}'),
              subtitle: Text('${statusAgendamento[str(d.data()['status'])] ?? 'Pendente'}'
                  '${d.data()['reagendadoEm'] != null ? ' · reagendado' : ''}'
                  '${d.data()['status'] == 'cancelado' && d.data()['canceladoEm'] != null ? ' em ${fmtDataHora(toDate(d.data()['canceladoEm'])!)}' : ''}'
                  '${d.data()['status'] == 'recusado' && str(d.data()['motivoRecusa']).isNotEmpty ? ' — ${d.data()['motivoRecusa']}' : ''}'),
            ),
        ]);
      },
    );
  }
}

class _Perfil extends StatelessWidget {
  final String uid;
  final Map<String, dynamic> dados;
  final VoidCallback? aoVoltar;
  final Map<String, String> barbearias; // id → nome (para "Meus pacotes")
  const _Perfil({required this.uid, required this.dados, this.aoVoltar, this.barbearias = const {}});

  @override
  Widget build(BuildContext context) {
    final nome = TextEditingController(text: str(dados['nome']));
    final tel = TextEditingController(text: str(dados['telefone']));
    return ListView(padding: paddingFormulario(context), children: [
      const ItemTema(),
      Text(str(dados['email']), style: TextStyle(color: textoSuave)),
      espaco,
      TextField(controller: nome, textCapitalization: TextCapitalization.words, decoration: rotulo('Nome')),
      espaco,
      TextField(controller: tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone / WhatsApp')),
      espaco,
      ItemLembretes(uid: uid, dados: dados),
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
      if (aoVoltar != null) ...[
        OutlinedButton.icon(
          onPressed: aoVoltar,
          icon: const Icon(Icons.storefront),
          label: const Text('Ver todas as barbearias'),
        ),
        const SizedBox(height: 8),
      ],
      const ItensConta(),
      const SizedBox(height: 16),
      BotoesSairExcluir(dados: dados),
      const SizedBox(height: 16),
      Text('O app BarberBills é grátis para clientes.', textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
    ]);
  }
}


/// "Meus pacotes" do cliente: os pacotes de cada barbearia, ligados ao login do app e ao e-mail do cadastro,
/// com os créditos comprados, usados e disponíveis por serviço, a validade e a situação.
class MeusPacotesCliente extends StatelessWidget {
  final String uid;
  final Map<String, String> barbearias;
  final bool mostrarVazio; // aba "Pacotes": avisa quando ainda não há nenhum
  const MeusPacotesCliente({super.key, required this.uid, required this.barbearias, this.mostrarVazio = false});

  @override
  Widget build(BuildContext context) {
    final email = str(auth.currentUser?.email).trim().toLowerCase();
    final ref = <String, Stream<List<Doc>>>{for (final e in barbearias.entries) e.key: _pacotes(e.key, email)};
    return StreamBuilder<Map<String, List<Doc>>>(
      stream: _juntar(ref),
      builder: (c, s) {
        final porBarb = s.data ?? const <String, List<Doc>>{};
        final temAlgum = porBarb.values.any((l) => l.isNotEmpty);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (mostrarVazio && s.hasData && !temAlgum)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Vazio('Você ainda não tem pacotes. Quando comprar um pacote numa barbearia, os créditos aparecem aqui.',
                  icone: Icons.card_giftcard),
            ),
          for (final e in barbearias.entries)
            if ((porBarb[e.key] ?? const []).isNotEmpty) ...[
              Secao('Meus pacotes — ${e.value.isEmpty ? 'barbearia' : e.value}'),
              for (final d in porBarb[e.key]!) _CartaoMeuPacote(v: d.data()),
            ],
        ]);
      },
    );
  }

  /// Pacotes do cliente numa barbearia: pelo login do app, pelo cadastro (mesmo id) e pelo e-mail.
  Stream<List<Doc>> _pacotes(String bid, String email) {
    final c = db.collection('barbearias').doc(bid).collection('pacotes_vendidos');
    final fontes = <Stream<List<Doc>>>[
      c.where('clienteUid', isEqualTo: uid).snapshots().map((q) => q.docs),
      c.where('clienteId', isEqualTo: uid).snapshots().map((q) => q.docs),
      if (email.isNotEmpty) c.where('clienteEmail', isEqualTo: email).snapshots().map((q) => q.docs),
    ];
    return _juntar({for (var k = 0; k < fontes.length; k++) '$k': fontes[k].handleError((_) {})}).map((m) {
      final porId = <String, Doc>{for (final l in m.values) for (final d in l) d.id: d};
      return porId.values.where((d) => d.data()['status'] != 'cancelado').toList()
        ..sort((a, b) {
          int ordem(Map<String, dynamic> v) => v['status'] == 'pendente' ? 0 : (PacotesService.encerrado(v) ? 2 : 1);
          final o = ordem(a.data()).compareTo(ordem(b.data()));
          if (o != 0) return o;
          final da = toDate(a.data()['pagoEm'] ?? a.data()['vendidoEm'] ?? a.data()['pedidoEm']) ?? DateTime(2000);
          final dbb = toDate(b.data()['pagoEm'] ?? b.data()['vendidoEm'] ?? b.data()['pedidoEm']) ?? DateTime(2000);
          return dbb.compareTo(da);
        });
    });
  }
}

/// Junta vários streams num mapa com o último valor de cada um (emite quando qualquer um muda).
Stream<Map<String, T>> _juntar<T>(Map<String, Stream<T>> fontes) {
  if (fontes.isEmpty) return Stream.value(<String, T>{});
  final atual = <String, T>{};
  late final StreamController<Map<String, T>> ctrl;
  final subs = <StreamSubscription<T>>[];
  ctrl = StreamController<Map<String, T>>(
    onListen: () {
      for (final e in fontes.entries) {
        subs.add(e.value.listen((v) {
          atual[e.key] = v;
          ctrl.add(Map.of(atual));
        }, onError: (_) {}));
      }
    },
    onCancel: () async {
      for (final s in subs) {
        await s.cancel();
      }
    },
  );
  return ctrl.stream;
}

class _CartaoMeuPacote extends StatelessWidget {
  final Map<String, dynamic> v;
  const _CartaoMeuPacote({required this.v});
  @override
  Widget build(BuildContext context) {
    final pend = v['status'] == 'pendente';
    final enc = !pend && PacotesService.encerrado(v);
    final total = PacotesService.creditosTotais(v);
    final disp = pend ? 0 : PacotesService.saldo(v);
    final usados = pend ? 0 : (total - disp).clamp(0, total);
    final comprado = toDate(v['pagoEm'] ?? v['vendidoEm'] ?? v['pedidoEm']);
    final validade = toDate(v['validadeAte']);
    final cor = pend ? laranja : (enc ? textoSuave : verdeOk);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(pend ? Icons.hourglass_top : Icons.confirmation_number_outlined, color: cor),
            const SizedBox(width: 8),
            Expanded(child: Text(str(v['pacoteNome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: cor.withAlpha(30), borderRadius: BorderRadius.circular(12)),
              child: Text(PacotesService.statusTexto(v), style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 6),
          Text([
            if (comprado != null) '${pend ? 'Pedido em' : 'Comprado em'} ${fmtData(comprado)}',
            if (validade != null && !pend) 'vale até ${fmtData(validade)}',
            if (toDouble(v['valorVenda']) > 0) brl(toDouble(v['valorVenda'])),
          ].join(' · '), style: TextStyle(color: textoSuave, fontSize: 12.5)),
          if (pend)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Pague na barbearia para liberar os $total crédito(s).', style: const TextStyle(color: laranja, fontWeight: FontWeight.w600)),
            )
          else ...[
            const SizedBox(height: 8),
            Row(children: [
              _Numero('Comprados', '$total'),
              _Numero('Usados', '$usados'),
              _Numero('Disponíveis', '$disp', cor: disp > 0 ? verdeOk : null),
            ]),
            const SizedBox(height: 6),
            for (final it in PacotesService.itensDe(v))
              Text('• ${str(it['nome'])}: ${(toInt(it['qtd']) - toInt(it['usados'])).clamp(0, toInt(it['qtd']))} de ${toInt(it['qtd'])} disponíveis',
                  style: const TextStyle(fontSize: 13)),
          ],
        ]),
      ),
    );
  }
}

class _Numero extends StatelessWidget {
  final String rotulo, valor;
  final Color? cor;
  const _Numero(this.rotulo, this.valor, {this.cor});
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text(valor, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: cor)),
          Text(rotulo, style: TextStyle(color: textoSuave, fontSize: 11.5)),
        ]),
      );
}

/// Serviços com preço da barbearia, lado a lado (estilo cardápio): tocar no preço já começa o agendamento.
class ServicosPrecos extends StatelessWidget {
  final String bid;
  final ValueChanged<String> aoEscolher;
  const ServicosPrecos({super.key, required this.bid, required this.aoEscolher});
  static final _cache = <String, Future<List<Doc>>>{};

  Future<List<Doc>> _carregar() async {
    final q = await db.collection('barbearias').doc(bid).collection('servicos').limit(30).get();
    final l = q.docs.where((d) => d.data()['ativo'] != false && str(d.data()['nome']).isNotEmpty).toList()
      ..sort((a, b) => toDouble(a.data()['preco']).compareTo(toDouble(b.data()['preco'])));
    return l;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Doc>>(
        future: _cache.putIfAbsent(bid, _carregar),
        builder: (c, s) {
          final l = s.data ?? const <Doc>[];
          if (l.isEmpty) return const SizedBox(height: 4);
          return SizedBox(
            height: 74,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              itemCount: l.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (c, i) {
                final m = l[i].data();
                return Material(
                  color: superficie2,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => aoEscolher(l[i].id),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 110, maxWidth: 170),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(str(m['nome']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(brl(toDouble(m['preco'])), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5, color: douradoTexto)),
                      ]),
                    ),
                  ),
                );
              },
            ),
          );
        },
      );
}

/// Histórico completo do cliente em todas as barbearias onde já agendou (lido do banco).
class HistoricoClientePage extends StatefulWidget {
  final String uid;
  final Map<String, String> barbearias; // id → nome
  final bool embutido; // dentro da aba "Horários" (sem barra de título própria)
  const HistoricoClientePage({super.key, required this.uid, required this.barbearias, this.embutido = false});
  @override
  State<HistoricoClientePage> createState() => _HistoricoClientePageState();
}

class _HistoricoClientePageState extends State<HistoricoClientePage> {
  String get uid => widget.uid;
  Map<String, String> get barbearias => widget.barbearias;
  late final Future<List<(String, Map<String, dynamic>)>> _futuro = _carregar();
  final _notas = <String, int>{}; // agendamentoId → nota que o cliente já deu

  Future<void> _avaliar(String bid, Map<String, dynamic> m) async {
    final id = str(m['_id']);
    final r = await pedirAvaliacao(context, '${str(m['servicoNome'])} com ${str(m['profissionalNome'])} · ${barbearias[bid] ?? ''}');
    if (r == null || !mounted) return;
    try {
      await Avaliacoes.enviar(
        bid: bid,
        agendamentoId: id,
        uid: uid,
        clienteNome: str(auth.currentUser?.displayName),
        profissionalId: str(m['profissionalId']),
        nota: r.$1,
        comentario: r.$2,
      );
      if (!mounted) return;
      setState(() => _notas[id] = r.$1);
      aviso(context, 'Obrigado pela avaliação!');
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível enviar a avaliação: $e');
    }
  }

  Future<List<(String, Map<String, dynamic>)>> _carregar() async {
    final out = <(String, Map<String, dynamic>)>[];
    await Future.wait(barbearias.keys.map((bid) async {
      try {
        final q = await db.collection('barbearias').doc(bid).collection('agendamentos').where('clienteUid', isEqualTo: uid).get();
        for (final d in q.docs) {
          out.add((bid, {...d.data(), '_id': d.id}));
        }
        _notas.addAll(await Avaliacoes.minhas(bid, uid));
      } catch (_) {}
    }));
    out.sort((a, b) => (toDate(b.$2['data']) ?? DateTime(2000)).compareTo(toDate(a.$2['data']) ?? DateTime(2000)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final corpo = FutureBuilder<List<(String, Map<String, dynamic>)>>(
        future: _futuro,
        builder: (c, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final agora = DateTime.now();
          final todos = s.data!.where((e) => e.$2['tipo'] != 'bloqueio' && !ocultoDoCliente(e.$2)).toList();
          if (todos.isEmpty) return const Vazio('Você ainda não tem agendamentos.', icone: Icons.event);
          final futuros = todos.where((e) => e.$2['status'] == 'agendado' && (toDate(e.$2['data'])?.isAfter(agora) ?? false)).toList().reversed.toList();
          final passados = todos.where((e) => !futuros.contains(e)).toList();
          Widget linha((String, Map<String, dynamic>) e) {
            final m = e.$2;
            final quando = toDate(m['data'])!;
            final st = switch (str(m['status'])) {
              'concluido' => ('Concluído', verdeOk),
              'cancelado' => ('Cancelado', vermelho),
              'recusado' => ('Recusado', vermelho),
              _ => quando.isAfter(agora)
                  ? (aguardandoResposta(m, agora) ? 'Aguardando confirmação' : 'Confirmado', douradoTexto)
                  : ('Não concluído', textoSuave),
            };
            final concluido = str(m['status']) == 'concluido';
            final minhaNota = _notas[str(m['_id'])];
            return Card(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ListTile(
                  title: Text('${fmtData(quando)} às ${fmtHora(quando)} · ${barbearias[e.$1] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${str(m['servicoNome'])} com ${str(m['profissionalNome'])}'),
                  trailing: Text(st.$1, style: TextStyle(color: st.$2, fontWeight: FontWeight.w700, fontSize: 12)),
                ),
                if (concluido)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: minhaNota != null
                        ? Row(children: [
                            Text('Sua avaliação: ', style: TextStyle(color: textoSuave, fontSize: 12.5)),
                            for (var i = 1; i <= 5; i++)
                              Icon(i <= minhaNota ? Icons.star_rounded : Icons.star_outline_rounded, size: 18, color: const Color(0xFFFFB020)),
                          ])
                        : Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: () => _avaliar(e.$1, m),
                              icon: const Icon(Icons.star_outline_rounded, size: 18),
                              label: const Text('Avaliar atendimento'),
                            ),
                          ),
                  ),
              ]),
            );
          }

          // Aba "Agendamentos": só os 5 últimos (do mais novo para o mais antigo); o resto em "Ver todos"
          if (widget.embutido) {
            return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              const Secao('Últimos 5 agendamentos'),
              for (final e in todos.take(5)) linha(e),
              if (todos.length > 5)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HistoricoClientePage(uid: uid, barbearias: barbearias))),
                    icon: const Icon(Icons.history),
                    label: Text('Ver todos (${todos.length})'),
                  ),
                ),
            ]);
          }
          return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            Secao('Próximos (${futuros.length})'),
            if (futuros.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nenhum horário marcado.')),
            for (final e in futuros) linha(e),
            Secao('Realizados e anteriores (${passados.length})'),
            for (final e in passados) linha(e),
          ]);
        },
      );
    if (widget.embutido) return corpo;
    return Scaffold(appBar: AppBar(title: const Text('Meus agendamentos')), body: corpo);
  }
}


/// Próximo horário do cliente com Reagendar e Cancelar (respeitando a antecedência da barbearia).
class _CartaoHorario extends StatelessWidget {
  final Doc d;
  const _CartaoHorario({required this.d});
  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final m = d.data();
    final ini = toDate(m['data'])!;
    final limite = ini.subtract(Duration(hours: cfg.antecedenciaCancelHoras));
    final pode = DateTime.now().isBefore(limite);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${fmtData(ini)} às ${fmtHora(ini)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text('${m['servicoNome']} com ${m['profissionalNome']} · ${toInt(m['duracaoMin'])} min'),
          Text(m['confirmado'] == true ? 'Aceito por ${str(m['profissionalNome']).split(' ').first}' : 'Aguardando ${str(m['profissionalNome']).split(' ').first} aceitar',
              style: TextStyle(color: m['confirmado'] == true ? verdeOk : douradoTexto, fontWeight: FontWeight.w600, fontSize: 13)),
          FaixaPagamentoCliente(agendamentoId: d.id, ag: m),
          if (!pode)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Para alterar com menos de ${cfg.antecedenciaCancelHoras}h, fale com a barbearia.',
                  style: TextStyle(color: textoSuave, fontSize: 12.5)),
            ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton.icon(
              onPressed: !pode
                  ? null
                  : () => Navigator.push(context, MaterialPageRoute(builder: (_) => ConfigScope(config: cfg, child: ReagendarClientePage(ag: d)))),
              icon: const Icon(Icons.edit_calendar, size: 18),
              label: const Text('Reagendar'),
            ),
            TextButton.icon(
              onPressed: !pode
                  ? null
                  : () async {
                      if (!await confirmar(context, 'Cancelar o horário de ${fmtData(ini)} às ${fmtHora(ini)}?${agendamentoPago(m) ? '\nO valor pago pelo app volta para você automaticamente.' : ''}', ok: 'Cancelar horário')) return;
                      try {
                        await AgendaService.cancelar(d.id, por: 'cliente');
                        if (context.mounted) aviso(context, 'Horário cancelado.');
                      } catch (e) {
                        if (context.mounted) aviso(context, '$e');
                      }
                    },
              icon: const Icon(Icons.event_busy, size: 18, color: vermelho),
              label: const Text('Cancelar', style: TextStyle(color: vermelho)),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Reagendamento pelo cliente: nova data → só horários realmente livres → confirmar. Atualiza o mesmo agendamento.
class ReagendarClientePage extends StatefulWidget {
  final Doc ag;
  const ReagendarClientePage({super.key, required this.ag});
  @override
  State<ReagendarClientePage> createState() => _ReagendarClientePageState();
}

class _ReagendarClientePageState extends State<ReagendarClientePage> {
  late final m = widget.ag.data();
  late DateTime _dia = inicioDia(toDate(m['data'])!.isBefore(DateTime.now()) ? DateTime.now() : toDate(m['data'])!);
  DateTime? _hora;
  bool _salvando = false;

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final dur = toDate(m['fim'])!.difference(toDate(m['data'])!).inMinutes;
    final hoje = inicioDia(DateTime.now());
    final dias = [for (var i = 0; i < 30; i++) hoje.add(Duration(days: i))].where((d) => cfg.dias.contains(d.weekday)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Reagendar')),
      body: ListView(padding: paddingFormulario(context), children: [
        Text('${m['servicoNome']} com ${m['profissionalNome']} · $dur min', style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('Horário atual: ${fmtData(toDate(m['data'])!)} às ${fmtHora(toDate(m['data'])!)}', style: TextStyle(color: textoSuave)),
        const SizedBox(height: 16),
        const Text('1. Escolha a nova data', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        SizedBox(
          height: 66,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final d in dias)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('${fmtDiaSemana(d)}\n${d.day}/${d.month}', textAlign: TextAlign.center),
                  selected: mesmoDia(d, _dia),
                  onSelected: (_) => setState(() {
                    _dia = d;
                    _hora = null;
                  }),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 16),
        const Text('2. Escolha um horário livre', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        SeletorHorario(
          key: ValueKey('r_${_dia.toIso8601String()}'),
          profissionalId: str(m['profissionalId']),
          dia: _dia,
          duracaoMin: dur,
          selecionado: _hora,
          ignorarId: widget.ag.id,
          onSelect: (h) => setState(() => _hora = h),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _hora == null || _salvando
              ? null
              : () async {
                  setState(() => _salvando = true);
                  try {
                    await AgendaService.reagendar(widget.ag, inicio: _hora!, por: 'cliente');
                    if (!context.mounted) return;
                    aviso(context, 'Reagendado para ${fmtData(_hora!)} às ${fmtHora(_hora!)}.');
                    Navigator.pop(context);
                  } catch (e) {
                    if (context.mounted) aviso(context, '$e');
                    setState(() => _salvando = false);
                  }
                },
          child: Text(_hora == null ? 'Escolha um horário' : '3. Confirmar ${fmtData(_hora!)} às ${fmtHora(_hora!)}'),
        ),
      ]),
    );
  }
}


/// Avisos ao cliente: o barbeiro aceitou ou recusou o agendamento. Some quando o cliente toca em "Ok".
class AvisosRespostas extends StatelessWidget {
  final String uid;
  final bool todasBarbearias; // na lista "Minhas barbearias": avisos de qualquer barbearia
  const AvisosRespostas({super.key, required this.uid, this.todasBarbearias = false});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: (todasBarbearias ? db.collectionGroup('agendamentos') : col('agendamentos'))
          .where('clienteUid', isEqualTo: uid)
          .where('avisoCliente', isEqualTo: true)
          .snapshots(),
      builder: (c, s) {
        final docs = (s.data?.docs ?? <Doc>[]).where((d) => !ocultoDoCliente(d.data())).toList();
        if (docs.isEmpty) return const SizedBox();
        return Column(children: [
          for (final d in docs)
            Builder(builder: (context) {
              final m = d.data();
              final aceito = m['resposta'] == 'aceito';
              final quando = toDate(m['data'])!;
              final barbeiro = str(m['profissionalNome']).split(' ').first;
              return Container(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
                decoration: BoxDecoration(
                  color: aceito ? tintVerde : tintVermelho,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: aceito ? verdeOk : vermelho),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(aceito ? Icons.check_circle : Icons.cancel, color: aceito ? verdeOk : vermelho),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(aceito ? '$barbeiro aceitou seu horário!' : '$barbeiro não pôde aceitar seu horário',
                          style: TextStyle(fontWeight: FontWeight.w800, color: aceito ? verdeOk : vermelho)),
                      Text('${str(m['servicoNome'])} · ${fmtDiaSemana(quando)} ${fmtData(quando)} às ${fmtHora(quando)}'),
                      if (!aceito)
                        Text(
                          '${str(m['motivoRecusa']).isEmpty ? '' : 'Motivo: ${m['motivoRecusa']}. '}O horário foi liberado — agende outro quando quiser.',
                          style: TextStyle(color: textoSuave, fontSize: 13),
                        ),
                    ]),
                  ),
                  TextButton(
                    onPressed: () => d.reference.update({'avisoCliente': false}).catchError((_) {}),
                    child: const Text('Ok'),
                  ),
                ]),
              );
            }),
        ]);
      },
    );
  }
}

/// Login anônimo (demonstração) não recebe notificações.
bool get emDemonstracaoCliente => auth.currentUser?.isAnonymous == true;

/// Pacotes à venda, em destaque logo no início da barbearia (celular, tablet e computador):
/// o que vem no pacote, preço, quanto economiza em relação aos serviços avulsos e validade.
/// "Comprar (pagar na barbearia)" cria o pedido pendente; a barbearia marca como pago e libera os créditos.
/// Mostra também os créditos que o cliente já tem.
class VitrinePacotes extends StatelessWidget {
  final String uid;
  final String nome;
  const VitrinePacotes({super.key, required this.uid, required this.nome});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('pacotes').snapshots(),
      builder: (c, sp) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('servicos').snapshots(),
        builder: (c, ss) {
          final pacotes = (sp.data?.docs ?? <Doc>[]).where((d) => d.data()['ativo'] != false).toList()
            ..sort((a, b) => toDouble(a.data()['preco']).compareTo(toDouble(b.data()['preco'])));
          final precos = {for (final d in ss.data?.docs ?? <Doc>[]) d.id: toDouble(d.data()['preco'])};
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _MeusCreditos(uid: uid),
            if (pacotes.isNotEmpty) ...[
              const Secao('Pacotes à venda'),
              SizedBox(
                height: 236,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: pacotes.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (c, i) => _cartao(context, pacotes[i], precos),
                ),
              ),
            ],
          ]);
        },
      ),
    );
  }

  Widget _cartao(BuildContext context, Doc d, Map<String, double> precos) {
    final m = d.data();
    final preco = toDouble(m['preco']);
    final itens = ((m['itens'] as List?) ?? []).whereType<Map>().toList();
    final avulso = itens.fold<double>(0, (a, e) => a + toInt(e['qtd']) * (precos[str(e['servicoId'])] ?? 0));
    final economia = avulso - preco;
    final dias = toInt(m['validadeDias']);
    final cor = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: 250,
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: cor.withAlpha(90))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.card_giftcard, color: cor),
              const SizedBox(width: 8),
              Expanded(child: Text(str(m['nome']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
            ]),
            const SizedBox(height: 6),
            Text(itens.map((e) => '${toInt(e['qtd'])}x ${e['nome']}').join(' + '), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoMedio, fontSize: 13)),
            if (dias > 0) Text('Validade: $dias dias', style: TextStyle(color: textoSuave, fontSize: 12.5)),
            const Spacer(),
            if (economia > 0.009)
              Text('De ${brl(avulso)} • economize ${brl(economia)}', style: const TextStyle(color: Color(0xFF1E9E4A), fontWeight: FontWeight.w700, fontSize: 12.5)),
            Text(brl(preco), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22)),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () async {
                  if (!await confirmar(context, 'Comprar o pacote "${m['nome']}" por ${brl(preco)}?\n\nVocê paga na barbearia. Assim que ela confirmar o pagamento, os créditos aparecem aqui e são usados nos seus agendamentos.', ok: 'Comprar')) return;
                  try {
                    await PacotesService.pedirPeloApp(bid: barbeariaId, pacote: d, clienteUid: uid, clienteNome: nome);
                    try {
                      await enviarMensagem(clienteUid: uid, clienteNome: nome, souAdmin: false, texto: 'Olá! Comprei o pacote "${m['nome']}" (${brl(preco)}) pelo app e vou pagar aí na barbearia.');
                    } catch (_) {}
                    if (context.mounted) aviso(context, 'Pacote reservado! Pague na barbearia para liberar os créditos.');
                  } catch (e) {
                    if (context.mounted) aviso(context, 'Não foi possível pedir o pacote: $e');
                  }
                },
                child: const Text('Comprar (pagar na barbearia)'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Créditos de pacotes do cliente nesta barbearia (saldo por serviço e validade).
class _MeusCreditos extends StatelessWidget {
  final String uid;
  const _MeusCreditos({required this.uid});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: PacotesService.vendas.where('clienteUid', isEqualTo: uid).snapshots(),
      builder: (c, s) {
        final meus = (s.data?.docs ?? <Doc>[]).where((d) => PacotesService.utilizavel(d.data())).toList();
        final pend = (s.data?.docs ?? <Doc>[]).where((d) => d.data()['status'] == 'pendente').toList();
        if (meus.isEmpty && pend.isEmpty) return const SizedBox();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Secao('Seus créditos'),
          for (final d in pend)
            Card(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              color: laranja.withAlpha(25),
              child: ListTile(
                leading: const Icon(Icons.hourglass_top, color: laranja),
                title: Text('${d.data()['pacoteNome']} — aguardando pagamento', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('Pague ${brl(toDouble(d.data()['valorVenda']))} na barbearia. Os créditos ficam disponíveis assim que ela confirmar.'),
                trailing: TextButton(
                  onPressed: () async {
                    if (await confirmar(context, 'Cancelar o pedido do pacote "${d.data()['pacoteNome']}"?', ok: 'Cancelar pedido')) {
                      await PacotesService.cancelarPedido(d.reference);
                    }
                  },
                  child: const Text('Cancelar'),
                ),
              ),
            ),
          for (final d in meus)
            Card(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: ListTile(
                leading: const Icon(Icons.confirmation_number_outlined, color: Color(0xFF1E9E4A)),
                title: Text('${d.data()['pacoteNome']} — ${PacotesService.saldo(d.data())} de ${PacotesService.creditosTotais(d.data())}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(PacotesService.resumoSaldo(d.data()) +
                    (toDate(d.data()['validadeAte']) != null ? '\nVale até ${fmtData(toDate(d.data()['validadeAte'])!)}' : '')),
              ),
            ),
        ]);
      },
    );
  }
}
