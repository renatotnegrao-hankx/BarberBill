import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'util.dart';

/// Temas de cor do app (escolha em Menu › Empresa). Cada barbearia escolhe o seu.
class TemaCor {
  final String nome;
  final Color primaria;
  final Color secundaria;
  final Color grad1;
  final Color grad2;
  const TemaCor(this.nome, this.primaria, this.secundaria, this.grad1, this.grad2);
}

// Dois temas: claro (padrão) e escuro. As cores abaixo mudam conforme o tema escolhido.
/// true = tema escuro. Fica salvo no aparelho (ver perfil.dart).
final temaEscuro = ValueNotifier<bool>(false);
bool get _esc => temaEscuro.value;

/// Cores escolhidas pela pessoa (Menu › Cores do app), salvas no aparelho:
/// destaque (botões, seleção), secundária (menu lateral, cabeçalhos, cartões escuros)
/// e quanto a secundária se mistura no fundo das telas (0 = nada ... 3 = bem visível).
class CoresUsuario {
  final Color destaque, secundaria;
  final int mescla;
  const CoresUsuario(this.destaque, this.secundaria, this.mescla);
}

final coresUsuario = ValueNotifier<CoresUsuario?>(null);

/// Mesmas cores? Compara pelo valor gravado (ARGB 32 bits): uma cor do "tom livre" e a mesma cor relida
/// do banco não podem parecer diferentes — isso remontava as telas e jogava o usuário de volta ao Início.
bool mesmasCores(CoresUsuario? a, CoresUsuario? b) =>
    a != null && b != null && a.destaque.toARGB32() == b.destaque.toARGB32() && a.secundaria.toARGB32() == b.secundaria.toARGB32() && a.mescla == b.mescla;

/// Tela "Cores do app" aberta: as cores mudam ali mesmo; a remontagem fica para quando ela fechar.
bool editandoCores = false;
bool _temaChave = false;

/// Valor do tema usado para remontar as telas: enquanto a tela "Cores do app" está aberta ele não muda
/// (para a pessoa não ser jogada para o início); ao sair dela, as telas são remontadas com o tema novo.
bool get temaDaChave => editandoCores ? _temaChave : (_temaChave = temaEscuro.value);

/// Quando as telas foram remontadas por troca de cores (a tela aberta volta a ser a mesma).
DateTime? remontouCoresEm;

/// Muda ao sair da tela de cores: remonta as telas para todas pegarem as cores novas.
final versaoCores = ValueNotifier<int>(0);

/// Combinações prontas (destaque + secundária).
const esquemasCores = <(String, Color, Color)>[
  ('Preto e vermelho BarberBills (padrão)', Color(0xFFE0161E), Color(0xFF111113)),
  ('Turquesa e oceano', Color(0xFF14B8A6), Color(0xFF0E2A33)),
  ('Vermelho e azul BarberBills', Color(0xFFE3000F), Color(0xFF0A2156)),
  ('Dourado e preto', Color(0xFFF5B014), Color(0xFF16130C)),
  ('Azul e grafite', Color(0xFF2F80ED), Color(0xFF1C2430)),
  ('Verde e floresta', Color(0xFF2FAE5D), Color(0xFF10261A)),
  ('Rosé e vinho', Color(0xFFE0607E), Color(0xFF3A1320)),
  ('Roxo e noite', Color(0xFF9B5DE5), Color(0xFF1E1433)),
  ('Laranja e café', Color(0xFFF08A2A), Color(0xFF2B1B0E)),
  ('Vermelho e carvão', Color(0xFFE5484D), Color(0xFF1F1A1A)),
  ('Prata e chumbo', Color(0xFFB8C0CC), Color(0xFF22262D)),
  ('Champanhe e areia', Color(0xFFD9B26A), Color(0xFF3B3226)),
  ('Rosa e lavanda', Color(0xFFEC6FB2), Color(0xFF2D2140)),
  ('Amarelo e marinho', Color(0xFFFFC83D), Color(0xFF0F1E3A)),
];

