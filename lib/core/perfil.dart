import 'package:cloud_firestore/cloud_firestore.dart' show SetOptions;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'navegar_stub.dart' if (dart.library.js_interop) 'navegar_web.dart';
import 'util.dart' show auth, configRef, usersRef;
import 'widgets.dart';

/// Perfil escolhido no menu de entrada do app único: barbearia, barbeiro ou cliente.
enum Perfil { barbearia, barbeiro, cliente }

/// Perfil em uso. Fica salvo no aparelho e na conta: quem escolheu no cadastro entra sempre nele.
/// null = ainda não sabe (mostra a tela de entrar, ou descobre pela conta depois do login).
final perfilAtual = ValueNotifier<Perfil?>(null);

/// Perfil escolhido nos cartões da aba "Entrar": vale para este login (e fica gravado na conta).
/// null = entra no perfil que já está gravado na conta.
Perfil? perfilPedidoNoLogin;

/// true = a pessoa tocou em "Trocar perfil" no menu: mostra a escolha Cliente / Barbearia / Profissional.
final trocandoPerfil = ValueNotifier<bool>(false);

/// Como o perfil fica gravado na conta: 'cliente', 'barbearia' ou 'profissional'.
String nomePerfilConta(Perfil p) => switch (p) {
      Perfil.cliente => 'cliente',
      Perfil.barbearia => 'barbearia',
      Perfil.barbeiro => 'profissional',
    };

/// Perfil gravado na conta ('pro' é o nome antigo de Barbearia). null = não gravado.
Perfil? perfilDaConta(String v) => switch (v) {
      'cliente' => Perfil.cliente,
      'barbearia' || 'pro' => Perfil.barbearia,
      'profissional' => Perfil.barbeiro,
      _ => null,
    };

const _chave = 'perfil_escolhido';
const _chaveTema = 'tema_escuro_v2'; // v2: o escuro virou o padrão (vale para todos uma vez)

/// Lê o tema salvo (claro é o padrão) e as cores escolhidas pela pessoa.
Future<void> carregarTema() async {
  try {
    final p = await SharedPreferences.getInstance();
    // visual BarberBills: escuro por padrão (quem escolheu o claro depois disso continua no claro)
    temaEscuro.value = p.getBool(_chaveTema) ?? true;
    final d = p.getInt('cor_destaque'), sec = p.getInt('cor_secundaria');
    // cores escolhidas antes do padrão preto e vermelho (versão 5) são descartadas uma vez
    if (d != null && sec != null && p.getInt('cor_versao') == 5) coresUsuario.value = CoresUsuario(Color(d), Color(sec), p.getInt('cor_mescla') ?? 1);
  } catch (_) {}
}

/// Salva (ou apaga, com null) as cores escolhidas neste aparelho.
Future<void> salvarCores(CoresUsuario? c) async {
  // guarda já como o valor de 32 bits (igual ao que volta do banco)
  if (c != null) c = CoresUsuario(Color(c.destaque.toARGB32()), Color(c.secundaria.toARGB32()), c.mescla);
  coresUsuario.value = c;
  try {
    final p = await SharedPreferences.getInstance();
    if (c == null) {
      await p.remove('cor_destaque');
      await p.remove('cor_secundaria');
      await p.remove('cor_mescla');
    } else {
      await p.setInt('cor_destaque', c.destaque.toARGB32());
      await p.setInt('cor_secundaria', c.secundaria.toARGB32());
      await p.setInt('cor_mescla', c.mescla);
      await p.setInt('cor_versao', 5);
    }
  } catch (_) {}
}

Future<void> alternarTema() async {
  temaEscuro.value = !temaEscuro.value;
  try {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_chaveTema, temaEscuro.value);
  } catch (_) {}
}

/// Botão sol/lua para trocar entre tema claro e escuro.
class BotaoTema extends StatelessWidget {
  final Color? cor;
  const BotaoTema({super.key, this.cor});
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: temaEscuro.value ? 'Usar tema claro' : 'Usar tema escuro',
        icon: Icon(temaEscuro.value ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: cor),
        onPressed: alternarTema,
      );
}

