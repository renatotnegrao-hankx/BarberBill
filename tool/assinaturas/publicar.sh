#!/bin/bash
# Publica a versão nova do servidor do BarberBills (rodar no Cloud Shell, já configurado antes com configurar.sh):
# regras de segurança do banco, índices e funções (assinaturas + limite de barbeiros por plano).
set -e
P=barberbill-4c64d
echo "Conta: $(gcloud config get-value account 2>/dev/null)"
gcloud config set project $P >/dev/null
rm -rf ~/bb && git clone -q --depth 1 -b "${RAMO:-main}" https://github.com/renatotnegrao-hankx/BarberBill ~/bb
cd ~/bb/functions && npm install --silent --no-audit --no-fund
# E-mail (tool/email/configurar.sh) e WhatsApp (tool/whatsapp/configurar.sh): se ainda não foram configurados, cria os segredos vazios ("-")
# para a publicação não falhar; enquanto estiverem vazios, nenhum e-mail é enviado.
for S in SMTP_HOST SMTP_USER SMTP_PASS WA_APP_SECRET WA_VERIFY_TOKEN WA_TOKEN_KEY ANTHROPIC_API_KEY; do
  gcloud secrets describe $S --project $P >/dev/null 2>&1 || \
    { echo "Criando o segredo $S (vazio)..."; printf '%s' '-' | npx -y firebase-tools@latest functions:secrets:set $S --data-file=- --project $P --force; } || \
    { echo; echo "ERRO ao criar o segredo $S. Rode 'gcloud auth login' (e clique em Autorizar), depois cole o comando de novo."; exit 1; }
done
# Administradores do painel (área restrita do site): garante o documento admins/{e-mail}
for ADM in admin@barberbills.com.br; do
  curl -s -o /dev/null -X PATCH -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "Content-Type: application/json" \
    "https://firestore.googleapis.com/v1/projects/$P/databases/(default)/documents/admins/$ADM?updateMask.fieldPaths=ativo" \
    -d '{"fields":{"ativo":{"booleanValue":true}}}' && echo "Administrador liberado: $ADM"
done
cd ~/bb && npx -y firebase-tools@latest deploy --only firestore:rules,firestore:indexes,functions --project $P --non-interactive --force
echo
echo "PRONTO: regras, índices e funções publicados."