/// Paleta para montar a própria combinação.
const paletaCores = <Color>[
  Color(0xFFE3000F), Color(0xFF0A2156), Color(0xFFF5B014), Color(0xFFFFC83D), Color(0xFFD9B26A), Color(0xFFF08A2A), Color(0xFFE5484D), Color(0xFFE0607E),
  Color(0xFFEC6FB2), Color(0xFF9B5DE5), Color(0xFF5B6CFF), Color(0xFF2F80ED), Color(0xFF14B8A6), Color(0xFF2FAE5D),
  Color(0xFF8BC34A), Color(0xFFB8C0CC), Color(0xFF795548), Color(0xFF16130C), Color(0xFF1C2430), Color(0xFF0F1E3A),
  Color(0xFF10261A), Color(0xFF3A1320), Color(0xFF1E1433), Color(0xFF2B1B0E), Color(0xFF0E2A33), Color(0xFF3B3226),
];

Color misturar(Color base, Color tinta, double quanto) => Color.lerp(base, tinta, quanto)!;
double _mescla(double claro, double escuro) {
  final m = coresUsuario.value?.mescla ?? 0;
  return m == 0 ? 0 : (_esc ? escuro : claro) * m;
}

Color get _fundoBase => _esc ? const Color(0xFF0B0B0D) : const Color(0xFFF6F6F7);
Color get fundoApp => misturar(_fundoBase, corSecundaria, _mescla(.035, .09));
Color get superficie => misturar(_esc ? const Color(0xFF17171A) : Colors.white, corSecundaria, _mescla(.012, .07));
Color get superficie2 => misturar(_esc ? const Color(0xFF222226) : const Color(0xFFF0F0F2), corSecundaria, _mescla(.05, .10));
Color get linhaCor => misturar(_esc ? const Color(0xFF2C2C32) : const Color(0xFFE4E4E7), corSecundaria, _mescla(.06, .10));
Color get textoApp => _esc ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
Color get textoSuave => _esc ? const Color(0xFFA1A1AA) : const Color(0xFF6B6B76);
Color get textoMedio => _esc ? const Color(0xFFD4D4D8) : const Color(0xFF3F3F46);
Color get tintVerde => _esc ? const Color(0xFF15301E) : const Color(0xFFE6F6EC);
Color get tintVermelho => _esc ? const Color(0xFF3A1B1D) : const Color(0xFFFDECEC);
Color get tintAmarelo => _esc ? const Color(0xFF3A2D10) : const Color(0xFFFFF4D6);
Color get tintRoxo => _esc ? const Color(0xFF2E1A35) : const Color(0xFFF3E8FA);
Color get tintAzul => _esc ? const Color(0xFF14263D) : const Color(0xFFE8F0FB);
Color get tintCiano => _esc ? const Color(0xFF10302D) : const Color(0xFFE3F5F3);
/// Cor de destaque (botões, seleção): vermelho BarberBills por padrão ou a que a pessoa escolheu.
Color get dourado => coresUsuario.value?.destaque ?? const Color(0xFFE0161E);

/// Cor secundária (menu lateral, cabeçalhos e cartões escuros).
Color get corSecundaria => coresUsuario.value?.secundaria ?? const Color(0xFF111113);

/// Destaque em texto: no claro, escurece até ter contraste com o fundo branco; no escuro, clareia se precisar.
Color get douradoTexto {
  final c = dourado;
  if (coresUsuario.value == null) return _esc ? const Color(0xFFFF4A50) : const Color(0xFFC0101A);
  var t = c;
  if (_esc) {
    for (var i = 0; i < 6 && t.computeLuminance() < .25; i++) {
      t = misturar(t, Colors.white, .25);
    }
  } else {
    for (var i = 0; i < 8 && t.computeLuminance() > .18; i++) {
      t = misturar(t, Colors.black, .18);
    }
  }
  return t;
}

/// Texto/ícone sobre a cor de destaque: preto em cores claras, branco em cores escuras.
Color get corSobreAcao => dourado.computeLuminance() > .40 ? const Color(0xFF111111) : Colors.white;

/// Fundo do menu lateral (computador/tablet): a secundária bem escura.
Color get corMenuLateral => coresUsuario.value == null ? const Color(0xFF0A0A0C) : misturar(corSecundaria, Colors.black, .35);
List<Color> get gradEscuro => coresUsuario.value == null
    ? const [Color(0xFF1C1C20), Color(0xFF0A0A0C)]
    : [misturar(corSecundaria, dourado, .12), misturar(corSecundaria, Colors.black, .45)];