Future<void> definirTema(bool escuro) async {
  if (temaEscuro.value != escuro) await alternarTema();
}

/// Item de menu "Aparência": escolha entre Escuro e Claro; com [comCores], logo abaixo "Cores do app".
class ItemTema extends StatelessWidget {
  final bool comCores;
  const ItemTema({super.key, this.comCores = true});
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(temaEscuro.value ? Icons.dark_mode : Icons.light_mode, color: douradoTexto),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Aparência', style: TextStyle(fontWeight: FontWeight.w700)),
                    Text('Escolha o tema escuro ou claro • fica salvo neste aparelho', style: TextStyle(fontSize: 12.5)),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, icon: Icon(Icons.dark_mode_outlined), label: Text('Escuro')),
                    ButtonSegment(value: false, icon: Icon(Icons.light_mode_outlined), label: Text('Claro')),
                  ],
                  selected: {temaEscuro.value},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => definirTema(v.first),
                ),
              ),
            ]),
          ),
        ),
        if (comCores)
        Card(
          child: ListTile(
            leading: Icon(Icons.palette_outlined, color: douradoTexto),
            title: const Text('Cores do app', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(coresUsuario.value == null ? 'Padrão (preto e vermelho) • toque para personalizar' : 'Personalizadas • toque para mudar'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(radius: 9, backgroundColor: dourado),
              const SizedBox(width: 4),
              CircleAvatar(radius: 9, backgroundColor: corSecundaria),
              const Icon(Icons.chevron_right),
            ]),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CoresPage())),
          ),
        ),
      ]);
}

/// Personalizar as cores: combinações prontas ou montar a sua (destaque + secundária + mistura no fundo).
class CoresPage extends StatefulWidget {
  const CoresPage({super.key});
  @override
  State<CoresPage> createState() => _CoresPageState();
}

class _CoresPageState extends State<CoresPage> {
  late Color _destaque = coresUsuario.value?.destaque ?? esquemasCores.first.$2;
  late Color _secundaria = coresUsuario.value?.secundaria ?? esquemasCores.first.$3;
  late int _mescla = coresUsuario.value?.mescla ?? 1;
  double _tom = -1; // tom livre (0–360) da cor de destaque; -1 = nenhum

  bool _mudou = false;
  @override
  void initState() {
    super.initState();
    editandoCores = true;
  }

  void _aplicar() {
    _mudou = true;
    salvarCores(CoresUsuario(_destaque, _secundaria, _mescla));
    _salvarNaEmpresa({'d': _destaque.toARGB32(), 's': _secundaria.toARGB32(), 'm': _mescla, 'v': 5});
  }

  /// Dono da barbearia: as cores ficam gravadas na empresa (valem em todos os aparelhos dele).
  void _salvarNaEmpresa(Map<String, dynamic>? cores) {
    if (!mounted) return;
    final cfg = ConfigScope.of(context);
    if (!cfg.existe || cfg.donoUid == null || cfg.donoUid != auth.currentUser?.uid) return;
    configRef.update({'coresApp': cores}).catchError((_) {});
  }

