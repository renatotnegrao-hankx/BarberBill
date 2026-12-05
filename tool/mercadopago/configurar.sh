#!/bin/bash
# Configura o pagamento antecipado (Mercado Pago) no servidor do BarberBills e publica.
# Rodar no Cloud Shell. Pede o "ID do app" e a "Client Secret" do app criado no painel do Mercado Pago.
# Os segredos ficam no Secret Manager do Google (nunca no código nem no GitHub).
set -e
P=barberbill-4c64d
FB="npx -y firebase-tools@latest"
gcloud config set project $P >/dev/null
echo
echo "== Pagamento pelo app — Mercado Pago =="
echo "Cole os dados do app criado em mercadopago.com.br/developers/panel/app (aba Credenciais de produção)."
read -r -p "ID do aplicativo (App ID / Client ID, só números): " APPID
read -r -s -p "Client Secret (não aparece enquanto digita): " SECRET; echo
read -r -s -p "Assinatura secreta dos Webhooks (se ainda não tiver, só aperte Enter): " WH; echo
[ -z "$APPID" ] || [ -z "$SECRET" ] && { echo "App ID e Client Secret são obrigatórios."; exit 1; }
[ -z "$WH" ] && WH="-"
printf '%s' "$APPID"  | $FB functions:secrets:set MP_APP_ID --data-file=- --project $P --force >/dev/null
printf '%s' "$SECRET" | $FB functions:secrets:set MP_CLIENT_SECRET --data-file=- --project $P --force >/dev/null
printf '%s' "$WH"     | $FB functions:secrets:set MP_WEBHOOK_SECRET --data-file=- --project $P --force >/dev/null
# chave de criptografia dos tokens das barbearias: criada uma única vez (trocar invalidaria as conexões)
if ! gcloud secrets describe MP_TOKEN_KEY --project $P >/dev/null 2>&1; then
  openssl rand -hex 32 | tr -d '\n' | $FB functions:secrets:set MP_TOKEN_KEY --data-file=- --project $P --force >/dev/null
  echo "Chave de criptografia criada."
fi
echo "Segredos salvos. Publicando o servidor..."
curl -sL https://raw.githubusercontent.com/renatotnegrao-hankx/BarberBill/main/tool/assinaturas/publicar.sh | bash
echo
echo "URL de redirecionamento (cole no painel do Mercado Pago, em 'URLs de redirecionamento'):"
echo "  https://southamerica-east1-$P.cloudfunctions.net/mpOauthRetorno"
echo "URL de notificações (Webhooks, evento Pagamentos):"
echo "  https://southamerica-east1-$P.cloudfunctions.net/mpWebhook"
