#!/bin/bash
# Publica a versão nova do servidor do BarberBills (rodar no Cloud Shell, já configurado antes com configurar.sh):
# regras de segurança do banco, índices e funções (assinaturas + limite de barbeiros por plano).
set -e
P=barberbill-4c64d
gcloud config set project $P >/dev/null
rm -rf ~/bb && git clone -q --depth 1 -b "${RAMO:-main}" https://github.com/renatotnegrao-hankx/BarberBill ~/bb
cd ~/bb/functions && npm install --silent --no-audit --no-fund
cd ~/bb && npx -y firebase-tools@latest deploy --only firestore:rules,firestore:indexes,functions --project $P --non-interactive --force
echo
echo "PRONTO: regras, índices e funções publicados."
