import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'admin_painel/painel_admin.dart';
import 'app_base.dart';
import 'auth/login_page.dart';
import 'cliente/cliente_app.dart';
import 'core/util.dart' show auth, str, usersRef;
import 'core/widgets.dart' show Carregando;
import 'core/perfil.dart';
import 'firebase_options.dart';
import 'pro/pro_app.dart';

/// BarberBills — app único: abertura com o logo, depois a tela de entrar.
/// No cadastro a pessoa escolhe Cliente, Barbearia ou Profissional, e daí em diante entra sempre nesse perfil.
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
        null => const _SemPerfil(),
        Perfil.cliente => const ClienteGate(key: ValueKey('cliente'), appUnico: true),
        Perfil.barbeiro => const ProGate(key: ValueKey('barbeiro'), barbeiro: true, appUnico: true),
        Perfil.barbearia => const ProGate(key: ValueKey('barbearia'), appUnico: true),
      },
    );
  }
}

/// Ainda sem perfil neste aparelho: tela de entrar (sem login), escolha (Trocar perfil)
/// ou, já logado, descobre o perfil gravado na conta.
class _SemPerfil extends StatelessWidget {
  const _SemPerfil();
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: trocandoPerfil,
        builder: (context, trocando, _) {
          if (trocando) return const EscolhaPerfilPage();
          return StreamBuilder<User?>(
            stream: auth.authStateChanges(),
            builder: (context, s) {
              if (s.connectionState == ConnectionState.waiting) return const Carregando();
              final u = s.data;
              if (u == null) return const LoginPage(pro: false, unificado: true);
              return _DescobrirPerfil(key: ValueKey(u.uid), user: u);
            },
          );
        },
      );
}

/// Logado e sem perfil no aparelho: usa o perfil da conta (escolhido no cadastro).
/// Conta antiga sem perfil gravado: dono vai para Barbearia, barbeiro para Profissional; senão pergunta uma vez.
class _DescobrirPerfil extends StatelessWidget {
  final User user;
  const _DescobrirPerfil({super.key, required this.user});

  void _usar(Perfil p) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (perfilAtual.value == null) escolherPerfil(p);
      });

  @override
  Widget build(BuildContext context) {
    // Demonstração (login anônimo): abre a barbearia de exemplo.
    // Escolheu um perfil nos cartões antes de entrar: usa esse.
    final pedido = perfilPedidoNoLogin;
    if (pedido != null && !user.isAnonymous) {
      perfilPedidoNoLogin = null;
      _usar(pedido);
      return const Carregando();
    }
    if (user.isAnonymous) {
      _usar(Perfil.barbearia);
      return const Carregando();
    }
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: usersRef.doc(user.uid).snapshots(),
      builder: (context, s) {
        if (s.hasError) {
          _usar(Perfil.cliente);
          return const Carregando();
        }
        if (!s.hasData || !s.data!.exists) return const Carregando(texto: 'Preparando sua conta...');
        final d = s.data!.data()!;
        final role = str(d['role']);
        final p = perfilDaConta(str(d['perfil'])) ??
            (role == 'dono' ? Perfil.barbearia : (role == 'barbeiro' ? Perfil.barbeiro : null));
        if (p != null) {
          _usar(p);
          return const Carregando();
        }
        return const EscolhaPerfilPage();
      },
    );
  }
}