  @override
  void dispose() {
    editandoCores = false;
    // ao sair, remonta as telas para todas pegarem as cores novas
    if (_mudou) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        remontouCoresEm = DateTime.now();
        versaoCores.value++;
      });
    }
    super.dispose();
  }

  Widget _bolinha(Color c, bool sel, VoidCallback onTap, {double tam = 40}) => InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: tam,
          height: tam,
          decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            border: Border.all(color: sel ? textoApp : linhaCor, width: sel ? 3 : 1),
          ),
          child: sel ? Icon(Icons.check, size: 18, color: c.computeLuminance() > .4 ? Colors.black : Colors.white) : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sobre = _destaque.computeLuminance() > .40 ? const Color(0xFF111111) : Colors.white;
    return Scaffold(
      // no computador abre dentro do menu lateral, que já mostra o título
      appBar: (ModalRoute.of(context)?.canPop ?? false) ? AppBar(title: const Text('Cores do app')) : null,
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // tema claro ou escuro
        Card(
          margin: const EdgeInsets.only(bottom: 14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(temaEscuro.value ? Icons.dark_mode : Icons.light_mode, color: douradoTexto),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Tema do app', style: TextStyle(fontWeight: FontWeight.w700)),
                    Text('Fundo escuro ou claro • fica salvo neste aparelho', style: TextStyle(fontSize: 12.5)),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, icon: Icon(Icons.dark_mode_outlined), label: Text('Escuro')),
                    ButtonSegment(value: false, icon: Icon(Icons.light_mode_outlined), label: Text('Claro')),
                  ],
                  selected: {temaEscuro.value},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) async {
                    await definirTema(v.first);
                    _mudou = true;
                    if (mounted) setState(() {});
                  },
                ),
              ),
            ]),
          ),
        ),
        // prévia
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(colors: [misturar(_secundaria, _destaque, .18), misturar(_secundaria, Colors.black, .3)]),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Prévia', style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 6),
            const Text('Barbearia Exemplo', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _destaque, foregroundColor: sobre),
                onPressed: () {},
                child: const Text('Agendar'),
              ),
              const SizedBox(width: 10),
              Chip(label: const Text('Hoje'), backgroundColor: _destaque.withValues(alpha: .18), labelStyle: TextStyle(color: _destaque, fontWeight: FontWeight.w700), side: BorderSide(color: _destaque)),
            ]),
          ]),
        ),
        const SizedBox(height: 20),
        const Text('Combinações prontas', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in esquemasCores)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() {
                _destaque = e.$2;
                _secundaria = e.$3;
                _tom = -1;
                _aplicar();
              }),
              child: Container(
                width: 160,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: superficie,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _destaque == e.$2 && _secundaria == e.$3 ? textoApp : linhaCor, width: _destaque == e.$2 && _secundaria == e.$3 ? 2 : 1),
                ),
                child: Row(children: [
                  SizedBox(
                    width: 34,
                    height: 22,
                    child: Stack(children: [
                      Positioned(left: 0, child: CircleAvatar(radius: 11, backgroundColor: e.$3)),
                      Positioned(left: 12, child: CircleAvatar(radius: 11, backgroundColor: e.$2)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(e.$1, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                ]),
              ),
            ),
        ]),
        const SizedBox(height: 22),
        const Text('Monte a sua', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 4),
        Text('1. Cor de destaque (botões, seleção, ícones)', style: TextStyle(color: textoSuave)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final c in paletaCores)
            _bolinha(c, c == _destaque, () => setState(() {
                  _destaque = c;
                  _tom = -1;
                  _aplicar();
                })),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          const Text('Tom livre'),
          Expanded(
            child: Slider(
              value: _tom < 0 ? HSVColor.fromColor(_destaque).hue : _tom,
              max: 360,
              activeColor: _destaque,
              onChanged: (v) => setState(() {
                _tom = v;
                _destaque = HSVColor.fromAHSV(1, v, .78, .95).toColor();
              }),
              onChangeEnd: (_) => _aplicar(),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Text('2. Cor secundária (menu lateral, cabeçalhos e cartões escuros)', style: TextStyle(color: textoSuave)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final c in paletaCores)
            _bolinha(c, c == _secundaria, () => setState(() {
                  _secundaria = c;
                  _aplicar();
                })),
        ]),
        const SizedBox(height: 18),
        Text('3. Misturar a secundária no fundo das telas', style: TextStyle(color: textoSuave)),
        const SizedBox(height: 6),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Nada')),
            ButtonSegment(value: 1, label: Text('Leve')),
            ButtonSegment(value: 2, label: Text('Média')),
            ButtonSegment(value: 3, label: Text('Forte')),
          ],
          selected: {_mescla},
          onSelectionChanged: (v) => setState(() {
            _mescla = v.first;
            _aplicar();
          }),
        ),
        const SizedBox(height: 22),
        OutlinedButton.icon(
          onPressed: () async {
            _mudou = true;
            await salvarCores(null);
            _salvarNaEmpresa(null);
            if (mounted) {
              setState(() {
                _destaque = esquemasCores.first.$2;
                _secundaria = esquemasCores.first.$3;
                _mescla = 1;
              });
            }
          },
          icon: const Icon(Icons.restart_alt),
          label: const Text('Voltar às cores padrão'),
        ),
        const SizedBox(height: 6),
        Text('As cores ficam salvas neste aparelho e valem para os três perfis (cliente, barbearia e barbeiro).',
            style: TextStyle(color: textoSuave, fontSize: 12)),
      ]),
    );
  }
}

