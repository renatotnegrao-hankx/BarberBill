import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/chat_pages.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Clientes que favoritaram ou agendaram nesta barbearia pelo app BarberBills (grátis para eles).
class ClientesPage extends StatefulWidget {
  const ClientesPage({super.key});
  @override
  State<ClientesPage> createState() => _ClientesPageState();
}

class _ClientesPageState extends State<ClientesPage> {
  String _busca = '';

  Future<void> _acoes(Doc d) async {
    final m = d.data();
    final tel = str(m['telefone']).replaceAll(RegExp(r'\D'), '');
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(str(m['nome']), style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${m['email']}\n${str(m['telefone'])}'), isThreeLine: true),
          if (tel.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.chat, color: Color(0xFF25D366)),
              title: const Text('Chamar no WhatsApp'),
              onTap: () {
                Navigator.pop(c);
                launchUrl(Uri.parse('https://wa.me/${tel.length <= 11 ? '55$tel' : tel}'), mode: LaunchMode.externalApplication);
              },
            ),
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('Conversar pelo chat do app'),
            onTap: () {
              Navigator.pop(c);
              Navigator.push(context, MaterialPageRoute(builder: (_) => ChatPage(clienteUid: d.id, titulo: str(m['nome']), souAdmin: true)));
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
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
        return ListView(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar cliente'),
              onChanged: (v) => setState(() => _busca = v.trim().toLowerCase()),
            ),
          ),
          Secao('${todos.length} cliente(s) no app'),
          if (lista.isEmpty) const Vazio('Quando seus clientes baixarem o app BarberBills e favoritarem (ou agendarem na) sua barbearia, eles aparecem aqui.', icone: Icons.people),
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
              subtitle: Text(str(d.data()['telefone']).isEmpty ? str(d.data()['email']) : str(d.data()['telefone'])),
              trailing: const Icon(Icons.chevron_right),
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
