import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'util.dart';

/// Notificações no celular (Android): o cliente recebe o aviso quando o barbeiro aceita ou recusa o agendamento;
/// o dono da barbearia recebe o aviso de novo agendamento e de pacote vendido.
/// O app só guarda o "endereço" do aparelho (token) na conta do cliente; quem envia é o servidor (Cloud Functions).
Future<void> registrarNotificacoes(String uid) async {
  if (kIsWeb) return; // no navegador o aviso aparece dentro do app
  try {
    final fm = FirebaseMessaging.instance;
    final perm = await fm.requestPermission();
    if (perm.authorizationStatus == AuthorizationStatus.denied) return;
    final token = await fm.getToken();
    if (token == null || token.isEmpty) return;
    await db.collection('users').doc(uid).update({'fcmTokens': FieldValue.arrayUnion([token])});
    fm.onTokenRefresh.listen((t) => db.collection('users').doc(uid).update({'fcmTokens': FieldValue.arrayUnion([t])}).catchError((_) {}));
  } catch (_) {
    // sem Google Play Services ou permissão negada: o aviso continua aparecendo dentro do app
  }
}