/// Fundo das telas de entrada (abertura, perfis, login): segue o tema.
List<Color> get gradMarca => _esc
    ? gradEscuro
    : (coresUsuario.value == null ? const [Color(0xFFFCEDED), Color(0xFFF6F6F7)] : [misturar(Colors.white, dourado, .12), fundoApp]);

// Cor de destaque de cada barbearia (escolha em Menu › Empresa). O fundo é sempre escuro.
const temasCor = <String, TemaCor>{
  'azul': TemaCor('Preto e vermelho (padrão)', Color(0xFFE0161E), Color(0xFFA80F15), Color(0xFF1C1C20), Color(0xFF0A0A0C)),
  'pretovermelho': TemaCor('Preto e vermelho', Color(0xFFE0161E), Color(0xFFA80F15), Color(0xFF1C1C20), Color(0xFF0A0A0C)),
  'turquesa': TemaCor('Turquesa e oceano', Color(0xFF14B8A6), Color(0xFF0D7C70), Color(0xFF12404B), Color(0xFF08191F)),
  'marca': TemaCor('Vermelho e azul', Color(0xFFE3000F), Color(0xFFA8000B), Color(0xFF0E2A6E), Color(0xFF06112E)),
  'dourado': TemaCor('Dourado', Color(0xFFF5B014), Color(0xFFB8820A), Color(0xFF2A2212), Color(0xFF16130C)),
  'preto': TemaCor('Champanhe', Color(0xFFD9B26A), Color(0xFF9C7C42), Color(0xFF29231A), Color(0xFF15120E)),
  'verde': TemaCor('Verde', Color(0xFF34C77B), Color(0xFF1E8A52), Color(0xFF12291D), Color(0xFF0C1712)),
  'vinho': TemaCor('Rosé', Color(0xFFE0607E), Color(0xFFA63A55), Color(0xFF2C1419), Color(0xFF170C0F)),
  'grafite': TemaCor('Prata', Color(0xFFC9CED6), Color(0xFF8A919C), Color(0xFF24262B), Color(0xFF141518)),
  'roxo': TemaCor('Roxo', Color(0xFFA86BF0), Color(0xFF6E3FB0), Color(0xFF21162F), Color(0xFF110C18)),
  'caramelo': TemaCor('Laranja', Color(0xFFF08A2A), Color(0xFFB35E12), Color(0xFF2B1B0E), Color(0xFF160E08)),
  'vermelho': TemaCor('Vermelho', Color(0xFFE5484D), Color(0xFFA82A2E), Color(0xFF2C1314), Color(0xFF170A0B)),
};

/// Tema em uso (muda quando a barbearia escolhe outro).
final temaAtual = ValueNotifier<String>('azul');
TemaCor get _tema => temasCor[temaAtual.value] ?? temasCor['azul']!;
// Cores escolhidas pela pessoa têm prioridade sobre a cor da barbearia.
Color get azulMarinho => coresUsuario.value?.destaque ?? _tema.primaria; // cor de destaque
Color get azulMedio => coresUsuario.value == null ? _tema.secundaria : misturar(dourado, Colors.black, .3);
List<Color> get gradTema => coresUsuario.value == null
    ? [_tema.grad1, _tema.grad2]
    : [misturar(corSecundaria, dourado, .18), misturar(corSecundaria, Colors.black, .3)];
Color get azulAcao => dourado;
Color get cinzaFundo => superficie2;
const verdeOk = Color(0xFF2FAE5D);
const vermelho = Color(0xFFE5484D);

/// Cores do dinheiro (padrão do app): entrada azul, saída vermelha,
/// saldo preto em negrito quando positivo e vermelho quando negativo.
const corEntrada = Color(0xFF1E6FD9);
const corSaida = vermelho;
Color corSaldo(num v) => v < 0 ? vermelho : textoApp;
const laranja = Color(0xFFE69A1C);

const msgLembretePadrao =
    'Olá, {nome}! Passando para lembrar do seu horário {dia} às {hora} na {barbearia}, com {barbeiro} ({servico}). Podemos confirmar?';

