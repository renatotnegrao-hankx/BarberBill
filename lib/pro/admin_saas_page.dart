import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/planos.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import '../aluguel/aluguel.dart';
import '../admin_painel/painel_admin.dart' show lancarFinanceiroAdmin;

/// Verifica se o usuário logado é administrador do BarberBills (dono do sistema).
/// Para virar administrador, crie no Firestore o documento admins/{seu e-mail}.
Future<bool> souAdminSistema() async {
  final email = auth.currentUser?.email;
  if (email == null) return false;
  try {
    return (await db.collection('admins').doc(email.toLowerCase()).get()).exists;
  } catch (_) {
    return false;
  }
}

/// Painel do administrador (como no Appsico): barbearias, teste grátis, assinaturas e cortesias.
/// Nunca mostra agenda, clientes ou financeiro das barbearias.
class AdminSistemaPage extends StatelessWidget {
  const AdminSistemaPage({super.key});

  Future<void> _acoes(BuildContext context, Doc d) async {
    final m = d.data();
    DateTime apartir(DateTime? x) => (x != null && x.isAfter(DateTime.now())) ? x : DateTime.now();
    Future<void> aplicar(Map<String, dynamic> dados, String msg) async {
      await d.reference.update(dados);
      if (context.mounted) aviso(context, msg);
    }

    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(str(m['nome']), style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(str(m['donoEmail']))),
          ListTile(
            leading: Icon(Icons.more_time, color: azulAcao),
            title: const Text('+15 dias de teste'),
            onTap: () {
              Navigator.pop(c);
              aplicar({'trialAte': Timestamp.fromDate(apartir(toDate(m['trialAte'])).add(const Duration(days: 15)))}, '+15 dias de teste liberados.');
            },
          ),
          for (final dias in const [30, 90, 365])
            ListTile(
              leading: const Icon(Icons.card_giftcard, color: verdeOk),
              title: Text('Cortesia de ${dias == 365 ? '1 ano' : '$dias dias'}'),
              onTap: () {
                Navigator.pop(c);
                aplicar({
                  'assinaturaAte': Timestamp.fromDate(apartir(toDate(m['assinaturaAte'])).add(Duration(days: dias))),
                  'assinaturaOrigem': 'cortesia',
                }, 'Cortesia liberada.');
              },
            ),
          ListTile(
            leading: const Icon(Icons.payments_outlined),
            title: const Text('Registrar pagamento por Pix (+1 mês)'),
            onTap: () async {
              Navigator.pop(c);
              final cfg = AppConfig.fromMap(d.id, m);
              final pl = planoPorId(cfg.assinaturaPlano) ?? planosBarbearia.first;
              final ctl = TextEditingController(text: fmtNum(pl.mensal));
              final ok = await showDialog<bool>(
                context: context,
                builder: (c2) => AlertDialog(
                  title: Text('Pagamento por Pix — ${m['nome']}'),
                  content: TextField(controller: ctl, keyboardType: tecladoValor, decoration: rotulo('Valor recebido', prefixo: r'R$ ', ajuda: 'Entra no seu financeiro como recebido')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('Cancelar')),
                    FilledButton(onPressed: () => Navigator.pop(c2, true), child: const Text('Registrar (+1 mês)')),
                  ],
                ),
              );
              if (ok != true) return;
              await aplicar({
                'assinaturaAte': Timestamp.fromDate(apartir(toDate(m['assinaturaAte'])).add(const Duration(days: 31))),
                'assinaturaOrigem': 'pix',
              }, 'Assinatura estendida em 1 mês.');
              try {
                await lancarFinanceiroAdmin(
                  tipo: 'receber',
                  descricao: 'Assinatura por Pix — ${m['nome']}',
                  categoria: 'Assinatura (Pix / por fora)',
                  valor: parseNum(ctl.text),
                  pago: true,
                  barbeariaId: d.id,
                  barbeariaNome: str(m['nome']),
                  origem: 'pix',
                );
              } catch (_) {}
            },
          ),
          Builder(builder: (_) {
            final cfg = AppConfig.fromMap(d.id, m);
            final atual = str(m['iaAdmin']);
            final pelo = cfg.assinaturaPlano == 'premium_wa' ? 'incluída no plano' : 'não incluída no plano';
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('IA no WhatsApp', style: TextStyle(fontWeight: FontWeight.w700)),
                Text('Uso neste mês: ${cfg.iaUsoMes} de $limiteRespostasIA respostas', style: TextStyle(color: textoSuave, fontSize: 12.5)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: '', label: Text('Pelo plano ($pelo)', style: const TextStyle(fontSize: 12))),
                    const ButtonSegment(value: 'liberada', label: Text('Liberada', style: TextStyle(fontSize: 12))),
                    const ButtonSegment(value: 'desligada', label: Text('Desligada', style: TextStyle(fontSize: 12))),
                  ],
                  selected: {atual == 'liberada' || atual == 'desligada' ? atual : ''},
                  onSelectionChanged: (v) {
                    Navigator.pop(c);
                    final novo = v.first;
                    aplicar({'iaAdmin': novo}, novo == 'liberada'
                        ? 'IA liberada para ${m['nome']} (cortesia).'
                        : novo == 'desligada'
                            ? 'IA desligada para ${m['nome']}.'
                            : 'IA de ${m['nome']} segue o plano.');
                  },
                ),
              ]),
            );
          }),
          ListTile(
            leading: const Icon(Icons.block, color: vermelho),
            title: const Text('Remover assinatura e teste'),
            onTap: () async {
              Navigator.pop(c);
              if (await confirmar(context, 'Bloquear o acesso de ${m['nome']}?', ok: 'Bloquear')) {
                final ontem = Timestamp.fromDate(DateTime.now().subtract(const Duration(days: 1)));
                await aplicar({'assinaturaAte': ontem, 'trialAte': ontem}, 'Acesso bloqueado.');
              }
            },
          ),
        ])),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('barbearias').snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final agora = DateTime.now();
        // barbearias de demonstração (botão "Experimentar") não entram na lista nem nos números
        final docs = s.data!.docs.where((d) => d.data()['demo'] != true).toList()..sort((a, b) => str(a.data()['nome']).compareTo(str(b.data()['nome'])));
        int assinantes = 0, teste = 0, vencidas = 0;
        double receitaMes = 0;
        for (final d in docs) {
          final cfg = AppConfig.fromMap(d.id, d.data());
          if (cfg.assinaturaAte?.isAfter(agora) ?? false) {
            assinantes++;
            final pl = planoAtual(cfg) ?? planoPorId('premium')!;
            receitaMes += cfg.assinaturaCiclo == 'anual' ? pl.anual / 12 : pl.mensal;
          } else if (cfg.emTeste) {
            teste++;
          } else {
            vencidas++;
          }
        }
        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Row(children: [
            Expanded(child: Indicador(titulo: 'Receita mensal', valor: brl(receitaMes), icone: Icons.attach_money, cor: verdeOk)),
            Expanded(child: Indicador(titulo: 'Barbearias', valor: '${docs.length}', icone: Icons.store)),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text('$assinantes assinante(s) • $teste em teste • $vencidas vencida(s)', style: TextStyle(color: textoSuave)),
          ),
          const Secao('Barbearias'),
          for (final d in docs)
            Builder(builder: (context) {
              final cfg = AppConfig.fromMap(d.id, d.data());
              final ativa = cfg.assinaturaAte?.isAfter(agora) ?? false;
              final status = ativa
                  ? 'Assinante até ${fmtData(cfg.assinaturaAte!)}${d.data()['assinaturaOrigem'] == 'cortesia' ? ' (cortesia)' : ''}'
                  : cfg.emTeste
                      ? 'Teste grátis: faltam ${cfg.diasRestantesTeste} dias'
                      : 'Vencida';
              return LinhaBorda(
                cor: ativa ? verdeOk : (cfg.emTeste ? laranja : vermelho),
                titulo: cfg.nome,
                subtitulo: '${str(d.data()['donoEmail'])}\n$status',
                trailing: const Icon(Icons.more_vert),
                onTap: () => _acoes(context, d),
              );
            }),
          const TaxasAluguelAdmin(),
          Padding(
            padding: EdgeInsets.all(16),
            child: Text('Só você vê este painel. Ele não mostra agenda, clientes nem o financeiro das barbearias.',
                style: TextStyle(color: textoSuave, fontSize: 13)),
          ),
        ]);
      },
    );
  }
}
