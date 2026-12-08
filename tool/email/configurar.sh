#!/bin/bash
# Configura o envio de e-mails aos clientes (confirmação do agendamento e lembretes) e publica o servidor.
# Rodar no Cloud Shell. Pede o e-mail que vai enviar e a "senha de app" dele.
# Gmail: myaccount.google.com › Segurança › Verificação em duas etapas (ligar) › Senhas de app › criar "BarberBills".
# Os dados ficam no Secret Manager do Google (nunca no código nem no GitHub).
set -e
P=barberbill-4c64d
FB="npx -y firebase-tools@latest"
gcloud config set project $P >/dev/null
echo
echo "== E-mails do BarberBills para os clientes =="
read -r -p "E-mail que vai enviar (ex.: barberbills.app@gmail.com): " USUARIO
read -r -s -p "Senha de app (16 letras; não aparece enquanto digita): " SENHA; echo
read -r -p "Servidor SMTP (para Gmail, só aperte Enter): " HOST
[ -z "$USUARIO" ] || [ -z "$SENHA" ] && { echo "E-mail e senha de app são obrigatórios."; exit 1; }
SENHA=$(printf '%s' "$SENHA" | tr -d ' ')
[ -z "$HOST" ] && HOST="smtp.gmail.com"
printf '%s' "$HOST"    | $FB functions:secrets:set SMTP_HOST --data-file=- --project $P --force >/dev/null
printf '%s' "$USUARIO" | $FB functions:secrets:set SMTP_USER --data-file=- --project $P --force >/dev/null
printf '%s' "$SENHA"   | $FB functions:secrets:set SMTP_PASS --data-file=- --project $P --force >/dev/null
echo "Dados do e-mail salvos. Publicando o servidor..."
curl -sL https://raw.githubusercontent.com/renatotnegrao-hankx/BarberBill/main/tool/assinaturas/publicar.sh | bash
