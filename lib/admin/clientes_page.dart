import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/chat_pages.dart';
import '../core/config.dart';
import '../core/pacotes_service.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Clientes da barbearia: os que usam o app BarberBills (favoritaram ou agendaram) e os cadastrados à mão.
/// Dá para cadastrar, editar e excluir.
class ClientesPage extends StatefulWidget {
  const ClientesPage({super.key});
  @override
  State<ClientesPage> createState() => _ClientesPageState();
}

class _ClientesPageState extends State<ClientesPage> {
  String _busca = '';

  /// Cadastra (d == null) ou edita um cliente. Cliente do app: os dados alterados valem só nesta barbearia.
  Future<void> _form([Doc? d]) async {
    final m = d?.data() ?? {};
    final doApp = d != null && m['manual'] != true;
    final nome = TextEditingController(text: str(m['nome']));
    final tel = TextEditingController(text: str(m['telefone']));
    final email = TextEditingController(text: str(m['email']));
    final obs = TextEditingController(text: str(m['obs']));
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(d == null ? 'Novo cliente' : 'Editar cliente'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (doApp)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('Este cliente usa o app. As alterações valem só para a sua barbearia.',
                    style: TextStyle(color: textoSuave, fontSize: 12.5)),
              ),
            TextFormField(
              controller: nome,
              textCapitalization: TextCapitalization.words,
              decoration: rotulo('Nome'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Informe o nome' : null,
            ),
            espaco,
            TextFormField(controller: tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone / WhatsApp')),
            espaco,
            TextFormField(
              controller: email,
              enabled: !doApp,
              keyboardType: TextInputType.emailAddress,
              decoration: rotulo('E-mail (opcional)'),
              validator: (v) => (v ?? '').trim().isNotEmpty && !(v ?? '').contains('@') ? 'E-mail inválido' : null,
            ),
            espaco,
            TextFormField(controller: obs, maxLines: 3, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Observações (opcional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(c, true);
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final dados = <String, dynamic>{
      'nome': nome.text.trim(),
      'telefone': tel.text.trim(),
      'obs': obs.text.trim(),
      if (!doApp) 'email': email.text.trim().toLowerCase(),
    };
    try {
      if (d == null) {
        await col('clientes').doc().set({...dados, 'manual': true, 'criadoEm': FieldValue.serverTimestamp()});
        if (mounted) aviso(context, 'Cliente cadastrado.');
      } else {
        await d.reference.update(dados);
        if (mounted) aviso(context, 'Cliente atualizado.');
      }
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível salvar: $e');
    }
  }

  Future<void> _excluir(Doc d) => excluirCadastro(context, d.reference,
      tipo: 'cliente',
      nome: str(d.data()['nome']),
      detalhe: d.data()['manual'] == true
          ? 'Os atendimentos já feitos continuam no histórico.'
          : 'Ele sai da sua lista de clientes, mas continua com o app. Se agendar de novo, volta para a lista.');

  Future<void> _acoes(Doc d) async {
    final m = d.data();
    final tel = str(m['telefone']).replaceAll(RegExp(r'\D'), '');
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(str(m['nome']), style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text([str(m['email']), str(m['telefone']), str(m['obs'])].where((x) => x.isNotEmpty).join('\n')), isThreeLine: true),
          if (tel.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.chat, color: Color(0xFF25D366)),
              title: const Text('Chamar no WhatsApp'),
              onTap: () {
                Navigator.pop(c);
                launchUrl(Uri.parse('https://wa.me/${tel.length <= 11 ? '55$tel' : tel}'), mode: LaunchMode.externalApplication);
              },
            ),
          if (m['manual'] != true) ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('Conversar pelo Atendimento do app'),
            onTap: () {
              Navigator.pop(c);
              Navigator.push(context, MaterialPageRoute(builder: (_) => ChatPage(clienteUid: d.id, titulo: str(m['nome']), souAdmin: true)));
            },
          ),
          ListTile(
            leading: const Icon(Icons.card_giftcard),
            title: const Text('Pacotes e créditos'),
            onTap: () {
              Navigator.pop(c);
              abrirTela(context, 'Pacotes de ${str(m['nome'])}', _PacotesCliente(id: d.id));
            },
          ),
          ListTile(
            leading: const Icon(Icons.history),
            title: const Text('Histórico de atendimentos'),
            onTap: () {
              Navigator.pop(c);
              abrirTela(context, str(m['nome']), _Historico(uid: d.id));
            },
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Editar'),
            onTap: () {
              Navigator.pop(c);
              _form(d);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline, color: vermelho),
            title: const Text('Excluir', style: TextStyle(color: vermelho)),
            onTap: () {
              Navigator.pop(c);
              _excluir(d);
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novoCliente',
        icon: const Icon(Icons.person_add),
        label: const Text('Novo cliente'),
        onPressed: () => _form(),
      ),
      body: _lista(),
    );
  }

  Widget _lista() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('clientes').snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final todos = s.data!.docs.toList()
          ..sort((a, b) => str(a.data()['nome']).toLowerCase().compareTo(str(b.data()['nome']).toLowerCase()));
        final lista = todos
            .where((d) => _busca.isEmpty || '${d.data()['nome']} ${d.data()['email']} ${d.data()['telefone']}'.toLowerCase().contains(_busca))
            .toList();
        return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar cliente'),
              onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
            ),
          ),
          Secao('${todos.length} cliente(s)'),
          if (lista.isEmpty) const Vazio('Cadastre seus clientes em "Novo cliente". Quem usa o app BarberBills e favorita (ou agenda na) sua barbearia aparece aqui sozinho.', icone: Icons.people),
          for (final d in lista)
            ListTile(
              onTap: () => _acoes(d),
              leading: CircleAvatar(
                backgroundColor: corDoNome(str(d.data()['nome'])),
                child: Text(
                  str(d.data()['nome']).split(' ').where((x) => x.isNotEmpty).take(2).map((x) => x[0].toUpperCase()).join(),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ),
              title: Text(str(d.data()['nome'])),
              subtitle: Text('${str(d.data()['telefone']).isEmpty ? str(d.data()['email']) : str(d.data()['telefone'])}'
                  '${d.data()['manual'] == true ? '' : ' • usa o app'}'),
              trailing: MenuCadastro(nome: str(d.data()['nome']), onEditar: () => _form(d), onExcluir: () => _excluir(d)),
            ),
        ]);
      },
    );
  }
}

