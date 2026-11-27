# BarberBill — dois apps, um só banco de dados

- **BarberBill Pro no computador**: a mesma versão da barbearia abre no navegador (GitHub Pages), com menu lateral e a agenda de todos os barbeiros lado a lado. Usa o mesmo banco de dados do celular.

- **BarberBill Pro** (`com.barberbill.pro`) — app da barbearia. 30 dias grátis, depois **R$ 44,90/mês** ou **R$ 399,90/ano** (assinatura no Google Play).
- **BarberBill** (`com.barberbill.cliente`) — app do cliente, **grátis**: escolhe a barbearia, agenda, vê pacotes e conversa no chat.

Os dois usam o mesmo projeto Firebase. Cada barbearia tem seus dados separados (`barbearias/{id}/...`).

## O que tem no BarberBill Pro (no jeito do Appsico + barbearia)
- **Início**: saudação, atendimentos de hoje, próximo cliente, aviso de lembretes e grade de atalhos.
- **Barbearia com um só celular** (Menu › Empresa): o Início mostra um carrossel de barbeiros — o do meio fica maior e destacado, os laterais menores. Tocando num lateral (ou deslizando), ele vem para o meio; tocando no do meio, abre a agenda dele hora a hora.
- **Foto do barbeiro**: no cadastro do profissional (Equipe e comissões), escolha a foto da galeria ou tire na hora. Ela aparece no Início, na agenda e no app do cliente. Na agenda, deslize o dedo para o lado para passar de um barbeiro para outro.
- **Estoque com entrada e saída na mesma tela**: botões Entrada, Saída e Nota fiscal no topo e − / + em cada item; no formulário dá para trocar entre Entrada e Saída (com motivo da saída).
- **Venda de consumíveis no caixa** (cerveja, refrigerante, salgadinho...): cadastre o item no Estoque com "preço de venda"; no Caixa, toque no copo, escolha as quantidades e registre. A venda entra no caixa, no fluxo de caixa e no relatório do contador, e dá baixa no estoque.
- **Capa e logo da barbearia** (Menu): capa larga com foto do salão ("Adicionar capa") e logo arredondado sobreposto, com nome e endereço ao lado. O mesmo cabeçalho aparece para o cliente no app dele.
- **Bloquear agenda** (botão ⛔ na Agenda, Menu › Bloquear agenda ou atalho no Início): escolha o barbeiro e bloqueie **um período** (ex.: 12h às 14h), **um dia inteiro** ou **vários dias** (férias), com o motivo (folga, férias, consulta, curso...). Os horários somem do app do cliente, aparecem cinza na agenda e o app avisa se já havia atendimentos marcados. Na mesma tela ficam os bloqueios futuros, com o botão **Desbloquear**.
- **Temas de cor**: 8 opções em Menu › Empresa (azul-marinho, preto e dourado, verde, vinho, grafite, roxo, caramelo e vermelho barbearia). O app do cliente usa o tema da barbearia aberta.
- **App do cliente**: abertura com o logo esmaecendo → login → **Minhas barbearias** (favoritas com estrela) e filtro por nome, bairro ou cidade para encontrar outras, com a opção "Abertas hoje". Ao agendar, a barbearia vira favorita automaticamente.
- **Agenda**: calendário do mês (horário + nome em cada dia) e, tocando no dia, **hora a hora por barbeiro**, com linha do horário atual, bloqueio de horário e remarcação.
- **Lembretes**: envia a confirmação pelo **WhatsApp** com mensagem personalizável, marca "Confirmou" e "Remarcar".
- **O.S. (ordem de serviço)**: serviços, produtos e gorjeta. Ao **finalizar**: entra no caixa, gera a **comissão** de cada barbeiro, dá **baixa no estoque** (materiais do serviço e produtos vendidos) e conclui o agendamento.
- **Caixa** do dia: movimentações, entrada, saída, valor inicial, saldo por forma de pagamento e encerramento.
- **Financeiro**: calendário financeiro (entradas, saídas e saldo de cada dia) ou tabela; recebido, pago, saldo acumulado, a receber, a pagar e vencidas; **contas a receber e a pagar** (com repetição mensal).
- **Relatório do contador**: recebimentos, despesas e resultado do mês, com envio em planilha (CSV).
- **Estoque**: materiais com mínimo, **entrada por nota fiscal** (digitada ou **XML da NF-e**, já lançando a conta a pagar), entrada manual, **baixa de consumo** e preço de venda.
- **Equipe e comissões**: barbeiros terceirizados com % de comissão; **fechamento por período que lança sozinho em Contas a Pagar**; histórico.
- **Horário de trabalho**: jornada de cada barbeiro (até 3 períodos por dia) — o app do cliente só mostra horários dentro dela.
- **Serviços e pacotes**, **clientes** (com WhatsApp, chat e histórico), **chat** e **Empresa** (logo, nome, endereço, horário, CNPJ).
- **Assinatura**: teste grátis de 30 dias; depois, sem assinatura, o app fica em **modo consulta** (vê tudo, não grava nada novo).
- **Painel do administrador** (só para você): todas as barbearias, quem está em teste/assinante/vencida, **+15 dias de teste**, **cortesia** (30, 90 dias ou 1 ano), **pagamento por Pix (+1 mês)** e bloqueio. Nunca mostra os dados internos das barbearias.