/// Dados da barbearia (documento barbearias/{id}).
class AppConfig {
  final bool existe;
  final String id;
  final String? donoUid;
  final String nome;
  final String telefone;
  final String endereco;
  final String cnpj;
  final String razaoSocial;
  final String chavePix; // chave Pix da barbearia (QR code ao fechar comanda)
  final String pixNome; // nome do recebedor no Pix
  final String pixCidade; // cidade do recebedor no Pix
  final String pagamentoApp; // pagamento antecipado pelo app: desligado | opcional | obrigatorio
  final bool mpConectado; // conta Mercado Pago da barbearia conectada (só o servidor grava)
  final String mpConta;
  final bool mpReconectar;
  final String abre;
  final String fecha;
  final int intervalo;
  final List<int> dias; // 1 = segunda ... 7 = domingo
  final Uint8List? logo;
  final Uint8List? capa;
  final DateTime? trialAte;
  final DateTime? assinaturaAte;
  final DateTime? trialInicio;
  final String assinaturaPlano; // basic | standard | premium (antigas: mensal | anual)
  final String assinaturaCiclo; // mensal | anual
  final String assinaturaProduto; // ID do produto no Google Play
  final String assinaturaStatus; // estado informado pelo Google Play (servidor)
  final bool assinaturaRenova;
  final int antecedenciaCancelHoras; // cliente só cancela/reagenda com essa antecedência
  final String msgLembrete;
  final bool modoUmCelular; // barbearia usa só um celular: Início mostra todos os barbeiros
  final bool agendaInicial; // abrir o app direto na Agenda (em vez do Início com os ícones)
  final bool aceiteAutomatico; // agendamentos dos clientes já entram aceitos (o servidor confirma e avisa o cliente)
  final bool whatsappConectado; // número de WhatsApp da barbearia conectado (só o servidor grava)
  final String whatsappNumero;
  final bool atendenteIA; // atendente inteligente responde no WhatsApp (plano Premium + WhatsApp)
  final String iaAdmin; // decisão do administrador do sistema: '' (pelo plano) | 'liberada' | 'desligada'
  final String iaUsoMesRef; // mês da contagem (aaaa-mm)
  final int iaUsoQtd; // respostas da IA no mês
  final String tema;
  final CoresUsuario? coresApp; // cores do app escolhidas pela empresa (Empresa › Cores do app)
  final double? lat; // localização da barbearia no mapa
  final double? lng;

  const AppConfig({
    required this.existe,
    this.id = '',
    this.donoUid,
    this.nome = 'BarberBills',
    this.telefone = '',
    this.endereco = '',
    this.cnpj = '',
    this.razaoSocial = '',
    this.chavePix = '',
    this.pixNome = '',
    this.pixCidade = '',
    this.pagamentoApp = 'desligado',
    this.mpConectado = false,
    this.mpConta = '',
    this.mpReconectar = false,
    this.abre = '09:00',
    this.fecha = '19:00',
    this.intervalo = 30,
    this.dias = const [2, 3, 4, 5, 6],
    this.logo,
    this.capa,
    this.trialAte,
    this.assinaturaAte,
    this.trialInicio,
    this.assinaturaPlano = '',
    this.assinaturaCiclo = '',
    this.assinaturaProduto = '',
    this.assinaturaStatus = '',
    this.assinaturaRenova = false,
    this.antecedenciaCancelHoras = 0,
    this.msgLembrete = msgLembretePadrao,
    this.modoUmCelular = false,
    this.agendaInicial = false,
    this.aceiteAutomatico = false,
    this.whatsappConectado = false,
    this.whatsappNumero = '',
    this.atendenteIA = false,
    this.iaAdmin = '',
    this.iaUsoMesRef = '',
    this.iaUsoQtd = 0,
    this.tema = 'azul',
    this.coresApp,
    this.lat,
    this.lng,
  });

  factory AppConfig.padrao() => const AppConfig(existe: false);

  /// Barbearia liberada: dentro do teste grátis ou com assinatura em dia.
  bool get ativa {
    final agora = DateTime.now();
    return (trialAte?.isAfter(agora) ?? false) || (assinaturaAte?.isAfter(agora) ?? false);
  }