/// Ao abrir o app, volta para o último perfil usado neste aparelho (o login continua salvo).
Future<void> carregarPerfil() async {
  try {
    final p = await SharedPreferences.getInstance();
    final v = p.getString(_chave);
    for (final e in Perfil.values) {
      if (e.name == v) perfilAtual.value = e;
    }
  } catch (_) {}
}

/// Navegador principal do app: ao trocar de perfil, fecha as telas abertas por cima
/// (senão a tela antiga continua na frente e a troca parece não acontecer).
final navegadorRaiz = GlobalKey<NavigatorState>();

/// Escolhe o perfil. Com [perfil] null abre a escolha "Trocar perfil".
/// O perfil escolhido também fica gravado na conta, para valer em qualquer aparelho.
Future<void> escolherPerfil(Perfil? perfil, {bool gravarNaConta = true}) async {
  try {
    navegadorRaiz.currentState?.popUntil((r) => r.isFirst);
  } catch (_) {}
  trocandoPerfil.value = perfil == null;
  perfilAtual.value = perfil;
  try {
    final p = await SharedPreferences.getInstance();
    if (perfil == null) {
      await p.remove(_chave);
    } else {
      await p.setString(_chave, perfil.name);
    }
  } catch (_) {}
  final u = auth.currentUser;
  if (perfil != null && gravarNaConta && u != null && !u.isAnonymous) {
    try {
      await usersRef.doc(u.uid).set({'perfil': nomePerfilConta(perfil)}, SetOptions(merge: true));
    } catch (_) {}
  }
}

/// Como cada perfil aparece: ícone, cor, para quem é e o que tem dentro.
class InfoPerfil {
  final IconData icone;
  final Color cor;
  final String titulo;
  final String quem;
  final List<String> itens;
  const InfoPerfil(this.icone, this.cor, this.titulo, this.quem, this.itens);
}

const infoPerfis = {
  Perfil.cliente: InfoPerfil(Icons.person_outline, Color(0xFF4B5563), 'Cliente', 'Quero marcar meu corte ou barba.',
      ['Encontrar barbearias perto de mim', 'Agendar, remarcar e cancelar horários', 'Grátis']),
  Perfil.barbearia: InfoPerfil(Icons.storefront, Color(0xFFE0161E), 'Barbearia', 'Dono do salão: agenda da equipe, caixa e gestão.',
      ['Agenda da equipe, caixa e financeiro', 'Barbeiros, serviços, produtos e clientes', '30 dias grátis']),
  Perfil.barbeiro: InfoPerfil(Icons.content_cut, Color(0xFF2FAE5D), 'Profissional', 'Barbeiro ou cabeleireiro: atendo em um ou mais salões.',
      ['Minha agenda e meus atendimentos', 'Comissões e aluguel de cadeiras', 'Convite feito pela barbearia']),
};

/// Sai da conta e volta direto para a escolha de perfil (sem ficar na tela de carregando).
Future<void> sairDaConta() async {
  await escolherPerfil(null);
  trocandoPerfil.value = false; // depois de sair, mostra a tela de entrar
  try {
    await auth.signOut();
  } catch (_) {}
  irParaSitePublico();
}

/// No site (navegador), depois de sair leva à página pública https://www.barberbills.com.br/.
/// A página é trocada sem ficar no histórico, então o "voltar" não retorna para a área logada
/// (e a sessão já foi encerrada: qualquer tela protegida pede login de novo). No app do celular não faz nada.
/// Nos testes automáticos (?emulador=1) recarrega o próprio app com ?saiu=1, para não sair para a internet.
void irParaSitePublico() {
  if (!kIsWeb) return;
  final b = Uri.base;
  final destino = b.queryParameters['emulador'] == '1'
      ? b.removeFragment().replace(queryParameters: {...b.queryParameters, 'saiu': '1'}).toString()
      : 'https://www.barberbills.com.br/';
  substituirPagina(destino);
}