---

## Passo a passo (uns 30 minutos)

### 1. Firebase — ✅ JÁ FEITO
O projeto **BarberBill** (`barberbill-4c64d`, conta jonaelrenato@gmail.com) já está criado e configurado:
apps Pro, Cliente e Web; login por e-mail/senha e anônimo; banco em São Paulo; regras publicadas;
você cadastrado como administrador. Os arquivos `google-services.json` e `firebase-web.txt`
já estão nesta pasta. **Pule para o passo 2.** (O roteiro abaixo fica só como referência.)

1. **console.firebase.google.com** → **Criar projeto** (nome: BarberBill).
2. Adicione **dois apps Android** no mesmo projeto (ícone do Android → *Adicionar app*):
   - `com.barberbill.pro`
   - `com.barberbill.cliente`
3. Depois de adicionar os dois, baixe o **`google-services.json`** (Configurações do projeto → Seus apps → qualquer um dos dois → *google-services.json*). Ele já vem com os dois apps.
4. **Authentication** → *Vamos começar* → ative **E-mail/senha**. Ative também **Anônimo** (é o que faz o botão *Ver demonstração* funcionar).
5. **Firestore Database** → *Criar banco de dados* → região **southamerica-east1 (São Paulo)** → modo produção.
6. Aba **Regras** → apague tudo, cole o arquivo `firestore.rules` → **Publicar**.
7. **Versão para computador:** em *Configurações do projeto → Seus apps*, clique no ícone **</>** (Web) → apelido `BarberBill Pro Web` → Registrar. Copie o bloco `firebaseConfig = { ... }` que aparece e salve num arquivo de texto chamado **`firebase-web.txt`** (na pasta principal, junto do `pubspec.yaml`).
8. Para ter o **Painel do administrador**: no Firestore → *Iniciar coleção* → ID da coleção `admins` → ID do documento = **seu e-mail em letras minúsculas** → um campo qualquer (ex.: `ativo` = `true`) → Salvar.

### 2. Gerar os APKs e a versão para computador (no GitHub, automático)
1. Crie um repositório **público** `BarberBill` no GitHub (como o do Appsico). As chaves do Firebase não são senhas: quem protege os dados são as regras do passo 1.6.
2. No repositório: **Settings → Pages → Source: GitHub Actions**.
3. Envie **todos os arquivos desta pasta** + o **`google-services.json`** + o **`firebase-web.txt`** (na pasta principal). Inclua a pasta oculta **`.github`**.
4. Em uns 15 minutos:
   - aba **Releases**: **BarberBill-Pro.apk** e **BarberBill-Cliente.apk**;
   - versão para computador em **https://SEU-USUARIO.github.io/BarberBill/**.
5. No Firebase → **Authentication → Configurações → Domínios autorizados** → adicione `SEU-USUARIO.github.io` (sem isso o login no computador é recusado).

### 3. Primeiro uso
- Instale o **BarberBill Pro** → *Criar uma conta* → preencha seu nome e o da barbearia → começa o teste de 30 dias.
- Menu → **Empresa** (logo e dados), **Equipe e comissões** (barbeiros), **Horário de trabalho**, **Serviços e pacotes** e **Estoque**.
- Os clientes instalam o **BarberBill**, criam a conta e escolhem a sua barbearia.

### 4. Cobrança pelo Google Play (R$ 44,90/mês ou R$ 399,90/ano)
- Crie a conta de desenvolvedor, publique o **BarberBill Pro** e crie **duas assinaturas**: ID `barberbill_pro_mensal` (R$ 44,90, renovação mensal) e ID `barberbill_pro_anual` (R$ 399,90, renovação anual).
- Enquanto isso, use o **Painel do administrador → Registrar pagamento por Pix (+1 mês)** ou **Cortesia**.
- Antes de abrir ao público, o ideal é conferir as compras no servidor (Cloud Function), para evitar fraude de usuários avançados.