  /// Atendente inteligente no WhatsApp: plano Premium (ou teste grátis em andamento). Mesma regra do servidor.
  bool get temAtendenteIA {
    final agora = DateTime.now();
    if (iaAdmin == 'desligada') return false;
    final paga = assinaturaAte?.isAfter(agora) ?? false;
    if (iaAdmin == 'liberada') return paga || (trialAte?.isAfter(agora) ?? false);
    if (paga) return assinaturaPlano == 'premium_wa';
    return trialAte?.isAfter(agora) ?? false;
  }

  /// Respostas da IA usadas no mês atual (o servidor conta).
  int get iaUsoMes {
    final agora = DateTime.now();
    final mes = '${agora.year}-${agora.month.toString().padLeft(2, '0')}';
    return iaUsoMesRef == mes ? iaUsoQtd : 0;
  }

  bool get emTeste => !(assinaturaAte?.isAfter(DateTime.now()) ?? false) && (trialAte?.isAfter(DateTime.now()) ?? false);

  int get diasRestantesTeste {
    if (trialAte == null) return 0;
    final d = trialAte!.difference(DateTime.now()).inHours / 24;
    return d <= 0 ? 0 : d.ceil();
  }

  factory AppConfig.fromSnap(DocumentSnapshot<Map<String, dynamic>> s) => AppConfig.fromMap(s.id, s.exists ? s.data() : null);

  factory AppConfig.fromMap(String id, Map<String, dynamic>? m) {
    if (m == null) return AppConfig.padrao();
    Uint8List? logo;
    final b64 = m['logoB64'];
    if (b64 is String && b64.isNotEmpty) {
      try {
        logo = base64Decode(b64);
      } catch (_) {}
    }
    Uint8List? capa;
    final c64 = m['capaB64'];
    if (c64 is String && c64.isNotEmpty) {
      try {
        capa = base64Decode(c64);
      } catch (_) {}
    }
    final dias = (m['dias'] is List) ? (m['dias'] as List).map((e) => toInt(e)).toList() : const [2, 3, 4, 5, 6];
    return AppConfig(
      existe: true,
      id: id,
      donoUid: m['donoUid'] as String?,
      nome: str(m['nome']).isEmpty ? 'BarberBills' : str(m['nome']),
      telefone: str(m['telefone']),
      endereco: str(m['endereco']),
      lat: (m['lat'] is num) ? (m['lat'] as num).toDouble() : null,
      lng: (m['lng'] is num) ? (m['lng'] as num).toDouble() : null,
      cnpj: str(m['cnpj']),
      razaoSocial: str(m['razaoSocial']),
      chavePix: str(m['chavePix']),
      pixNome: str(m['pixNome']),
      pixCidade: str(m['pixCidade']),
      pagamentoApp: const ['opcional', 'obrigatorio'].contains(str(m['pagamentoApp'])) ? str(m['pagamentoApp']) : 'desligado',
      mpConectado: m['mpConectado'] == true,
      mpConta: str(m['mpConta']),
      mpReconectar: m['mpReconectar'] == true,
      abre: str(m['abre']).isEmpty ? '09:00' : str(m['abre']),
      fecha: str(m['fecha']).isEmpty ? '19:00' : str(m['fecha']),
      intervalo: toInt(m['intervalo']) <= 0 ? 30 : toInt(m['intervalo']),
      dias: dias,
      logo: logo,
      capa: capa,
      trialAte: toDate(m['trialAte']),
      assinaturaAte: toDate(m['assinaturaAte']),
      trialInicio: toDate(m['trialInicio']) ?? toDate(m['criadoEm']),
      assinaturaPlano: str(m['assinaturaPlano']),
      assinaturaCiclo: str(m['assinaturaCiclo']).isNotEmpty ? str(m['assinaturaCiclo']) : (const ['mensal', 'anual'].contains(str(m['assinaturaPlano'])) ? str(m['assinaturaPlano']) : ''),
      assinaturaProduto: str(m['assinaturaProduto']),
      assinaturaStatus: str(m['assinaturaStatus']),
      assinaturaRenova: m['assinaturaRenova'] == true,
      antecedenciaCancelHoras: toInt(m['antecedenciaCancelHoras']),
      msgLembrete: str(m['msgLembrete']).isEmpty ? msgLembretePadrao : str(m['msgLembrete']),
      modoUmCelular: m['modoUmCelular'] == true,
      agendaInicial: m['agendaInicial'] == true,
      aceiteAutomatico: m['aceiteAutomatico'] == true,
      whatsappConectado: m['whatsapp'] is Map && (m['whatsapp'] as Map)['conectado'] == true,
      whatsappNumero: m['whatsapp'] is Map ? str((m['whatsapp'] as Map)['numero']) : '',
      atendenteIA: m['atendenteIA'] == true,
      iaAdmin: (m['iaAdmin'] ?? '').toString(),
      iaUsoMesRef: ((m['iaUso'] is Map ? m['iaUso']['mes'] : null) ?? '').toString(),
      iaUsoQtd: ((m['iaUso'] is Map ? m['iaUso']['n'] : null) as num? ?? 0).toInt(),
      tema: temasCor.containsKey(str(m['tema'])) ? str(m['tema']) : 'azul',
      coresApp: m['coresApp'] is Map && (m['coresApp'] as Map)['v'] == 5 && (m['coresApp'] as Map)['d'] is num && (m['coresApp'] as Map)['s'] is num
          ? CoresUsuario(Color(((m['coresApp'] as Map)['d'] as num).toInt()), Color(((m['coresApp'] as Map)['s'] as num).toInt()),
              (((m['coresApp'] as Map)['m'] ?? 1) as num).toInt())
          : null,
    );
  }
}

