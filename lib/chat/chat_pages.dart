import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/util.dart';
import '../core/widgets.dart';

/// Envia uma mensagem na conversa do cliente com a barbearia.
Future<void> enviarMensagem({
  required String clienteUid,
  required String texto,
  required bool souAdmin,
  String? clienteNome,
}) async {
  final t = texto.trim();
  if (t.isEmpty) return;
  final chat = col('chats').doc(clienteUid);
  final batch = db.batch();
  batch.set(chat.collection('msgs').doc(), {
    'texto': t,
    'deAdmin': souAdmin,
    'autorUid': auth.currentUser?.uid,
    'em': FieldValue.serverTimestamp(),
  });
  batch.set(
    chat,
    {
      'clienteUid': clienteUid,
      if (clienteNome != null) 'clienteNome': clienteNome,
      'ultimaMsg': t,
      'atualizadoEm': FieldValue.serverTimestamp(),
      (souAdmin ? 'naoLidasCliente' : 'naoLidasAdmin'): FieldValue.increment(1),
    },
    SetOptions(merge: true),
  );
  await batch.commit();
}

class ChatPage extends StatefulWidget {
  final String clienteUid;
  final String titulo;
  final bool souAdmin;
  final String? clienteNome;
  final bool comAppBar;
  const ChatPage({
    super.key,
    required this.clienteUid,
    required this.titulo,
    required this.souAdmin,
    this.clienteNome,
    this.comAppBar = true,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _ctl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _marcarLidas();
  }

  void _marcarLidas() {
    col('chats').doc(widget.clienteUid).set(
      {(widget.souAdmin ? 'naoLidasAdmin' : 'naoLidasCliente'): 0},
      SetOptions(merge: true),
    ).catchError((_) {});
  }

  Future<void> _enviar() async {
    final t = _ctl.text;
    _ctl.clear();
    try {
      await enviarMensagem(
        clienteUid: widget.clienteUid,
        texto: t,
        souAdmin: widget.souAdmin,
        clienteNome: widget.souAdmin ? null : widget.clienteNome,
      );
    } catch (e) {
      if (mounted) aviso(context, 'Mensagem não enviada: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cor = Theme.of(context).colorScheme.primary;
    final corpo = Column(children: [
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: col('chats').doc(widget.clienteUid).collection('msgs').orderBy('em', descending: true).limit(200).snapshots(),
          builder: (c, s) {
            if (s.hasError) return ErroTela(s.error);
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            final docs = s.data!.docs;
            if (docs.isEmpty) return const Vazio('Envie uma mensagem para começar a conversa.', icone: Icons.chat_bubble_outline);
            return ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(12),
              itemCount: docs.length,
              itemBuilder: (c, i) {
                final m = docs[i].data();
                final meu = (m['deAdmin'] == true) == widget.souAdmin;
                final em = toDate(m['em']) ?? DateTime.now();
                return Align(
                  alignment: meu ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: meu ? cor.withAlpha(70) : const Color(0xFF2A241D),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(str(m['texto']), style: const TextStyle(fontSize: 15)),
                      const SizedBox(height: 2),
                      Text(
                          [
                            if (m['origem'] == 'ia') 'atendente inteligente',
                            if (m['origem'] == 'sistema') 'aviso automático',
                            if (m['origem'] == 'celular') 'pelo celular',
                            fmtDataHora(em),
                          ].join(' · '),
                          style: const TextStyle(fontSize: 10, color: Colors.white54)),
                      if (str(m['erroWhatsapp']).isNotEmpty)
                        Text('⚠️ ${m['erroWhatsapp']}', style: const TextStyle(fontSize: 11, color: Color(0xFFFFB4A8))),
                    ]),
                  ),
                );
              },
            );
          },
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _ctl,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Digite sua mensagem'),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(onPressed: _enviar, icon: const Icon(Icons.send)),
          ]),
        ),
      ),
    ]);
    if (!widget.comAppBar) return corpo;
    return Scaffold(appBar: AppBar(title: Text(widget.titulo)), body: corpo);
  }
}

/// Lista de conversas (administrador).
class ChatListaAdminPage extends StatelessWidget {
  const ChatListaAdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('chats').orderBy('atualizadoEm', descending: true).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs;
        if (docs.isEmpty) return const Vazio('Nenhuma conversa ainda. As mensagens dos clientes aparecem aqui.', icone: Icons.forum);
        return ListView(children: [
          for (final d in docs)
            Builder(builder: (context) {
              final m = d.data();
              final n = toInt(m['naoLidasAdmin']);
              final nome = str(m['clienteNome']).isEmpty ? 'Cliente' : str(m['clienteNome']);
              final whats = m['canal'] == 'whatsapp';
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: whats ? const Color(0xFF25D366) : null,
                  child: whats ? const Icon(Icons.chat, color: Colors.white, size: 20) : Text(nome[0].toUpperCase()),
                ),
                title: Text(whats ? '$nome · WhatsApp' : nome),
                subtitle: Text(m['precisaHumano'] == true ? '🙋 Pediu para falar com uma pessoa · ${str(m['ultimaMsg'])}' : str(m['ultimaMsg']),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: n > 0 ? Badge(label: Text('$n')) : Text(toDate(m['atualizadoEm']) == null ? '' : fmtDataCurta(toDate(m['atualizadoEm'])!)),
                onTap: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => ChatPage(clienteUid: d.id, titulo: nome, souAdmin: true),
                )),
              );
            }),
        ]);
      },
    );
  }
}