class _Historico extends StatelessWidget {
  final String uid;
  const _Historico({required this.uid});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('agendamentos').where('clienteUid', isEqualTo: uid).snapshots(),
      builder: (c, s) {
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs.toList()..sort((a, b) => toDate(b.data()['data'])!.compareTo(toDate(a.data()['data'])!));
        if (docs.isEmpty) return const Vazio('Nenhum atendimento ainda.');
        return ListView(children: [
          for (final d in docs)
            ListTile(
              title: Text('${fmtDataHora(toDate(d.data()['data'])!)} • ${d.data()['servicoNome']}'),
              subtitle: Text('${d.data()['profissionalNome']} • ${switch (str(d.data()['status'])) {
                'concluido' => 'Concluído',
                'cancelado' => 'Cancelado',
                _ => 'Agendado',
              }}'),
              trailing: Text(brl(toDouble(d.data()['valor']))),
            ),
        ]);
      },
    );
  }
}

/// Pacotes do cliente: saldo de cada serviço, validade e o histórico de usos.
class _PacotesCliente extends StatelessWidget {
  final String id;
  const _PacotesCliente({required this.id});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Doc>>(
      future: () async {
        final a = (await PacotesService.vendas.where('clienteId', isEqualTo: id).get()).docs;
        final b = (await PacotesService.vendas.where('clienteUid', isEqualTo: id).get()).docs;
        final m = {for (final d in [...a, ...b]) d.id: d};
        return m.values.toList()..sort((x, y) => toDate(y.data()['vendidoEm'])!.compareTo(toDate(x.data()['vendidoEm'])!));
      }(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        if (s.data!.isEmpty) return const Vazio('Este cliente ainda não comprou pacotes. Venda pela comanda (Lançar consumo › Vender pacote).', icone: Icons.card_giftcard);
        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          for (final d in s.data!)
            Card(
              child: ListTile(
                leading: Icon(Icons.card_giftcard, color: PacotesService.utilizavel(d.data()) ? verdeOk : textoSuave),
                title: Text('${d.data()['pacoteNome']} — ${PacotesService.saldo(d.data())} de ${PacotesService.creditosTotais(d.data())} crédito(s)',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${PacotesService.resumoSaldo(d.data())}\n'
                    'Comprado em ${fmtData(toDate(d.data()['vendidoEm'])!)} por ${brl(toDouble(d.data()['valorVenda']))} (Comanda ${d.data()['osNumero']})'
                    '${toDate(d.data()['validadeAte']) != null ? ' • ${PacotesService.vencido(d.data()) ? 'venceu' : 'vale até'} ${fmtData(toDate(d.data()['validadeAte'])!)}' : ''}'
                    '${d.data()['status'] == 'estornado' ? ' • ESTORNADO' : (d.data()['status'] == 'esgotado' ? ' • todos os créditos usados' : '')}'),
                isThreeLine: true,
              ),
            ),
        ]);
      },
    );
  }
}
