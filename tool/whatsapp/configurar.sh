#!/bin/bash
# Configura o WhatsApp das barbearias + atendente inteligente no servidor do BarberBills e publica.
# Rodar no Cloud Shell:
#   curl -sL https://raw.githubusercontent.com/renatotnegrao-hankx/BarberBill/main/tool/whatsapp/configurar.sh | bash
# Pede a "Chave secreta do app" da Meta (developers.facebook.com › app BarberBills › Configurações do app › Básico)
# e a chave da API da IA (console.anthropic.com › API Keys). Nada aparece na tela enquanto você cola.
# Os segredos ficam no Secret Manager do Google (nunca no código nem no GitHub).
set -e
P=barberbill-4c64d
FB="npx -y firebase-tools@latest"
gcloud config set project $P >/dev/null
valor() { gcloud secrets versions access latest --secret="$1" --project $P 2>/dev/null || true; }
echo
echo "== WhatsApp das barbearias + atendente inteligente =="
read -r -s -p "Chave secreta do app da Meta (Enter = manter a atual): " APPSEC </dev/tty; echo
read -r -s -p "Chave da API da IA (sk-ant-...; Enter = manter a atual): " IA </dev/tty; echo
[ -n "$APPSEC" ] && printf '%s' "$APPSEC" | $FB functions:secrets:set WA_APP_SECRET --data-file=- --project $P --force >/dev/null && echo "Chave do app salva."
[ -n "$IA" ] && printf '%s' "$IA" | $FB functions:secrets:set ANTHROPIC_API_KEY --data-file=- --project $P --force >/dev/null && echo "Chave da IA salva."
# senha do webhook e chave de criptografia: criadas uma única vez (trocar a chave invalidaria as conexões)
V=$(valor WA_VERIFY_TOKEN)
if [ -z "$V" ] || [ "$V" = "-" ]; then
  V=$(openssl rand -hex 16)
  printf '%s' "$V" | $FB functions:secrets:set WA_VERIFY_TOKEN --data-file=- --project $P --force >/dev/null
fi
K=$(valor WA_TOKEN_KEY)
if [ -z "$K" ] || [ "$K" = "-" ]; then
  openssl rand -hex 32 | tr -d '\n' | $FB functions:secrets:set WA_TOKEN_KEY --data-file=- --project $P --force >/dev/null
  echo "Chave de criptografia criada."
fi
echo "Publicando o servidor..."
curl -sL https://raw.githubusercontent.com/renatotnegrao-hankx/BarberBill/main/tool/assinaturas/publicar.sh | bash
echo
echo "Cole na Meta (app BarberBills › WhatsApp › Configuração › Webhook):"
echo "  URL de callback:      https://southamerica-east1-$P.cloudfunctions.net/whatsappWebhook"
echo "  Token de verificação: $V"
echo "Depois, em 'Campos do webhook', assine os campos: messages, smb_message_echoes, smb_app_state_sync, history, account_update"
