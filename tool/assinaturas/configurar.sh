#!/bin/bash
# Configura no Google Cloud a validação das assinaturas do Google Play (rodar no Cloud Shell).
set -e
P=barberbill-4c64d
gcloud config set project $P >/dev/null
echo "== Ativando APIs"
gcloud services enable androidpublisher.googleapis.com pubsub.googleapis.com cloudfunctions.googleapis.com \
  cloudbuild.googleapis.com run.googleapis.com eventarc.googleapis.com artifactregistry.googleapis.com \
  cloudscheduler.googleapis.com firestore.googleapis.com
echo "== Tópico de notificações do Google Play"
gcloud pubsub topics describe play-billing >/dev/null 2>&1 || gcloud pubsub topics create play-billing
gcloud pubsub topics add-iam-policy-binding play-billing \
  --member=serviceAccount:google-play-developer-notifications@system.gserviceaccount.com \
  --role=roles/pubsub.publisher >/dev/null
echo "== Publicando as funções"
rm -rf ~/bb && git clone -q --depth 1 https://github.com/renatotnegrao-hankx/BarberBill ~/bb
cd ~/bb/functions && npm install --silent --no-audit --no-fund
cd ~/bb && npx -y firebase-tools@latest deploy --only functions --project $P --non-interactive --force
NUM=$(gcloud projects describe $P --format='value(projectNumber)')
echo
echo "PRONTO. Conta de servico das funcoes: ${NUM}-compute@developer.gserviceaccount.com"
echo "Topico RTDN: projects/$P/topics/play-billing"