class ConfigScope extends InheritedWidget {
  final AppConfig config;
  const ConfigScope({super.key, required this.config, required super.child});

  static AppConfig of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<ConfigScope>();
    return s?.config ?? AppConfig.padrao();
  }

  @override
  bool updateShouldNotify(ConfigScope oldWidget) => true;
}

/// Barbearia aberta no momento. Fica acima de todas as telas (inclusive as abertas por cima),
/// para que qualquer tela consiga ler nome, logo e horários.
final barbeariaAtual = ValueNotifier<String>('');

class RaizConfig extends StatelessWidget {
  final Widget child;
  const RaizConfig({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: barbeariaAtual,
      builder: (c, id, _) {
        if (id.isEmpty) return ConfigScope(config: AppConfig.padrao(), child: child);
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: db.collection('barbearias').doc(id).snapshots(),
          builder: (c, s) {
            final cfg = s.hasData ? AppConfig.fromSnap(s.data!) : AppConfig.padrao();
            if (cfg.existe && temaAtual.value != cfg.tema) {
              WidgetsBinding.instance.addPostFrameCallback((_) => temaAtual.value = cfg.tema);
            }
            // cores do app da empresa: valem em qualquer aparelho do dono dessa barbearia
            final ca = cfg.coresApp;
            final atual = coresUsuario.value;
            if (cfg.existe && ca != null && cfg.donoUid == auth.currentUser?.uid && !editandoCores && !mesmasCores(atual, ca)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                coresUsuario.value = ca;
                remontouCoresEm = DateTime.now();
                versaoCores.value++;
              });
            }
            return ConfigScope(config: cfg, child: child);
          },
        );
      },
    );
  }
}

/// Abre a barbearia [id] e entrega os dados dela para [builder].
/// Lê a barbearia por conta própria (não depende só da raiz), para nunca ficar
/// preso em "Carregando" quando abre por cima de outra tela (ex.: barbeiro com várias barbearias).
class BarbeariaScope extends StatefulWidget {
  final String id;
  final Widget Function(BuildContext context, AppConfig cfg) builder;
  const BarbeariaScope({super.key, required this.id, required this.builder});
  @override
  State<BarbeariaScope> createState() => _BarbeariaScopeState();
}

class _BarbeariaScopeState extends State<BarbeariaScope> {
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _doc = db.collection('barbearias').doc(widget.id).snapshots();

  @override
  void didUpdateWidget(BarbeariaScope old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _doc = db.collection('barbearias').doc(widget.id).snapshots();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    barbeariaId = id;
    if (barbeariaAtual.value != id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) barbeariaAtual.value = id;
      });
    }
    final raiz = ConfigScope.of(context);
    if (raiz.existe && raiz.id == id) return widget.builder(context, raiz);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _doc,
      builder: (c, s) {
        final cfg = s.hasData ? AppConfig.fromSnap(s.data!) : AppConfig.padrao();
        if (!cfg.existe) return widget.builder(c, AppConfig.padrao());
        return ConfigScope(config: cfg, child: Builder(builder: (c2) => widget.builder(c2, cfg)));
      },
    );
  }
}

