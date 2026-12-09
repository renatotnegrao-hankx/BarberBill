#!/bin/bash
# Exclui DE VEZ uma barbearia da base (Cloud Shell, conta dona do projeto).
# Uso: bash excluir_barbearia.sh "parte do nome"
# 1) procura barbearias cujo nome contém o texto e mostra o que achou (id, nome, dono, quantidades);
# 2) só apaga depois de você digitar o id e EXCLUIR;
# 3) apaga a barbearia com tudo dentro (agenda, clientes, caixa, financeiro, equipe, O.S. ...),
#    os aluguéis de cadeira e cobranças dela, e desliga o dono e a equipe dessa barbearia (as contas de login continuam).
set -e
P=barberbill-4c64d
BUSCA="$1"
[ -z "$BUSCA" ] && { echo 'Uso: bash excluir_barbearia.sh "nome"'; exit 1; }
gcloud config set project $P >/dev/null 2>&1
export TOKEN=$(gcloud auth print-access-token) P BUSCA
python3 - <<'PY'
import json, os, sys, urllib.request
P=os.environ['P']; T=os.environ['TOKEN']; busca=os.environ['BUSCA'].lower()
base=f'https://firestore.googleapis.com/v1/projects/{P}/databases/(default)/documents'
def req(url, metodo='GET', corpo=None):
    r=urllib.request.Request(url, method=metodo, data=None if corpo is None else json.dumps(corpo).encode(),
        headers={'Authorization':'Bearer '+T,'Content-Type':'application/json'})
    with urllib.request.urlopen(r) as f: return json.loads(f.read() or b'{}')
def val(c):
    if not c: return ''
    return next(iter(c.values()))
achadas=[]; tok=''
while True:
    j=req(f'{base}/barbearias?pageSize=300'+(f'&pageToken={tok}' if tok else ''))
    for d in j.get('documents',[]):
        f=d.get('fields',{}); nome=str(val(f.get('nome')))
        if busca in nome.lower(): achadas.append((d['name'].split('/')[-1], nome, str(val(f.get('donoEmail')))))
    tok=j.get('nextPageToken','')
    if not tok: break
if not achadas: print('Nenhuma barbearia com esse nome.'); sys.exit(1)
def conta(bid, sub):
    q={'structuredQuery':{'from':[{'collectionId':sub}],'select':{'fields':[]}}}
    r=req(f'{base}/barbearias/{bid}:runQuery','POST',q)
    return sum(1 for x in r if 'document' in x)
print('\nBarbearias encontradas:')
for bid,nome,dono in achadas:
    print(f'  id: {bid}\n     nome: {nome}\n     dono: {dono}\n     agendamentos: {conta(bid,"agendamentos")} • clientes: {conta(bid,"clientes")} • equipe: {conta(bid,"profissionais")}\n')
open('/tmp/bb_achadas.json','w').write(json.dumps(achadas))
PY
echo
# descarta Enter que tenha sobrado da colagem do comando (senão a pergunta já sai respondida em branco)
while read -r -t 0.5 _ </dev/tty; do :; done
read -r -p "Digite o id da barbearia que quer EXCLUIR, ou TODAS para todas da lista (Enter cancela): " ESCOLHA </dev/tty
[ -z "$ESCOLHA" ] && { echo "Cancelado. Nada foi apagado."; exit 0; }
if [ "$ESCOLHA" = "TODAS" ]; then
  IDS=$(python3 -c "import json; print(' '.join(x[0] for x in json.load(open('/tmp/bb_achadas.json'))))")
else
  python3 -c "import json,sys; a=json.load(open('/tmp/bb_achadas.json')); sys.exit(0 if any(x[0]=='$ESCOLHA' for x in a) else 1)" || { echo "Esse id não está na lista. Nada foi apagado."; exit 1; }
  IDS="$ESCOLHA"
fi
N=$(echo $IDS | wc -w)
read -r -p "Isto apaga $N barbearia(s) e tudo delas, sem volta. Digite EXCLUIR para confirmar: " OK </dev/tty
[ "$OK" != "EXCLUIR" ] && { echo "Cancelado. Nada foi apagado."; exit 0; }
for BID in $IDS; do
echo "Apagando a barbearia $BID e tudo dentro dela..."
npx -y firebase-tools@latest firestore:delete "barbearias/$BID" --recursive --force --project $P
export BID
python3 - <<'PY'
import json, os, urllib.request
P=os.environ['P']; T=os.environ['TOKEN']; bid=os.environ['BID']
base=f'https://firestore.googleapis.com/v1/projects/{P}/databases/(default)/documents'
def req(url, metodo='GET', corpo=None):
    r=urllib.request.Request(url, method=metodo, data=None if corpo is None else json.dumps(corpo).encode(),
        headers={'Authorization':'Bearer '+T,'Content-Type':'application/json'})
    with urllib.request.urlopen(r) as f: return json.loads(f.read() or b'{}')
def onde(col, campo):
    q={'structuredQuery':{'from':[{'collectionId':col}],'where':{'fieldFilter':{'field':{'fieldPath':campo},'op':'EQUAL','value':{'stringValue':bid}}}}}
    return [x['document']['name'] for x in req(f'{base}:runQuery','POST',q) if 'document' in x]
n=0
for nome in onde('alugueis','barbeariaId')+onde('cobrancas','barbeariaId'):
    req('https://firestore.googleapis.com/v1/'+nome,'DELETE'); n+=1
print(f'Aluguéis e cobranças apagados: {n}')
u=0
for nome in onde('users','barbeariaId'):
    req('https://firestore.googleapis.com/v1/'+nome+'?updateMask.fieldPaths=barbeariaId&updateMask.fieldPaths=role','PATCH',{'fields':{'role':{'stringValue':'cliente'}}}); u+=1
print(f'Contas desligadas dessa barbearia (viram cliente; o login continua): {u}')
PY
done
echo "PRONTO: $N barbearia(s) excluída(s)."
