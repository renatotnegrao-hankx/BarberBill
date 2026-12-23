import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/notificacoes.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Lembretes do agendamento: o cliente escolhe até 3 avisos (tempo de antecedência).
/// Fica salvo em users/{uid}.lembretes como lista de minutos; quem envia a notificação é o servidor.
const opcoesLembrete = <int, String>{
  15: '15 minutos',
  30: '30 minutos',
  60: '1 hora',
  120: '2 horas',
  180: '3 horas',
  360: '6 horas',
  720: '12 horas',
  1440: '1 dia',
  2880: '2 dias',
};
const lembretesPadrao = [60];
const maxLembretes = 3;

List<int> lembretesDe(Map<String, dynamic> dados) {
  final l = dados['lembretes'];
  if (l is! List) return List.of(lembretesPadrao);
  return l.whereType<num>().map((e) => e.toInt()).where(opcoesLembrete.containsKey).toList()..sort((a, b) => b.compareTo(a));
}

String textoLembretes(List<int> l) {
  if (l.isEmpty) return 'Desligados';
  final o = [...l]..sort((a, b) => b.compareTo(a));
  return o.map((m) => opcoesLembrete[m]).join(', ') + ' antes';
}

/// Como o cliente quer receber os avisos (padrão: tudo ligado).
class PrefsAvisos {
  final bool push, email, confirmacao;
  const PrefsAvisos({this.push = true, this.email = true, this.confirmacao = true});
  factory PrefsAvisos.de(Map<String, dynamic> d) => PrefsAvisos(
        push: d['lembretesPush'] != false,
        email: d['lembretesEmail'] != false,
        confirmacao: d['emailConfirmacao'] != false,
      );
  String get canais {
    final c = [if (push) 'celular', if (email) 'e-mail'];
    return c.isEmpty ? 'nenhum aviso' : 'por ${c.join(' e ')}';
  }
}

String resumoAvisos(Map<String, dynamic> dados) {
  final l = lembretesDe(dados);
  final p = PrefsAvisos.de(dados);
  final lem = l.isEmpty || (!p.push && !p.email) ? 'Lembretes desligados' : '${textoLembretes(l)}, ${p.canais}';
  return '$lem${p.confirmacao ? ' · confirmação e cancelamento por e-mail' : ''}';
}

/// Linha para colocar no perfil do cliente.
class ItemLembretes extends StatelessWidget {
  final String uid;
  final Map<String, dynamic> dados;
  const ItemLembretes({super.key, required this.uid, required this.dados});

  @override
  Widget build(BuildContext context) {
    final l = lembretesDe(dados);
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.notifications_active_outlined),
        title: const Text('Lembretes e e-mails do agendamento'),
        subtitle: Text(resumoAvisos(dados)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => editarLembretes(context, uid, l, prefs: PrefsAvisos.de(dados)),
      ),
    );
  }
}

/// Botão de sino para a barra de cima.
class BotaoLembretes extends StatelessWidget {
  final String uid;
  final Map<String, dynamic> dados;
  const BotaoLembretes({super.key, required this.uid, required this.dados});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Lembretes do agendamento',
        icon: const Icon(Icons.notifications_active_outlined),
        onPressed: () => editarLembretes(context, uid, lembretesDe(dados), prefs: PrefsAvisos.de(dados)),
      );
}

Future<void> editarLembretes(BuildContext context, String uid, List<int> atuais, {PrefsAvisos prefs = const PrefsAvisos()}) async {
  final sel = <int>{...atuais};
  var push = prefs.push, email = prefs.email, confirmacao = prefs.confirmacao;
  final salvo = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Lembretes e e-mails'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Escolha até $maxLembretes lembretes, com a antecedência que preferir.', style: TextStyle(color: textoSuave)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in opcoesLembrete.entries)
                FilterChip(
                  label: Text('${e.value} antes'),
                  selected: sel.contains(e.key),
                  onSelected: (v) => set(() {
                    if (!v) {
                      sel.remove(e.key);
                    } else if (sel.length < maxLembretes) {
                      sel.add(e.key);
                    } else {
                      aviso(c, 'Máximo de $maxLembretes lembretes. Tire um para escolher outro.');
                    }
                  }),
                ),
            ]),
            const SizedBox(height: 10),
            Text('${sel.length} de $maxLembretes escolhidos${sel.isEmpty || (!push && !email) ? ' — lembretes desligados' : ''}',
                style: TextStyle(fontWeight: FontWeight.w700, color: sel.isEmpty || (!push && !email) ? vermelho : null)),
            const SizedBox(height: 14),
            const Text('Receber os lembretes por:', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilterChip(
                avatar: const Icon(Icons.phone_android, size: 18),
                label: const Text('Notificação no celular'),
                selected: push,
                onSelected: (v) => set(() => push = v),
              ),
              FilterChip(
                avatar: const Icon(Icons.email_outlined, size: 18),
                label: const Text('E-mail'),
                selected: email,
                onSelected: (v) => set(() => email = v),
              ),
            ]),
            const Divider(height: 28),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: confirmacao,
              onChanged: (v) => set(() => confirmacao = v),
              title: const Text('E-mails de confirmação e cancelamento', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Quando a barbearia confirmar o horário (ou se ele for cancelado), você recebe um e-mail com o dia, o horário e o endereço.'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    ),
  );
  if (salvo != true) return;
  final lista = sel.toList()..sort((a, b) => b.compareTo(a));
  try {
    await usersRef.doc(uid).update({'lembretes': lista, 'lembretesPush': push, 'lembretesEmail': email, 'emailConfirmacao': confirmacao});
    if (lista.isNotEmpty && push) registrarNotificacoes(uid);
    final p = PrefsAvisos(push: push, email: email, confirmacao: confirmacao);
    if (context.mounted) {
      aviso(context, lista.isEmpty || (!push && !email) ? 'Lembretes desligados.' : 'Lembretes salvos: ${textoLembretes(lista)}, ${p.canais}.');
    }
  } catch (e) {
    if (context.mounted) aviso(context, 'Não foi possível salvar os lembretes: $e');
  }
}