/// Menu principal: aparece depois da abertura e pergunta quem é a pessoa.
/// Cada perfil tem cor própria e, ao tocar, pede confirmação antes de entrar.
class EscolhaPerfilPage extends StatelessWidget {
  const EscolhaPerfilPage({super.key});

  // Sem pergunta de confirmação: tocou no perfil, entra.
  Future<void> _confirmar(BuildContext context, Perfil p) => escolherPerfil(p);

  Widget _opcao(BuildContext context, Perfil p) {
    final i = infoPerfis[p]!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: superficie,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _confirmar(context, p),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: i.cor.withAlpha(150), width: 1.6),
            ),
            child: Row(children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: i.cor, borderRadius: BorderRadius.circular(16)),
                child: Icon(i.icone, color: Colors.white, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(i.titulo, style: TextStyle(color: textoApp, fontSize: 18.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(i.quem, style: TextStyle(color: textoSuave, fontSize: 13.5)),
                ]),
              ),
              Icon(Icons.chevron_right, color: i.cor, size: 28),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: gradMarca, begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        child: SafeArea(
          child: Stack(children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Center(child: LogoMarca(largura: 196)),
                    const SizedBox(height: 16),
                    Text('Escolha o seu perfil para acessar', textAlign: TextAlign.center, style: TextStyle(color: textoApp, fontSize: 26, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 6),
                    Text('Cada um abre uma área diferente do app.',
                        textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 15)),
                    const SizedBox(height: 24),
                    _opcao(context, Perfil.cliente),
                    _opcao(context, Perfil.barbearia),
                    _opcao(context, Perfil.barbeiro),
                    const SizedBox(height: 6),
                    Text('Na dúvida? Quem só quer cortar o cabelo é "Cliente".',
                        textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                  ]),
                ),
              ),
            ),
            const Positioned(top: 4, right: 4, child: BotaoTema()),
          ]),
        ),
      ),
    );
  }
}

/// Selo "Você está entrando como ..." mostrado na tela de login, com atalho para trocar.
class SeloPerfil extends StatelessWidget {
  const SeloPerfil({super.key});
  @override
  Widget build(BuildContext context) {
    final p = perfilAtual.value;
    if (p == null) return const SizedBox();
    final i = infoPerfis[p]!;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: i.cor.withAlpha(30), borderRadius: BorderRadius.circular(14), border: Border.all(color: i.cor)),
      child: Row(children: [
        Icon(i.icone, color: i.cor),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: 'Entrando como ', style: TextStyle(color: textoSuave)),
            TextSpan(text: i.titulo.replaceFirst('Sou ', ''), style: TextStyle(color: textoApp, fontWeight: FontWeight.w800)),
          ])),
        ),
        TextButton(onPressed: () => escolherPerfil(null), child: const Text('Trocar')),
      ]),
    );
  }
}

/// Botão "Trocar perfil" usado nas telas de entrada.
class BotaoTrocarPerfil extends StatelessWidget {
  const BotaoTrocarPerfil({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: () => escolherPerfil(null),
        icon: Icon(Icons.swap_horiz, color: textoSuave, size: 18),
        label: Text('Trocar perfil', style: TextStyle(color: textoSuave)),
      );
}

/// "Trocar perfil" em destaque, para a barra de cima de todas as telas principais
/// (cliente, dono de barbearia e barbeiro). Volta para a escolha de perfil.
class BotaoTrocarPerfilDestaque extends StatelessWidget {
  final Color? cor;
  const BotaoTrocarPerfilDestaque({super.key, this.cor});
  @override
  // O perfil fica salvo desde o cadastro: a troca agora fica só no Menu › Trocar perfil.
  Widget build(BuildContext context) => const SizedBox();

}
