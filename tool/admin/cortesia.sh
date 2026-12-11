#!/usr/bin/env bash
# Cortesia de assinatura para a barbearia de um dono (pelo e-mail de login dele).
# Rodar no Cloud Shell, logado com a conta dona do projeto Firebase (jonaelrenato@gmail.com):
#   curl -sL https://raw.githubusercontent.com/renatotnegrao-hankx/BarberBill/main/tool/admin/cortesia.sh | bash -s -- EMAIL PLANO DIAS
# PLANO: basic | standard | premium | premium_wa (padrão premium_wa). DIAS: padrão 60.
set -e
P=barberbill-4c64d
EMAIL=$(printf '%s' "${1:?Informe o e-mail do dono}" | tr 'A-Z' 'a-z')
PLANO=${2:-premium_wa}
DIAS=${3:-60}
case "$PLANO" in basic|standard|premium|premium_wa) ;; *) echo "Plano inválido: $PLANO"; exit 1;; esac
T=$(gcloud auth print-access-token)
H=(-H "Authorization: Bearer $T" -H "Content-Type: application/json" -H "x-goog-user-project: $P")
API="https://firestore.googleapis.com/v1/projects/$P/databases/(default)/documents"

busca() { # campo valor -> nomes dos documentos
  curl -s -X POST "${H[@]}" "$API:runQuery" -d "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"barbearias\"}],\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"$1\"},\"op\":\"EQUAL\",\"value\":{\"stringValue\":\"$2\"}}},\"limit\":5}}" |
    python3 -c 'import sys,json
for r in json.load(sys.stdin):
    d=r.get("document")
    if d: print(d["name"])'
}

DOCS=$(busca donoEmail "$EMAIL")
if [ -z "$DOCS" ]; then
  # pelo usuário do login (uid) -> donoUid
  UID_=$(curl -s -X POST "${H[@]}" "https://identitytoolkit.googleapis.com/v1/projects/$P/accounts:lookup" -d "{\"email\":[\"$EMAIL\"]}" |
    python3 -c 'import sys,json; u=json.load(sys.stdin).get("users") or [{}]; print(u[0].get("localId",""))')
  [ -n "$UID_" ] && DOCS=$(busca donoUid "$UID_")
fi
if [ -z "$DOCS" ]; then echo "Nenhuma barbearia encontrada para $EMAIL (o e-mail é de dono de barbearia?)."; exit 1; fi

ATE=$(date -u -d "+$DIAS days" +%Y-%m-%dT%H:%M:%SZ)
for NOME in $DOCS; do
  R=$(curl -s -X PATCH "${H[@]}" \
    "https://firestore.googleapis.com/v1/$NOME?updateMask.fieldPaths=assinaturaAte&updateMask.fieldPaths=assinaturaPlano&updateMask.fieldPaths=assinaturaOrigem&updateMask.fieldPaths=assinaturaCiclo&updateMask.fieldPaths=assinaturaStatus" \
    -d "{\"fields\":{\"assinaturaAte\":{\"timestampValue\":\"$ATE\"},\"assinaturaPlano\":{\"stringValue\":\"$PLANO\"},\"assinaturaOrigem\":{\"stringValue\":\"cortesia\"},\"assinaturaCiclo\":{\"stringValue\":\"cortesia\"},\"assinaturaStatus\":{\"stringValue\":\"CORTESIA\"}}}")
  echo "$R" | python3 -c 'import sys,json
d=json.load(sys.stdin)
if "error" in d: print("ERRO:", d["error"].get("message")); sys.exit(1)
f=d["fields"]; print("OK:", f.get("nome",{}).get("stringValue","(sem nome)"), "-> plano", f["assinaturaPlano"]["stringValue"], "até", f["assinaturaAte"]["timestampValue"][:10])'
done
echo "PRONTO: cortesia de $DIAS dias no plano $PLANO para $EMAIL."
