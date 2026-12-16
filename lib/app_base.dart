import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'core/config.dart';
import 'barbeiro/barbeiro_hub.dart' show carregarPrefBarbeiro;
import 'core/perfil.dart' show carregarTema, navegadorRaiz;

/// Inicialização comum aos dois apps (BarberBills Pro e BarberBills cliente).
Future<void> iniciarApp({required FirebaseOptions firebase, required String titulo, required Widget home}) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  Intl.defaultLocale = 'pt_BR';
  await Firebase.initializeApp(options: firebase);
  // Testes automáticos: com ?emulador=1 na versão web, usa o banco de teste local (nunca os dados reais).
  if (kIsWeb && Uri.base.queryParameters['emulador'] == '1') {
    FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8080);
    await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
  }
  await carregarTema();
  await carregarPrefBarbeiro();
  final erroAnterior = FlutterError.onError;
  FlutterError.onError = (d) {
    debugPrint('ERRO FLUTTER: ${d.exceptionAsString()}\n${d.stack}');
    erroAnterior?.call(d);
  };
  // Se algum trecho da tela falhar, mostra o motivo no lugar (em vez de um bloco cinza sem explicação).
  ErrorWidget.builder = (d) => Directionality(
        textDirection: TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text('Não foi possível mostrar este trecho. Tire um print e envie ao suporte.\n\n${d.exceptionAsString()}',
              maxLines: 8, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13)),
        ),
      );
  runApp(ListenableBuilder(
    listenable: Listenable.merge([temaAtual, temaEscuro, coresUsuario, versaoCores]),
    builder: (context, _) => MaterialApp(
    title: titulo,
    navigatorKey: navegadorRaiz,
    debugShowCheckedModeBanner: false,
    theme: temaBarber(),
    locale: const Locale('pt', 'BR'),
    supportedLocales: const [Locale('pt', 'BR')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    // Fonte 10% menor que o padrão do aparelho, para caber melhor na tela.
    builder: (context, child) {
      final mq = MediaQuery.of(context);
      return MediaQuery(
        data: mq.copyWith(textScaler: TextScaler.linear(mq.textScaler.scale(1) * 0.9)),
        // Ao trocar claro/escuro, remonta as telas para todas pegarem as cores novas.
        child: KeyedSubtree(key: ValueKey('tema_${temaEscuro.value}_${versaoCores.value}'), child: RaizConfig(child: child ?? const SizedBox())),
      );
    },
    home: home,
  ),
  ));
}