/// Visual único: preto com destaque vermelho (padrão do BarberBills), escuro por padrão.
ThemeData temaBarber() {
  final scheme = ColorScheme.fromSeed(seedColor: azulMarinho, brightness: _esc ? Brightness.dark : Brightness.light).copyWith(
    primary: azulMarinho,
    onPrimary: corSobreAcao,
    secondary: azulMarinho,
    onSecondary: corSobreAcao,
    surface: superficie,
    onSurface: textoApp,
    surfaceContainerHighest: superficie2,
    outline: linhaCor,
    error: vermelho,
  );
  final borda = OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: linhaCor));
  return ThemeData(
    useMaterial3: true,
    brightness: _esc ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: fundoApp,
    canvasColor: fundoApp,
    dividerColor: linhaCor,
    appBarTheme: AppBarTheme(
      backgroundColor: fundoApp,
      foregroundColor: textoApp,
      surfaceTintColor: fundoApp,
      centerTitle: false,
      elevation: 0,
      iconTheme: IconThemeData(color: textoApp),
      actionsIconTheme: IconThemeData(color: textoApp),
      titleTextStyle: TextStyle(color: textoApp, fontSize: 19, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: superficie,
      surfaceTintColor: superficie,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: linhaCor)),
    ),
    listTileTheme: ListTileThemeData(iconColor: textoSuave),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: superficie2,
      labelStyle: TextStyle(color: textoSuave),
      hintStyle: TextStyle(color: textoSuave),
      border: borda,
      enabledBorder: borda,
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: azulMarinho, width: 2)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: azulMarinho,
        foregroundColor: corSobreAcao,
        disabledBackgroundColor: superficie2,
        disabledForegroundColor: textoSuave,
        minimumSize: const Size(48, 52),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        shape: const StadiumBorder(),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: _esc ? textoApp : douradoTexto,
        side: BorderSide(color: _esc ? textoSuave : linhaCor, width: 1.2),
        minimumSize: const Size(48, 50),
        shape: const StadiumBorder(),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: douradoTexto)),
    chipTheme: ChipThemeData(
      backgroundColor: superficie2,
      selectedColor: azulMarinho,
      side: BorderSide(color: linhaCor),
      labelStyle: TextStyle(color: textoApp),
      shape: const StadiumBorder(),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: _esc ? const Color(0xFF0E0E10) : superficie,
      indicatorColor: Colors.transparent,
      height: 66,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? douradoTexto : textoSuave, size: 25)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
          fontSize: 11.5, color: s.contains(WidgetState.selected) ? douradoTexto : textoSuave, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600)),
    ),
    dialogTheme: DialogThemeData(backgroundColor: superficie, surfaceTintColor: superficie),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: superficie, surfaceTintColor: superficie),
    popupMenuTheme: PopupMenuThemeData(color: superficie2, surfaceTintColor: superficie2),
    snackBarTheme: SnackBarThemeData(backgroundColor: superficie2, contentTextStyle: TextStyle(color: textoApp)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? corSobreAcao : textoSuave),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? azulMarinho : superficie2),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: azulMarinho, foregroundColor: corSobreAcao, shape: const StadiumBorder()),
    tabBarTheme: TabBarThemeData(labelColor: douradoTexto, unselectedLabelColor: textoSuave, indicatorColor: azulMarinho, dividerColor: linhaCor),
  );
}

/// Pagamento antecipado pelo app (Mercado Pago): desligado por enquanto.
/// Para religar no futuro, basta trocar para true e gerar uma nova versão.
const pagamentoAppAtivo = false;

/// WhatsApp da barbearia + atendente inteligente (Empresa › WhatsApp da barbearia). À venda desde 23/12/2026.
const whatsappAtivo = true;

extension PagamentoAppConfig on AppConfig {
  /// A barbearia recebe pagamento antecipado pelo app agora?
  bool get recebePeloApp => pagamentoAppAtivo && pagamentoApp != 'desligado' && mpConectado;
  bool get pagamentoObrigatorio => pagamentoAppAtivo && pagamentoApp == 'obrigatorio' && mpConectado;
}