### Observações
- A fonte do app é 10% menor que a do celular para caber mais informação; se o usuário aumentar a fonte no Android, o app acompanha.
- No computador não dá para assinar pelo Google Play: assine pelo app no celular (mesma conta) e o acesso vale nos dois.
- Em telas largas (computador ou tablet deitado) o Pro mostra o menu lateral; no celular, a barra de baixo.
- Os APKs são assinados com chave de teste (instalação direta). Para a Play Store é preciso gerar o AAB com sua chave de upload.
- Se alguma tela mostrar um erro com um link do Firebase pedindo "índice", é só abrir o link e clicar em **Criar índice**.


## Modo demonstração (para mostrar aos clientes)

Na tela de entrada do **BarberBill Pro** há o botão amarelo **"Ver demonstração (dados de exemplo)"**.
Ele abre, sem cadastro, a *Barbearia Dom Bigode (demonstração)* já preenchida com:

- 4 barbeiros com comissão (50%, 45%, 45%, 40%) e o modo "um só celular" ligado;
- 8 serviços (com baixa automática de materiais) e 3 pacotes;
- estoque com 10 itens, incluindo cervejas, refrigerantes, café e salgadinhos para venda;
- 12 clientes;
- agenda cheia hoje e nos próximos dias, mais um bloqueio de agenda de exemplo;
- cerca de 30 dias de histórico: O.S. fechadas, caixa, vendas de consumíveis, comissões;
- contas a pagar (aluguel, luz, internet, contador), umas pagas e outras em aberto.

Uma faixa amarela no topo avisa *"Modo demonstração — dados fictícios"*, com o botão **Sair da demo**.
Cada vez que alguém toca em *Ver demonstração*, nasce uma barbearia nova e limpa, então
o cliente pode mexer à vontade sem estragar nada. Essas barbearias de demonstração **não aparecem**
na busca do app do cliente.

## Perfil barbeiro (acesso de cada barbeiro da equipe)

Continua sendo **o mesmo app BarberBill Pro** — não existe um terceiro APK.

1. O dono abre **Menu > Equipe e comissões**, edita o barbeiro e preenche **"E-mail de acesso ao app"**.
2. O barbeiro instala o **BarberBill Pro** e cria a conta **com esse mesmo e-mail** (o nome da barbearia pode ficar em branco).
3. Aparece o convite **"Entrar na equipe"**. Pronto: ele vê só a **agenda dele** (marcar, cancelar e bloquear horários) e as **comissões dele**.

O barbeiro **não** vê caixa, O.S., estoque, financeiro, clientes de outros barbeiros nem a agenda dos colegas.
Para tirar o acesso, o dono apaga o e-mail do barbeiro na Equipe — vale na hora.
(No Firebase já foi criado o índice `agendamentos: profissionalId + data`, necessário para a agenda do barbeiro.)

## Aluguel de cadeiras (a BarberBill fica com 2%)

**Dono da barbearia** — Menu › **Aluguel de cadeiras**:
- **Cadeiras**: liga "Oferecer cadeiras para aluguel" e cadastra cada cadeira com preço da **diária**, do **turno** (manhã ou tarde) e/ou do **mês**.
- **Pedidos**: confirma ou recusa. Ao confirmar, o valor entra em **Contas a Receber** e a **taxa de 2% da BarberBill** entra em **Contas a Pagar** (vence dia 10 do mês seguinte).
- **Taxa**: total do mês e sua chave Pix para pagar.

**Barbeiro que quer alugar** (qualquer um, sem assinatura): instala o **BarberBill Pro**, cria a conta e toca em **"Alugar uma cadeira"** (ou, se já for barbeiro de uma equipe, em Perfil › "Alugar cadeira em outra barbearia"). Busca a barbearia, escolhe datas/turnos/mês e pede. Datas já alugadas aparecem riscadas e o banco impede reserva dupla.

**Você (administrador)** — Painel do administrador › **Taxas de aluguel de cadeiras**: vê quanto cada barbearia deve no mês, marca como **pago** quando receber e cadastra a **sua chave Pix** (aparece para os donos).

O pagamento do aluguel em si é combinado entre o dono e o barbeiro. O banco confere que o valor do pedido bate com o preço da cadeira, para a taxa não ser burlada.

## Google Play (conta de desenvolvedor KidsBill)

Os apps **BarberBill Pro** (`com.barberbill.pro`) e **BarberBill** (`com.barberbill.cliente`) já estão criados no Play Console.
Para o GitHub gerar os arquivos **.aab assinados** (formato que o Play exige), cadastre os 4 segredos do arquivo
`SEGREDOS-GITHUB.txt` (recebido no chat — **nunca** coloque no repositório) em
Settings › Secrets and variables › Actions. A cada envio, os .aab aparecem na aba Releases.

Política de Privacidade (para o Play): https://renatotnegrao-hankx.github.io/BarberBill/privacidade.html
