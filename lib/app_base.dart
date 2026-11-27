import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'core/config.dart';

/// Inicialização comum aos dois apps (BarberBill Pro e BarberBill cliente).
Future<void> iniciarApp({required FirebaseOptions firebase, required String titulo, required Widget home}) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  Intl.defaultLocale = 'pt_BR';
  await Firebase.initializeApp(options: firebase);
  runApp(ValueListenableBuilder<String>(
    valueListenable: temaAtual,
    builder: (context, _, __) => MaterialApp(
    title: titulo,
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
        child: RaizConfig(child: child ?? const SizedBox()),
      );
    },
    home: home,
  ),
  ));
}
