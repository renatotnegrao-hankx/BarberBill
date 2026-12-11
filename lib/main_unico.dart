import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'admin_painel/painel_admin.dart';
import 'app_base.dart';
import 'cliente/cliente_app.dart';
import 'core/perfil.dart';
import 'firebase_options.dart';
import 'pro/pro_app.dart';

/// BarberBills — app único: abertura com o logo, depois o menu
/// Barbearia / Barbeiro / Cliente, e cada um entra na sua área.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await carregarPerfil();
  await iniciarApp(
    firebase: kIsWeb ? DefaultFirebaseOptions.web : DefaultFirebaseOptions.pro,
    titulo: 'BarberBills',
    // Área restrita do site (link no rodapé): barberbills.com.br/app/?admin=1 abre o painel do administrador
    home: kIsWeb && Uri.base.queryParameters['admin'] == '1' ? const PainelAdminGate() : const AppUnico(),
  );
}

class AppUnico extends StatefulWidget {
  const AppUnico({super.key});
  @override
  State<AppUnico> createState() => _AppUnicoState();
}

class _AppUnicoState extends State<AppUnico> {
  // no navegador a abertura é a do index.html (aparece na hora); aqui só no celular
  bool _abertura = !kIsWeb;

  @override
  Widget build(BuildContext context) {
    if (_abertura) return AberturaLogo(aoTerminar: () => setState(() => _abertura = false));
    return ValueListenableBuilder<Perfil?>(
      valueListenable: perfilAtual,
      builder: (context, perfil, _) => switch (perfil) {
        null => const EscolhaPerfilPage(),
        Perfil.cliente => const ClienteGate(key: ValueKey('cliente'), appUnico: true),
        Perfil.barbeiro => const ProGate(key: ValueKey('barbeiro'), barbeiro: true, appUnico: true),
        Perfil.barbearia => const ProGate(key: ValueKey('barbearia'), appUnico: true),
      },
    );
  }
}
