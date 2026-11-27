import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import 'agenda_pro.dart';

/// Lembretes pelo WhatsApp: enviar, marcar confirmação e remarcar (como no Appsico).
class LembretesPage extends StatefulWidget {
  const LembretesPage({super.key});
  @override
  State<LembretesPage> createState() => _LembretesPageState();
}

class _LembretesPageState extends State<LembretesPage> {
  DateTime _dia = inicioDia(DateTime.now()).add(const Duration(days: 1));

  String _montar(String modelo, Map<String, dynamic> a, AppConfig cfg) {
    final d = toDate(a['data'])!;
    final hoje = inicioDia(DateTime.now());
    final dia = mesmoDia(d, hoje)
        ? 'hoje'
        : mesmoDia(d, hoje.add(const Duration(days: 1)))
            ? 'amanhã (${fmtDataCurta(d)})'
            : DateFormat("EEEE, dd/MM", 'pt_BR').format(d);
    return modelo
        .replaceAll('{nome}', str(a['clienteNome']).split(' ').first)
        .replaceAll('{dia}', dia)
        .replaceAll('{hora}', fmtHora(d))
        .replaceAll('{barbearia}', cfg.nome)
        .replaceAll('{barbeiro}', str(a['profissionalNome']))
        .replaceAll('{servico}', str(a['servicoNome']));
  }

  Future<void> _enviar(Doc d, AppConfig cfg) async {
    final a = d.data();
    var tel = str(a['clienteTelefone']).replaceAll(RegExp(r'\D'), '');
    if (tel.isEmpty && str(a['clienteUid']).isNotEmpty) {
      try {
        tel = str((await col('clientes').doc(str(a['clienteUid'])).get()).data()?['telefone']).replaceAll(RegExp(r'\D'), '');
      } catch (_) {}
    }
    if (tel.isEmpty) {
      if (mounted) aviso(context, 'Este cliente não tem telefone cadastrado.');
      return;
    }
    if (tel.length <= 11) tel = '55$tel';
    final url = Uri.parse('https://wa.me/$tel?text=${Uri.encodeComponent(_montar(cfg.msgLembrete, a, cfg))}');
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (ok) {
      await d.reference.update({'lembreteEnviado': true});
    } else if (mounted) {
      aviso(context, 'Não consegui abrir o WhatsApp.');
    }
  }

  Future<void> _editarMensagem(AppConfig cfg) async {
    final ctl = TextEditingController(text: cfg.msgLembrete);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mensagem do lembrete'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: ctl, maxLines: 6, decoration: const InputDecoration()),
          const SizedBox(height: 8),
          const Text('Use: {nome} {dia} {hora} {barbearia} {barbeiro} {servico}', style: TextStyle(fontSize: 12, color: Color(0xFF6B7684))),
        ]),
        actions: [
          TextButton(onPressed: () => ctl.text = msgLembretePadrao, child: const Text('Padrão')),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok == true) await configRef.update({'msgLembrete': ctl.text.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final hoje = inicioDia(DateTime.now());
    final titulo = DateFormat("EEEE, d 'de' MMMM", 'pt_BR').format(_dia);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: agendamentosQ()
          .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(_dia))
          .where('data', isLessThan: Timestamp.fromDate(_dia.add(const Duration(days: 1))))
          .orderBy('data')
          .snapshots(),
      builder: (c, s) {
        final docs = (s.data?.docs ?? <Doc>[])
            .where((d) => d.data()['status'] == 'agendado' && d.data()['tipo'] != 'bloqueio')
            .toList();
        final env = docs.where((d) => d.data()['lembreteEnviado'] == true).length;
        final conf = docs.where((d) => d.data()['confirmado'] == true).length;
        return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                Row(children: [
                  IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _dia = _dia.subtract(const Duration(days: 1)))),
                  Expanded(
                    child: Text(titulo[0].toUpperCase() + titulo.substring(1),
                        textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  ),
                  IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => _dia = _dia.add(const Duration(days: 1)))),
                ]),
                Text('${docs.length} atendimento(s) · $env lembrete(s) enviado(s) · $conf confirmado(s)',
                    textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF6B7684))),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  ChoiceChip(label: const Text('Hoje'), selected: mesmoDia(_dia, hoje), onSelected: (_) => setState(() => _dia = hoje)),
                  ChoiceChip(
                    label: const Text('Amanhã'),
                    selected: mesmoDia(_dia, hoje.add(const Duration(days: 1))),
                    onSelected: (_) => setState(() => _dia = hoje.add(const Duration(days: 1))),
                  ),
                ]),
              ]),
            ),
          ),
          if (s.hasError) ErroTela(s.error),
          if (s.hasData && docs.isEmpty) const Vazio('Nenhum atendimento neste dia.', icone: Icons.event_available),
          for (final d in docs)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: corDoNome(str(d.data()['clienteNome'])),
                      child: Text(
                        str(d.data()['clienteNome']).split(' ').where((x) => x.isNotEmpty).take(2).map((x) => x[0].toUpperCase()).join(),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(str(d.data()['clienteNome']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                        Text('${fmtHora(toDate(d.data()['data'])!)} · ${d.data()['servicoNome']} · ${d.data()['profissionalNome']}',
                            style: const TextStyle(color: Color(0xFF6B7684))),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                          decoration: BoxDecoration(
                            color: d.data()['confirmado'] == true ? const Color(0xFFE3F6E9) : const Color(0xFFEEF3FB),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            d.data()['confirmado'] == true
                                ? 'Confirmado'
                                : d.data()['lembreteEnviado'] == true
                                    ? 'Lembrete enviado'
                                    : 'Lembrete não enviado',
                            style: TextStyle(fontSize: 12, color: d.data()['confirmado'] == true ? const Color(0xFF237A3B) : const Color(0xFF6B7684)),
                          ),
                        ),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF25D366)),
                        onPressed: () => _enviar(d, cfg),
                        icon: const Icon(Icons.chat),
                        label: const Text('Enviar'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: d.data()['confirmado'] == true
                          ? OutlinedButton(
                              onPressed: () => d.reference.update({'confirmado': false}),
                              child: const Text('Desfazer'),
                            )
                          : OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(foregroundColor: verdeOk),
                              onPressed: () => d.reference.update({'confirmado': true}),
                              icon: const Icon(Icons.check),
                              label: const Text('Confirmou'),
                            ),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(
                      builder: (_) => RemarcarPage(agendamento: d),
                    )),
                    child: const Text('Remarcar'),
                  ),
                ]),
              ),
            ),
          Card(
            child: ListTile(
              leading: CircleAvatar(backgroundColor: azulMedio, child: Icon(Icons.description_outlined, color: Colors.white)),
              title: const Text('Mensagem do lembrete', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Personalize o texto enviado aos clientes'),
              trailing: const Icon(Icons.edit),
              onTap: () => _editarMensagem(cfg),
            ),
          ),
        ]);
      },
    );
  }
}

/// Remarcar: cancela o horário antigo e abre um novo agendamento já com o cliente.
class RemarcarPage extends StatelessWidget {
  final Doc agendamento;
  const RemarcarPage({super.key, required this.agendamento});

  @override
  Widget build(BuildContext context) {
    final a = agendamento.data();
    return NovoAgendamentoProPage(
      dia: inicioDia(toDate(a['data'])!),
      profissionalId: str(a['profissionalId']),
      remarcar: agendamento,
    );
  }
}
