#!/bin/bash
# Publica o servidor do BarberBills (regras, índices e funções) a partir do ramo "evolucao". Rodar no Cloud Shell.
set -e
P=barberbill-4c64d
gcloud config set project $P >/dev/null
rm -rf ~/bb && git clone -q --depth 1 -b evolucao https://github.com/renatotnegrao-hankx/BarberBill ~/bb
cd ~/bb/functions && npm install --silent --no-audit --no-fund
cd ~/bb && npx -y firebase-tools@latest deploy --only firestore:rules,firestore:indexes,functions --project $P --non-interactive --force
echo
echo "PRONTO: regras, indices e funcoes publicados."
