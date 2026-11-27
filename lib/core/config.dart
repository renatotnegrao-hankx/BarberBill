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

// Visual escuro "premium": fundo preto, cartões grafite e destaque dourado.
const fundoApp = Color(0xFF0E0E10);
const superficie = Color(0xFF1A1A1E);
const superficie2 = Color(0xFF24242A);
const linhaCor = Color(0xFF2E2E36);
const textoApp = Color(0xFFF4F4F5);
const textoSuave = Color(0xFFA1A1AA);
const dourado = Color(0xFFF5B014);
const corSobreAcao = Color(0xFF111111); // texto/ícone sobre o dourado
const gradEscuro = [Color(0xFF221C10), Color(0xFF0E0E10)];

// Cor de destaque de cada barbearia (escolha em Menu › Empresa). O fundo é sempre escuro.
const temasCor = <String, TemaCor>{
  'azul': TemaCor('Dourado (padrão)', Color(0xFFF5B014), Color(0xFFB8820A), Color(0xFF2A2212), Color(0xFF16130C)),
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
Color get azulMarinho => _tema.primaria; // cor de destaque
Color get azulMedio => _tema.secundaria;
List<Color> get gradTema => [_tema.grad1, _tema.grad2];
const azulAcao = dourado;
const cinzaFundo = superficie2;
const verdeOk = Color(0xFF2FAE5D);
const vermelho = Color(0xFFE5484D);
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

/// Visual único: escuro com destaque dourado (premium).
ThemeData temaBarber() {
  final scheme = ColorScheme.fromSeed(seedColor: azulMarinho, brightness: Brightness.dark).copyWith(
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
  final borda = OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: linhaCor));
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: fundoApp,
    canvasColor: fundoApp,
    dividerColor: linhaCor,
    appBarTheme: const AppBarTheme(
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: linhaCor)),
    ),
    listTileTheme: const ListTileThemeData(iconColor: textoSuave),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: superficie2,
      labelStyle: const TextStyle(color: textoSuave),
      hintStyle: const TextStyle(color: textoSuave),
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
        minimumSize: const Size(48, 50),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: azulMarinho,
        side: const BorderSide(color: linhaCor),
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: azulMarinho)),
    chipTheme: ChipThemeData(
      backgroundColor: superficie2,
      selectedColor: azulMarinho,
      side: const BorderSide(color: linhaCor),
      labelStyle: const TextStyle(color: textoApp),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: superficie,
      indicatorColor: azulMarinho.withAlpha(40),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? azulMarinho : textoSuave)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
          fontSize: 12, color: s.contains(WidgetState.selected) ? azulMarinho : textoSuave, fontWeight: FontWeight.w600)),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: superficie, surfaceTintColor: superficie),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: superficie, surfaceTintColor: superficie),
    popupMenuTheme: const PopupMenuThemeData(color: superficie2, surfaceTintColor: superficie2),
    snackBarTheme: const SnackBarThemeData(backgroundColor: superficie2, contentTextStyle: TextStyle(color: textoApp)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? corSobreAcao : textoSuave),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? azulMarinho : superficie2),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: azulMarinho, foregroundColor: corSobreAcao, shape: const CircleBorder()),
    tabBarTheme: TabBarThemeData(labelColor: azulMarinho, unselectedLabelColor: textoSuave, indicatorColor: azulMarinho, dividerColor: linhaCor),
  );
}
