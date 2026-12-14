#!/bin/bash
# Prepara o login com Google no Firebase do BarberBills (rodar no Cloud Shell):
#   curl -sL https://raw.githubusercontent.com/renatotnegrao-hankx/BarberBill/<commit>/tool/auth/configurar_login.sh | bash
# 1) cadastra as impressões digitais (SHA) do app Android (chave do Google Play + chave de upload)
# 2) garante que barberbills.com.br pode abrir a janela de login
# 3) mostra se o login com Google já está ligado
set -e
P=barberbill-4c64d
PKG=com.barberbill.pro
FB="npx -y firebase-tools@latest"
gcloud config set project $P >/dev/null 2>&1
echo "== Login com Google no BarberBills =="
APP=$($FB apps:list ANDROID --project $P 2>/dev/null | grep "$PKG" | grep -o '1:[0-9]*:android:[0-9a-f]*' | head -1)
if [ -z "$APP" ]; then echo "Não achei o app Android $PKG no Firebase."; exit 1; fi
echo "App Android: $APP"
for SHA in \
  02:AC:C3:3C:81:A7:13:97:03:36:67:F0:28:27:E4:CD:2D:D0:71:09 \
  3D:38:E6:0F:48:4F:16:F8:4C:5B:1A:65:14:38:74:56:3A:2E:22:14:96:03:66:B8:3D:6A:ED:84:D5:34:5F:21 \
  10:39:A2:1F:5E:96:57:AA:89:D7:21:F1:1E:EA:71:26:FB:6F:C1:D1:17:A4:90:3C:47:FE:94:BB:C9:49:3A:EF \
  45:BD:48:B4:5D:D2:F4:72:6F:D9:E0:4A:19:6E:7A:D3:76:3C:76:06 \
  68:94:6D:02:4B:99:56:80:66:D9:40:19:B3:6E:A9:47:17:10:0E:9D:3F:9B:5C:82:96:D5:AD:79:9C:9F:4A:89 ; do
  if $FB apps:android:sha:create "$APP" "$SHA" --project $P >/dev/null 2>&1; then echo "  SHA cadastrada: ${SHA:0:11}..."; else echo "  SHA já existia: ${SHA:0:11}..."; fi
done
T=$(gcloud auth print-access-token)
URL="https://identitytoolkit.googleapis.com/admin/v2/projects/$P/config"
CFG=$(curl -s -H "Authorization: Bearer $T" -H "X-Goog-User-Project: $P" "$URL")
NOVO=$(printf '%s' "$CFG" | python3 -c '
import json,sys
c=json.load(sys.stdin); d=c.get("authorizedDomains",[])
for x in ["barberbills.com.br","www.barberbills.com.br"]:
    if x not in d: d.append(x)
print(json.dumps({"authorizedDomains":d}))')
curl -s -X PATCH -H "Authorization: Bearer $T" -H "X-Goog-User-Project: $P" -H "Content-Type: application/json" \
  "$URL?updateMask=authorizedDomains" -d "$NOVO" >/dev/null && echo "Domínios do site liberados para o login."
G=$(curl -s -H "Authorization: Bearer $T" -H "X-Goog-User-Project: $P" \
  "https://identitytoolkit.googleapis.com/admin/v2/projects/$P/defaultSupportedIdpConfigs/google.com" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("enabled", False))' 2>/dev/null || echo False)
echo
if [ "$G" = "True" ]; then echo "PRONTO: login com Google ligado."; else
  echo "FALTA 1 PASSO: ligar o Google em https://console.firebase.google.com/project/$P/authentication/providers"
  echo "  (Adicionar novo provedor > Google > Ativar > escolha o e-mail de suporte > Salvar)"; fi
