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

const temasCor = <String, TemaCor>{
  'azul': TemaCor('Azul-marinho', Color(0xFF0D2240), Color(0xFF1B4A7A), Color(0xFF0B4A8F), Color(0xFF14B3A2)),
  'preto': TemaCor('Preto e dourado', Color(0xFF15120E), Color(0xFF3A2F22), Color(0xFF2B2620), Color(0xFFC9A04A)),
  'verde': TemaCor('Verde', Color(0xFF0F3D2E), Color(0xFF1E6B4F), Color(0xFF127A55), Color(0xFF48C78E)),
  'vinho': TemaCor('Vinho', Color(0xFF4A0E1C), Color(0xFF7A1E33), Color(0xFF8E1B3A), Color(0xFFE0607E)),
  'grafite': TemaCor('Grafite', Color(0xFF2B2F36), Color(0xFF4A515C), Color(0xFF3E4652), Color(0xFF8A97A8)),
  'roxo': TemaCor('Roxo', Color(0xFF2E1650), Color(0xFF4B2A80), Color(0xFF5B2BA0), Color(0xFFA86BF0)),
  'caramelo': TemaCor('Caramelo', Color(0xFF5A2D0C), Color(0xFF8A4A1C), Color(0xFFB5651D), Color(0xFFF0A24A)),
  'vermelho': TemaCor('Vermelho barbearia', Color(0xFF7A1010), Color(0xFFB3261E), Color(0xFFB3261E), Color(0xFF2F78D4)),
};

/// Tema em uso (muda quando a barbearia escolhe outro).
final temaAtual = ValueNotifier<String>('azul');
TemaCor get _tema => temasCor[temaAtual.value] ?? temasCor['azul']!;
Color get azulMarinho => _tema.primaria;
Color get azulMedio => _tema.secundaria;
List<Color> get gradTema => [_tema.grad1, _tema.grad2];
const azulAcao = Color(0xFF2F78D4);
const cinzaFundo = Color(0xFFF2F4F7);
const verdeOk = Color(0xFF2FAE5D);
const vermelho = Color(0xFFD8453B);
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
  final String abre;
  final String fecha;
  final int intervalo;
  final List<int> dias; // 1 = segunda ... 7 = domingo
  final Uint8List? logo;
  final Uint8List? capa;
  final DateTime? trialAte;
  final DateTime? assinaturaAte;
  final String msgLembrete;
  final bool modoUmCelular; // barbearia usa só um celular: Início mostra todos os barbeiros
  final String tema;
  final double? lat; // localização da barbearia no mapa
  final double? lng;

  const AppConfig({
    required this.existe,
    this.id = '',
    this.donoUid,
    this.nome = 'BarberBill',
    this.telefone = '',
    this.endereco = '',
    this.cnpj = '',
    this.razaoSocial = '',
    this.abre = '09:00',
    this.fecha = '19:00',
    this.intervalo = 30,
    this.dias = const [2, 3, 4, 5, 6],
    this.logo,
    this.capa,
    this.trialAte,
    this.assinaturaAte,
    this.msgLembrete = msgLembretePadrao,
    this.modoUmCelular = false,
    this.tema = 'azul',
    this.lat,
    this.lng,
  });

  factory AppConfig.padrao() => const AppConfig(existe: false);

  /// Barbearia liberada: dentro do teste grátis ou com assinatura em dia.
  bool get ativa {
    final agora = DateTime.now();
    return (trialAte?.isAfter(agora) ?? false) || (assinaturaAte?.isAfter(agora) ?? false);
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
      nome: str(m['nome']).isEmpty ? 'BarberBill' : str(m['nome']),
      telefone: str(m['telefone']),
      endereco: str(m['endereco']),
      lat: (m['lat'] is num) ? (m['lat'] as num).toDouble() : null,
      lng: (m['lng'] is num) ? (m['lng'] as num).toDouble() : null,
      cnpj: str(m['cnpj']),
      razaoSocial: str(m['razaoSocial']),
      abre: str(m['abre']).isEmpty ? '09:00' : str(m['abre']),
      fecha: str(m['fecha']).isEmpty ? '19:00' : str(m['fecha']),
      intervalo: toInt(m['intervalo']) <= 0 ? 30 : toInt(m['intervalo']),
      dias: dias,
      logo: logo,
      capa: capa,
      trialAte: toDate(m['trialAte']),
      assinaturaAte: toDate(m['assinaturaAte']),
      msgLembrete: str(m['msgLembrete']).isEmpty ? msgLembretePadrao : str(m['msgLembrete']),
      modoUmCelular: m['modoUmCelular'] == true,
      tema: temasCor.containsKey(str(m['tema'])) ? str(m['tema']) : 'azul',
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
            return ConfigScope(config: cfg, child: child);
          },
        );
      },
    );
  }
}

/// Abre a barbearia [id] e entrega os dados dela para [builder].
class BarbeariaScope extends StatelessWidget {
  final String id;
  final Widget Function(BuildContext context, AppConfig cfg) builder;
  const BarbeariaScope({super.key, required this.id, required this.builder});

  @override
  Widget build(BuildContext context) {
    barbeariaId = id;
    if (barbeariaAtual.value != id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => barbeariaAtual.value = id);
    }
    final cfg = ConfigScope.of(context);
    return builder(context, cfg.existe && cfg.id == id ? cfg : AppConfig.padrao());
  }
}

/// Visual único: claro, com azul-marinho (inspirado nos apps de barbearia do mercado).
ThemeData temaBarber() {
  final scheme = ColorScheme.fromSeed(seedColor: azulMarinho, brightness: Brightness.light).copyWith(
    primary: azulMarinho,
    onPrimary: Colors.white,
    secondary: azulAcao,
    onSecondary: Colors.white,
    surface: Colors.white,
    error: vermelho,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.white,
    appBarTheme: AppBarTheme(
      backgroundColor: azulMarinho,
      foregroundColor: Colors.white,
      surfaceTintColor: azulMarinho,
      centerTitle: false,
      elevation: 0,
      iconTheme: IconThemeData(color: Colors.white),
      actionsIconTheme: IconThemeData(color: Colors.white),
      titleTextStyle: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.white,
      elevation: 2,
      shadowColor: azulMarinho.withAlpha(40),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFD6DBE1))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFD6DBE1))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: azulAcao, width: 2)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: azulMarinho,
        foregroundColor: Colors.white,
        minimumSize: const Size(48, 50),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: azulMarinho,
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(backgroundColor: azulAcao, foregroundColor: Colors.white, shape: CircleBorder()),
    tabBarTheme: TabBarThemeData(labelColor: azulMarinho, unselectedLabelColor: Color(0xFF6B7684), indicatorColor: azulMarinho),
    dividerColor: const Color(0xFFE6E9EE),
  );
}
