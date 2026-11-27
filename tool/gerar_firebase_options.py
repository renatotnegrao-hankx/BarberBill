"""Gera lib/firebase_options.dart a partir do google-services.json baixado do Firebase.

O mesmo projeto Firebase (mesmo banco de dados) precisa ter DOIS apps Android:
  - com.barberbill.pro      (BarberBill Pro — barbearia)
  - com.barberbill.cliente  (BarberBill — cliente)

Uso: python3 tool/gerar_firebase_options.py google-services.json lib/firebase_options.dart
"""
import json
import sys

PACOTES = {"pro": "com.barberbill.pro", "cliente": "com.barberbill.cliente"}

origem, destino = sys.argv[1], sys.argv[2]
with open(origem, encoding="utf-8") as f:
    gs = json.load(f)

proj = gs["project_info"]
clientes = {c["client_info"]["android_client_info"]["package_name"]: c for c in gs.get("client", [])}
faltando = [p for p in PACOTES.values() if p not in clientes]
if faltando:
    sys.exit(
        "ERRO: o google-services.json não tem estes apps Android: "
        + ", ".join(faltando)
        + f". Encontrados: {list(clientes)}. No Firebase, adicione os dois apps e baixe o google-services.json de novo."
    )


def q(v):
    return "'" + str(v).replace("\\", "\\\\").replace("'", "\\'") + "'"


def opcoes(nome, pacote):
    c = clientes[pacote]
    return f"""  static const FirebaseOptions {nome} = FirebaseOptions(
    apiKey: {q(c['api_key'][0]['current_key'])},
    appId: {q(c['client_info']['mobilesdk_app_id'])},
    messagingSenderId: {q(proj['project_number'])},
    projectId: {q(proj['project_id'])},
    storageBucket: {q(proj.get('storage_bucket', ''))},
  );
"""


# Versão para computador (navegador): firebase-web.txt com o "firebaseConfig" copiado do console.
import os
import re

web = "  static const FirebaseOptions web = pro;\n"
if os.path.exists("firebase-web.txt"):
    txt = open("firebase-web.txt", encoding="utf-8").read()
    cfg = dict(re.findall(r'(\w+)\s*:\s*["\']([^"\']+)["\']', txt))
    if cfg.get("apiKey") and cfg.get("appId"):
        web = f"""  static const FirebaseOptions web = FirebaseOptions(
    apiKey: {q(cfg['apiKey'])},
    appId: {q(cfg['appId'])},
    messagingSenderId: {q(cfg.get('messagingSenderId', proj['project_number']))},
    projectId: {q(cfg.get('projectId', proj['project_id']))},
    authDomain: {q(cfg.get('authDomain', proj['project_id'] + '.firebaseapp.com'))},
    storageBucket: {q(cfg.get('storageBucket', proj.get('storage_bucket', '')))},
  );
"""
        print("Configuração web encontrada (versão para computador).")
    else:
        print("AVISO: firebase-web.txt sem apiKey/appId — versão web usará a configuração do Android.")

dart = (
    "// Gerado automaticamente a partir do google-services.json. Não edite.\n"
    "import 'package:firebase_core/firebase_core.dart';\n\n"
    "class DefaultFirebaseOptions {\n"
    + opcoes("pro", PACOTES["pro"])
    + opcoes("cliente", PACOTES["cliente"])
    + web
    + "}\n"
)
with open(destino, "w", encoding="utf-8") as f:
    f.write(dart)
print(f"firebase_options.dart gerado (Pro e Cliente) para o projeto {proj['project_id']}")
