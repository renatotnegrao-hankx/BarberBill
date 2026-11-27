import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

// =====================================================================================
// ALUGUEL DE CADEIRAS
// O dono oferece cadeiras (por dia, por turno ou por mês). Qualquer barbeiro com conta
// no BarberBill Pro encontra a cadeira, escolhe as datas e pede o aluguel. O dono
// confirma ou recusa. O pagamento é combinado entre os dois; a BarberBill cobra do dono
// 2% de cada aluguel confirmado, todo mês (lançado sozinho em Contas a Pagar).
// =====================================================================================

const taxaAluguelPct = 2.0;
const turnos = {'manha': 'Manhã', 'tarde': 'Tarde'};
const tiposAluguel = {'dia': 'Diária', 'turno': 'Turno', 'mes': 'Mensal'};

CollectionReference<Map<String, dynamic>> get alugueisRef => db.collection('alugueis');
CollectionReference<Map<String, dynamic>> cadeirasDe(String bid) => db.collection('barbearias').doc(bid).collection('cadeiras');
CollectionReference<Map<String, dynamic>> ocupacaoDe(String bid) =>
    db.collection('barbearias').doc(bid).collection('cadeiras_ocupadas');
DocumentReference<Map<String, dynamic>> get plataformaRef => db.collection('config').doc('plataforma');
CollectionReference<Map<String, dynamic>> get cobrancasRef => db.collection('cobrancas');

String chaveDia(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String chaveMes(DateTime d) => DateFormat('yyyy-MM').format(d);
String nomeMes(DateTime d) => toBeginningOfSentenceCase(DateFormat('MMMM yyyy', 'pt_BR').format(d)) ?? '';

double precoDoTipo(Map<String, dynamic> cadeira, String tipo) => switch (tipo) {
      'dia' => toDouble(cadeira['precoDia']),
      'turno' => toDouble(cadeira['precoTurno']),
      _ => toDouble(cadeira['precoMes']),
    };

/// Valor do aluguel — mesma conta que as regras do banco conferem.
double valorAluguel(Map<String, dynamic> cadeira, String tipo, int qtd) =>
    tipo == 'mes' ? precoDoTipo(cadeira, 'mes') : precoDoTipo(cadeira, tipo) * qtd;

double taxaDe(Map<String, dynamic> aluguel) => double.parse((toDouble(aluguel['valor']) * taxaAluguelPct / 100).toStringAsFixed(2));

/// Horários que o aluguel ocupa: cada dia tem dois turnos (manhã e tarde).
List<String> slotsDe(String cadeiraId, String tipo, List<String> itens) {
  final r = <String>[];
  for (final it in itens) {
    if (tipo == 'turno') {
      r.add('${cadeiraId}_$it');
    } else if (tipo == 'dia') {
      r.addAll(['${cadeiraId}_${it}_manha', '${cadeiraId}_${it}_tarde']);
    } else {
      final ini = DateTime.parse('$it-01');
      for (var d = ini; d.month == ini.month; d = d.add(const Duration(days: 1))) {
        r.addAll(['${cadeiraId}_${chaveDia(d)}_manha', '${cadeiraId}_${chaveDia(d)}_tarde']);
      }
    }
  }
  return r;
}

String descricaoItens(Map<String, dynamic> a) {
  final itens = (a['itens'] as List? ?? []).map((e) => e.toString()).toList()..sort();
  if (a['tipo'] == 'mes') return itens.map((m) => nomeMes(DateTime.parse('$m-01'))).join(', ');
  if (a['tipo'] == 'turno') {
    return itens.map((t) {
      final p = t.split('_');
      return '${DateFormat('dd/MM').format(DateTime.parse(p[0]))} ${turnos[p.length > 1 ? p[1] : ''] ?? ''}';
    }).join(', ');
  }
  return itens.map((d) => DateFormat('dd/MM').format(DateTime.parse(d))).join(', ');
}

String statusAluguel(String s) => switch (s) {
      'solicitado' => 'Aguardando a barbearia',
      'confirmado' => 'Confirmado',
      'recusado' => 'Recusado',
      _ => 'Cancelado',
    };

Color corStatus(String s) => switch (s) {
      'solicitado' => laranja,
      'confirmado' => verdeOk,
      _ => const Color(0xFF9AA3AD),
    };

Future<void> abrirWhats(String telefone, [String texto = '']) async {
  final tel = telefone.replaceAll(RegExp(r'\D'), '');
  if (tel.isEmpty) return;
  final numero = tel.length <= 11 ? '55$tel' : tel;
  await launchUrl(Uri.parse('https://wa.me/$numero?text=${Uri.encodeComponent(texto)}'), mode: LaunchMode.externalApplication);
}

class AluguelService {
  /// Barbeiro pede o aluguel: grava o pedido e reserva os turnos (se algum já estiver ocupado, nada é gravado).
  static Future<void> solicitar({
    required String bid,
    required Map<String, dynamic> barbearia,
    required Doc cadeira,
    required String tipo,
    required List<String> itens,
    required String nome,
    required String telefone,
  }) async {
    final uid = auth.currentUser!.uid;
    final c = cadeira.data();
    final ordenados = [...itens]..sort();
    final inicio = tipo == 'mes' ? DateTime.parse('${ordenados.first}-01') : DateTime.parse(ordenados.first.split('_').first);
    final ref = alugueisRef.doc();
    final batch = db.batch();
    batch.set(ref, {
      'barbeariaId': bid,
      'barbeariaNome': str(barbearia['nome']),
      'barbeariaTelefone': str(barbearia['telefone']),
      'barbeariaEndereco': str(barbearia['endereco']),
      'cadeiraId': cadeira.id,
      'cadeiraNome': str(c['nome']),
      'locatarioUid': uid,
      'locatarioNome': nome.trim(),
      'locatarioTelefone': telefone.trim(),
      'locatarioEmail': str(auth.currentUser!.email),
      'tipo': tipo,
      'itens': ordenados,
      'inicio': Timestamp.fromDate(inicio),
      'valor': valorAluguel(c, tipo, ordenados.length),
      'taxaPct': taxaAluguelPct,
      'status': 'solicitado',
      'criadoEm': FieldValue.serverTimestamp(),
    });
    for (final s in slotsDe(cadeira.id, tipo, ordenados)) {
      batch.set(ocupacaoDe(bid).doc(s), {'cadeiraId': cadeira.id, 'aluguelId': ref.id, 'locatarioUid': uid});
    }
    await batch.commit();
  }

  static Future<void> _liberar(Doc aluguel, WriteBatch batch) async {
    final a = aluguel.data();
    final itens = (a['itens'] as List? ?? []).map((e) => e.toString()).toList();
    for (final s in slotsDe(str(a['cadeiraId']), str(a['tipo']), itens)) {
      batch.delete(ocupacaoDe(str(a['barbeariaId'])).doc(s));
    }
  }

  /// Barbeiro desiste enquanto a barbearia ainda não respondeu.
  static Future<void> desistir(Doc aluguel) async {
    final batch = db.batch();
    batch.update(aluguel.reference, {'status': 'cancelado', 'respondidoEm': FieldValue.serverTimestamp()});
    await _liberar(aluguel, batch);
    await batch.commit();
  }

  /// Dono confirma: lança o aluguel em Contas a Receber e a taxa da BarberBill (2%) em Contas a Pagar.
  static Future<void> confirmar(Doc aluguel) async {
    final a = aluguel.data();
    final valor = toDouble(a['valor']);
    final taxa = taxaDe(a);
    final agora = DateTime.now();
    final vencTaxa = DateTime(agora.year, agora.month + 1, 10);
    final inicio = toDate(a['inicio']) ?? agora;
    final rec = col('lancamentos').doc();
    final pag = col('lancamentos').doc();
    final batch = db.batch();
    batch.set(rec, {
      'tipo': 'receber',
      'descricao': 'Aluguel de cadeira (${tiposAluguel[a['tipo']]}) — ${a['locatarioNome']}',
      'categoria': 'Aluguel de cadeiras',
      'cliente': str(a['locatarioNome']),
      'valor': valor,
      'vencimento': Timestamp.fromDate(inicio),
      'status': 'aberto',
      'origem': 'aluguel',
      'refId': aluguel.id,
      'criadoEm': FieldValue.serverTimestamp(),
    });
    batch.set(pag, {
      'tipo': 'pagar',
      'descricao': 'Taxa BarberBill ${fmtNum(taxaAluguelPct)}% — aluguel de ${a['locatarioNome']}',
      'categoria': 'Outras despesas',
      'fornecedor': 'BarberBill',
      'valor': taxa,
      'vencimento': Timestamp.fromDate(vencTaxa),
      'status': 'aberto',
      'origem': 'taxa_aluguel',
      'refId': aluguel.id,
      'criadoEm': FieldValue.serverTimestamp(),
    });
    batch.update(aluguel.reference, {
      'status': 'confirmado',
      'confirmadoEm': FieldValue.serverTimestamp(),
      'lancReceberId': rec.id,
      'lancPagarId': pag.id,
    });
    await batch.commit();
  }

  /// Dono recusa um pedido, ou cancela um aluguel confirmado que ainda não começou.
  static Future<void> recusarOuCancelar(Doc aluguel) async {
    final a = aluguel.data();
    final batch = db.batch();
    final confirmado = a['status'] == 'confirmado';
    batch.update(aluguel.reference, {'status': confirmado ? 'cancelado' : 'recusado', 'respondidoEm': FieldValue.serverTimestamp()});
    if (confirmado) {
      if (str(a['lancReceberId']).isNotEmpty) batch.delete(col('lancamentos').doc(str(a['lancReceberId'])));
      if (str(a['lancPagarId']).isNotEmpty) batch.delete(col('lancamentos').doc(str(a['lancPagarId'])));
    }
    await _liberar(aluguel, batch);
    await batch.commit();
  }
}

// =====================================================================================
// DONO DA BARBEARIA
// =====================================================================================

class DonoCadeirasPage extends StatelessWidget {
  const DonoCadeirasPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 3,
      child: Column(children: [
        TabBar(tabs: [Tab(text: 'Cadeiras'), Tab(text: 'Pedidos'), Tab(text: 'Taxa')]),
        Expanded(child: TabBarView(children: [_Cadeiras(), _Pedidos(), _TaxaDono()])),
      ]),
    );
  }
}

class _Cadeiras extends StatelessWidget {
  const _Cadeiras();

  Future<void> _form(BuildContext context, [Doc? d]) async {
    final m = d?.data() ?? {};
    final nome = TextEditingController(text: str(m['nome']));
    final desc = TextEditingController(text: str(m['descricao']));
    String v(dynamic x) => toDouble(x) > 0 ? fmtNum(toDouble(x)) : '';
    final dia = TextEditingController(text: v(m['precoDia']));
    final turno = TextEditingController(text: v(m['precoTurno']));
    final mes = TextEditingController(text: v(m['precoMes']));
    bool disponivel = m['disponivel'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(d == null ? 'Nova cadeira para aluguel' : 'Editar cadeira'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: nome, decoration: rotulo('Nome', ajuda: 'Ex.: Cadeira 3, Cadeira da janela')),
              espaco,
              TextField(controller: desc, maxLines: 2, decoration: rotulo('O que está incluído (opcional)', ajuda: 'Ex.: lavatório, toalhas, Wi-Fi, ar-condicionado')),
              espaco,
              const Align(alignment: Alignment.centerLeft, child: Text('Preços (deixe em branco o que não oferece)', style: TextStyle(fontWeight: FontWeight.w700))),
              espaco,
              TextField(controller: dia, keyboardType: tecladoValor, decoration: rotulo('Diária (R\$)')),
              espaco,
              TextField(controller: turno, keyboardType: tecladoValor, decoration: rotulo('Turno — manhã ou tarde (R\$)')),
              espaco,
              TextField(controller: mes, keyboardType: tecladoValor, decoration: rotulo('Mensal (R\$)')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Disponível para aluguel'),
                value: disponivel,
                onChanged: (x) => setS(() => disponivel = x),
              ),
            ]),
          ),
          actions: [
            if (d != null)
              TextButton(
                onPressed: () async {
                  if (await confirmar(c, 'Excluir esta cadeira? Os aluguéis já feitos continuam no histórico.')) {
                    await d.reference.delete();
                    if (c.mounted) Navigator.pop(c, false);
                  }
                },
                child: const Text('Excluir', style: TextStyle(color: vermelho)),
              ),
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final dados = {
      'nome': nome.text.trim().isEmpty ? 'Cadeira' : nome.text.trim(),
      'descricao': desc.text.trim(),
      'precoDia': parseNum(dia.text),
      'precoTurno': parseNum(turno.text),
      'precoMes': parseNum(mes.text),
      'disponivel': disponivel,
    };
    if ((dados['precoDia'] as double) <= 0 && (dados['precoTurno'] as double) <= 0 && (dados['precoMes'] as double) <= 0) {
      if (context.mounted) aviso(context, 'Informe pelo menos um preço (diária, turno ou mensal).');
      return;
    }
    if (d == null) {
      await cadeirasDe(barbeariaId).add(dados);
    } else {
      await d.reference.update(dados);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novaCadeira',
        onPressed: () => _form(context),
        icon: const Icon(Icons.chair_outlined),
        label: const Text('Cadeira'),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: configRef.snapshots(),
        builder: (c, bs) {
          final ofertando = bs.data?.data()?['aluguelCadeiras'] == true;
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: cadeirasDe(barbeariaId).snapshots(),
            builder: (c, s) {
              if (s.hasError) return ErroTela(s.error);
              final docs = (s.data?.docs ?? <Doc>[])..sort((a, b) => str(a.data()['nome']).compareTo(str(b.data()['nome'])));
              return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                Card(
                  color: ofertando ? const Color(0xFFE6F4EA) : null,
                  child: SwitchListTile(
                    title: const Text('Oferecer cadeiras para aluguel', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(ofertando
                        ? 'Sua barbearia aparece para barbeiros que procuram cadeira.'
                        : 'Ligue para barbeiros de qualquer lugar encontrarem suas cadeiras no BarberBill Pro.'),
                    value: ofertando,
                    onChanged: cfg.ativa ? (v) => configRef.update({'aluguelCadeiras': v}) : null,
                  ),
                ),
                if (docs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Cadastre as cadeiras que você quer alugar, com o preço da diária, do turno e/ou do mês.',
                        textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B7684))),
                  ),
                for (final d in docs)
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: d.data()['disponivel'] == false ? const Color(0xFFE0E4EA) : const Color(0xFFE8F0FE),
                        child: Icon(Icons.chair, color: d.data()['disponivel'] == false ? const Color(0xFF9AA3AD) : azulAcao),
                      ),
                      title: Text(str(d.data()['nome'])),
                      subtitle: Text([
                        for (final t in tiposAluguel.keys)
                          if (precoDoTipo(d.data(), t) > 0) '${tiposAluguel[t]} ${brl(precoDoTipo(d.data(), t))}',
                        if (d.data()['disponivel'] == false) 'INDISPONÍVEL',
                      ].join(' • ')),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _form(context, d),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'O pagamento do aluguel é combinado direto entre você e o barbeiro. '
                    'A BarberBill cobra ${fmtNum(taxaAluguelPct)}% de cada aluguel confirmado, lançado sozinho em Contas a Pagar.',
                    style: const TextStyle(color: Color(0xFF6B7684), fontSize: 12),
                  ),
                ),
              ]);
            },
          );
        },
      ),
    );
  }
}

class _Pedidos extends StatelessWidget {
  const _Pedidos();

  Widget _card(BuildContext context, Doc d, {required bool ativa}) {
    final a = d.data();
    final st = str(a['status']);
    final inicio = toDate(a['inicio']);
    final podeCancelar = st == 'confirmado' && inicio != null && inicio.isAfter(DateTime.now());
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(str(a['locatarioNome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: corStatus(st).withValues(alpha: .15), borderRadius: BorderRadius.circular(20)),
              child: Text(statusAluguel(st), style: TextStyle(color: corStatus(st), fontWeight: FontWeight.w700, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 4),
          Text('${a['cadeiraNome']} • ${tiposAluguel[a['tipo']]}: ${descricaoItens(a)}'),
          Text('${brl(toDouble(a['valor']))}  (taxa BarberBill ${brl(taxaDe(a))})', style: const TextStyle(color: Color(0xFF6B7684))),
          Wrap(spacing: 4, children: [
            if (str(a['locatarioTelefone']).isNotEmpty)
              TextButton.icon(
                onPressed: () => abrirWhats(str(a['locatarioTelefone']), 'Olá ${a['locatarioNome']}! Sobre o aluguel da ${a['cadeiraNome']}...'),
                icon: const Icon(Icons.chat, size: 18),
                label: const Text('WhatsApp'),
              ),
            if (st == 'solicitado' && ativa) ...[
              TextButton(
                onPressed: () async {
                  if (await confirmar(context, 'Recusar o pedido de ${a['locatarioNome']}? As datas ficam livres de novo.')) {
                    await AluguelService.recusarOuCancelar(d);
                  }
                },
                child: const Text('Recusar', style: TextStyle(color: vermelho)),
              ),
              FilledButton(
                onPressed: () async {
                  if (await confirmar(context,
                      'Confirmar o aluguel de ${brl(toDouble(a['valor']))}?\n\nEntra em Contas a Receber, e a taxa da BarberBill (${brl(taxaDe(a))}) em Contas a Pagar.',
                      ok: 'Confirmar')) {
                    await AluguelService.confirmar(d);
                  }
                },
                child: const Text('Confirmar'),
              ),
            ],
            if (podeCancelar && ativa)
              TextButton(
                onPressed: () async {
                  if (await confirmar(context, 'Cancelar este aluguel? Os lançamentos dele no financeiro são apagados.')) {
                    await AluguelService.recusarOuCancelar(d);
                  }
                },
                child: const Text('Cancelar aluguel', style: TextStyle(color: vermelho)),
              ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: alugueisRef.where('barbeariaId', isEqualTo: barbeariaId).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final hoje = inicioDia(DateTime.now());
        final docs = s.data!.docs.toList()
          ..sort((a, b) => (toDate(b.data()['inicio']) ?? hoje).compareTo(toDate(a.data()['inicio']) ?? hoje));
        final pendentes = docs.where((d) => d.data()['status'] == 'solicitado').toList();
        final confirmados = docs.where((d) => d.data()['status'] == 'confirmado').toList();
        final outros = docs.where((d) => d.data()['status'] != 'solicitado' && d.data()['status'] != 'confirmado').toList();
        if (docs.isEmpty) {
          return const Vazio('Quando um barbeiro pedir uma das suas cadeiras, o pedido aparece aqui para você confirmar.', icone: Icons.chair_outlined);
        }
        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (pendentes.isNotEmpty) Secao('Aguardando sua resposta (${pendentes.length})'),
          for (final d in pendentes) _card(context, d, ativa: cfg.ativa),
          if (confirmados.isNotEmpty) const Secao('Confirmados'),
          for (final d in confirmados) _card(context, d, ativa: cfg.ativa),
          if (outros.isNotEmpty) const Secao('Recusados e cancelados'),
          for (final d in outros.take(30)) _card(context, d, ativa: cfg.ativa),
        ]);
      },
    );
  }
}

class _TaxaDono extends StatefulWidget {
  const _TaxaDono();
  @override
  State<_TaxaDono> createState() => _TaxaDonoState();
}

class _TaxaDonoState extends State<_TaxaDono> {
  DateTime _mes = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: alugueisRef.where('barbeariaId', isEqualTo: barbeariaId).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        final doMes = (s.data?.docs ?? <Doc>[]).where((d) {
          final ce = toDate(d.data()['confirmadoEm']);
          return d.data()['status'] == 'confirmado' && ce != null && ce.year == _mes.year && ce.month == _mes.month;
        }).toList();
        final total = doMes.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
        final taxa = doMes.fold<double>(0, (a, d) => a + taxaDe(d.data()));
        return ListView(padding: const EdgeInsets.all(12), children: [
          Row(children: [
            IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month - 1)), icon: const Icon(Icons.chevron_left)),
            Expanded(child: Text(nomeMes(_mes), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month + 1)), icon: const Icon(Icons.chevron_right)),
          ]),
          Row(children: [
            Expanded(child: Indicador(titulo: 'Aluguéis confirmados', valor: brl(total), icone: Icons.chair, cor: verdeOk)),
            Expanded(child: Indicador(titulo: 'Taxa BarberBill (${fmtNum(taxaAluguelPct)}%)', valor: brl(taxa), icone: Icons.receipt)),
          ]),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: cobrancasRef.doc('${barbeariaId}_${chaveMes(_mes)}').snapshots(),
            builder: (c, cs) {
              final pago = cs.data?.data()?['pago'] == true;
              return Card(
                child: ListTile(
                  leading: Icon(pago ? Icons.check_circle : Icons.schedule, color: pago ? verdeOk : laranja),
                  title: Text(pago ? 'Taxa deste mês paga' : (taxa > 0 ? 'Taxa a pagar até dia 10 do mês seguinte' : 'Nenhuma taxa neste mês')),
                  subtitle: const Text('Ela já está lançada em Contas a Pagar.'),
                ),
              );
            },
          ),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: plataformaRef.snapshots(),
            builder: (c, ps) {
              final pix = str(ps.data?.data()?['pix']);
              if (pix.isEmpty || taxa <= 0) return const SizedBox.shrink();
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.pix),
                  title: const Text('Pix da BarberBill'),
                  subtitle: SelectableText(pix),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          for (final d in doMes)
            ListTile(
              dense: true,
              title: Text('${d.data()['locatarioNome']} — ${d.data()['cadeiraNome']}'),
              subtitle: Text('${tiposAluguel[d.data()['tipo']]}: ${descricaoItens(d.data())}'),
              trailing: Text('${brl(toDouble(d.data()['valor']))}\n${brl(taxaDe(d.data()))}', textAlign: TextAlign.end),
            ),
        ]);
      },
    );
  }
}

// =====================================================================================
// BARBEIRO QUE QUER ALUGAR UMA CADEIRA
// =====================================================================================

/// Tela do barbeiro que aluga: vitrine de cadeiras + meus aluguéis.
class LocatarioHomePage extends StatelessWidget {
  const LocatarioHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: azulMarinho,
          foregroundColor: Colors.white,
          title: const Text('Alugar cadeira'),
          bottom: const TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Color(0xFFC6D3E4),
            indicatorColor: Color(0xFFF2B33D),
            tabs: [Tab(text: 'Encontrar cadeira'), Tab(text: 'Meus aluguéis')],
          ),
        ),
        body: const TabBarView(children: [VitrineCadeirasPage(), MeusAlugueisPage()]),
      ),
    );
  }
}

class VitrineCadeirasPage extends StatefulWidget {
  const VitrineCadeirasPage({super.key});
  @override
  State<VitrineCadeirasPage> createState() => _VitrineCadeirasPageState();
}

class _VitrineCadeirasPageState extends State<VitrineCadeirasPage> {
  String _busca = '';

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('barbearias').where('aluguelCadeiras', isEqualTo: true).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final agora = DateTime.now();
        final b = _busca.toLowerCase();
        final docs = s.data!.docs.where((d) {
          final m = d.data();
          if (m['demo'] == true) return false;
          final cfg = AppConfig.fromMap(d.id, m);
          final ativa = (cfg.trialAte?.isAfter(agora) ?? false) || (cfg.assinaturaAte?.isAfter(agora) ?? false);
          if (!ativa) return false;
          return b.isEmpty || '${m['nome']} ${m['endereco']}'.toLowerCase().contains(b);
        }).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por nome, bairro ou cidade', border: OutlineInputBorder()),
            onChanged: (v) => setState(() => _busca = v.trim()),
          ),
          const SizedBox(height: 10),
          if (docs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nenhuma barbearia com cadeira para alugar encontrada.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B7684))),
            ),
          for (final d in docs)
            Builder(builder: (context) {
              final cfg = AppConfig.fromMap(d.id, d.data());
              return Card(
                child: ListTile(
                  leading: CircleAvatar(
                    radius: 24,
                    backgroundColor: const Color(0xFFE8F0FE),
                    backgroundImage: cfg.logo == null ? null : MemoryImage(cfg.logo!),
                    child: cfg.logo == null ? const Icon(Icons.storefront, color: azulAcao) : null,
                  ),
                  title: Text(cfg.nome, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(cfg.endereco.isEmpty ? 'Endereço não informado' : cfg.endereco),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CadeirasDaBarbeariaPage(bid: d.id, barbearia: d.data()))),
                ),
              );
            }),
        ]);
      },
    );
  }
}

class CadeirasDaBarbeariaPage extends StatelessWidget {
  final String bid;
  final Map<String, dynamic> barbearia;
  const CadeirasDaBarbeariaPage({super.key, required this.bid, required this.barbearia});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: azulMarinho, foregroundColor: Colors.white, title: Text(str(barbearia['nome']))),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: cadeirasDe(bid).where('disponivel', isEqualTo: true).snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs.toList()..sort((a, b) => str(a.data()['nome']).compareTo(str(b.data()['nome'])));
          return ListView(padding: const EdgeInsets.all(12), children: [
            if (str(barbearia['endereco']).isNotEmpty)
              ListTile(leading: const Icon(Icons.place_outlined), title: Text(str(barbearia['endereco']))),
            if (str(barbearia['telefone']).isNotEmpty)
              ListTile(
                leading: const Icon(Icons.chat_outlined),
                title: Text(str(barbearia['telefone'])),
                subtitle: const Text('Tirar dúvidas pelo WhatsApp'),
                onTap: () => abrirWhats(str(barbearia['telefone']), 'Olá! Vi suas cadeiras para alugar no BarberBill.'),
              ),
            if (docs.isEmpty) const Vazio('Nenhuma cadeira disponível agora.', icone: Icons.chair_outlined),
            for (final d in docs)
              Card(
                child: ListTile(
                  leading: const CircleAvatar(backgroundColor: Color(0xFFE8F0FE), child: Icon(Icons.chair, color: azulAcao)),
                  title: Text(str(d.data()['nome']), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text([
                    if (str(d.data()['descricao']).isNotEmpty) str(d.data()['descricao']),
                    [
                      for (final t in tiposAluguel.keys)
                        if (precoDoTipo(d.data(), t) > 0) '${tiposAluguel[t]} ${brl(precoDoTipo(d.data(), t))}',
                    ].join(' • '),
                  ].join('\n')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AlugarCadeiraPage(bid: bid, barbearia: barbearia, cadeira: d))),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class AlugarCadeiraPage extends StatefulWidget {
  final String bid;
  final Map<String, dynamic> barbearia;
  final Doc cadeira;
  const AlugarCadeiraPage({super.key, required this.bid, required this.barbearia, required this.cadeira});
  @override
  State<AlugarCadeiraPage> createState() => _AlugarCadeiraPageState();
}

class _AlugarCadeiraPageState extends State<AlugarCadeiraPage> {
  late final tipos = tiposAluguel.keys.where((t) => precoDoTipo(widget.cadeira.data(), t) > 0).toList();
  late String _tipo = tipos.first;
  final Set<String> _itens = {};
  DateTime _foco = inicioDia(DateTime.now());
  DateTime? _diaTurno;
  final _nome = TextEditingController();
  final _tel = TextEditingController();
  bool _enviando = false;

  @override
  void initState() {
    super.initState();
    usersRef.doc(auth.currentUser!.uid).get().then((u) {
      if (!mounted) return;
      _nome.text = str(u.data()?['nome']);
      _tel.text = str(u.data()?['telefone']);
    }).catchError((_) {});
  }

  bool _livre(Set<String> ocup, String chave, [String? turno]) {
    final cid = widget.cadeira.id;
    if (turno != null) return !ocup.contains('${cid}_${chave}_$turno');
    return !ocup.contains('${cid}_${chave}_manha') && !ocup.contains('${cid}_${chave}_tarde');
  }

  Future<void> _enviar() async {
    if (_itens.isEmpty) return aviso(context, 'Escolha ${_tipo == 'mes' ? 'o mês' : 'as datas'}.');
    if (_nome.text.trim().isEmpty || _tel.text.trim().isEmpty) return aviso(context, 'Informe seu nome e WhatsApp para a barbearia falar com você.');
    final valor = valorAluguel(widget.cadeira.data(), _tipo, _itens.length);
    if (!await confirmar(context,
        'Pedir ${widget.cadeira.data()['nome']} na ${widget.barbearia['nome']} por ${brl(valor)}?\n\n'
        'A barbearia confirma pelo app e combina o pagamento com você.',
        ok: 'Pedir aluguel')) {
      return;
    }
    setState(() => _enviando = true);
    try {
      await AluguelService.solicitar(
        bid: widget.bid,
        barbearia: widget.barbearia,
        cadeira: widget.cadeira,
        tipo: _tipo,
        itens: _itens.toList(),
        nome: _nome.text,
        telefone: _tel.text,
      );
      if (!mounted) return;
      aviso(context, 'Pedido enviado! Acompanhe em "Meus aluguéis".');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível reservar: alguma data acabou de ser ocupada. Escolha de novo.');
      setState(() => _itens.clear());
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cadeira.data();
    final hoje = inicioDia(DateTime.now());
    return Scaffold(
      appBar: AppBar(backgroundColor: azulMarinho, foregroundColor: Colors.white, title: Text('Alugar ${c['nome']}')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: ocupacaoDe(widget.bid).where('cadeiraId', isEqualTo: widget.cadeira.id).snapshots(),
        builder: (ctx, s) {
          final ocup = (s.data?.docs ?? <Doc>[]).map((d) => d.id).toSet();
          final valor = valorAluguel(c, _tipo, _itens.length);
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text(str(widget.barbearia['nome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (str(c['descricao']).isNotEmpty) Text(str(c['descricao']), style: const TextStyle(color: Color(0xFF6B7684))),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                for (final t in tipos) ButtonSegment(value: t, label: Text('${tiposAluguel[t]}\n${brl(precoDoTipo(c, t))}', textAlign: TextAlign.center)),
              ],
              selected: {_tipo},
              onSelectionChanged: (v) => setState(() {
                _tipo = v.first;
                _itens.clear();
                _diaTurno = null;
              }),
            ),
            const SizedBox(height: 12),
            if (_tipo == 'mes') ...[
              const Text('Escolha o mês', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < 6; i++)
                  Builder(builder: (_) {
                    final m = DateTime(hoje.year, hoje.month + i);
                    final k = chaveMes(m);
                    final livre = slotsDe(widget.cadeira.id, 'mes', [k]).every((x) => !ocup.contains(x));
                    return ChoiceChip(
                      label: Text(nomeMes(m)),
                      selected: _itens.contains(k),
                      selectedColor: azulMarinho,
                      labelStyle: TextStyle(color: _itens.contains(k) ? Colors.white : null),
                      onSelected: livre ? (v) => setState(() => _itens..clear()..addAll(v ? [k] : [])) : null,
                    );
                  }),
              ]),
              const SizedBox(height: 4),
              const Text('Meses com algum dia já alugado aparecem apagados.', style: TextStyle(color: Color(0xFF6B7684), fontSize: 12)),
            ] else ...[
              Text(_tipo == 'dia' ? 'Toque nos dias que você quer (pode escolher vários)' : 'Escolha o dia e depois o turno',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              TableCalendar(
                locale: 'pt_BR',
                firstDay: hoje,
                lastDay: hoje.add(const Duration(days: 120)),
                focusedDay: _foco,
                startingDayOfWeek: StartingDayOfWeek.sunday,
                availableCalendarFormats: const {CalendarFormat.month: 'Mês'},
                headerStyle: const HeaderStyle(titleCentered: true, formatButtonVisible: false),
                enabledDayPredicate: (d) => _tipo == 'dia'
                    ? _livre(ocup, chaveDia(d))
                    : (_livre(ocup, chaveDia(d), 'manha') || _livre(ocup, chaveDia(d), 'tarde')),
                selectedDayPredicate: (d) => _tipo == 'dia'
                    ? _itens.contains(chaveDia(d))
                    : (_diaTurno != null && isSameDay(d, _diaTurno)),
                onDaySelected: (sel, foc) => setState(() {
                  _foco = foc;
                  final k = chaveDia(sel);
                  if (_tipo == 'dia') {
                    _itens.contains(k) ? _itens.remove(k) : _itens.add(k);
                  } else {
                    _diaTurno = inicioDia(sel);
                  }
                }),
                onPageChanged: (f) => _foco = f,
                calendarStyle: CalendarStyle(
                  selectedDecoration: BoxDecoration(color: azulMarinho, shape: BoxShape.circle),
                  todayDecoration: const BoxDecoration(color: Color(0xFF9DB6D6), shape: BoxShape.circle),
                  disabledTextStyle: const TextStyle(color: Color(0xFFCBD2DA), decoration: TextDecoration.lineThrough),
                ),
              ),
              if (_tipo == 'turno' && _diaTurno != null)
                Wrap(spacing: 8, children: [
                  for (final t in turnos.keys)
                    Builder(builder: (_) {
                      final k = '${chaveDia(_diaTurno!)}_$t';
                      final livre = _livre(ocup, chaveDia(_diaTurno!), t);
                      return FilterChip(
                        label: Text('${DateFormat('dd/MM').format(_diaTurno!)} — ${turnos[t]}'),
                        selected: _itens.contains(k),
                        selectedColor: azulMarinho,
                        checkmarkColor: Colors.white,
                        labelStyle: TextStyle(color: _itens.contains(k) ? Colors.white : null),
                        onSelected: livre ? (v) => setState(() => v ? _itens.add(k) : _itens.remove(k)) : null,
                      );
                    }),
                ]),
              const Text('Dias riscados já estão alugados.', style: TextStyle(color: Color(0xFF6B7684), fontSize: 12)),
            ],
            if (_itens.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('Selecionado: ${descricaoItens({'tipo': _tipo, 'itens': _itens.toList()})}'),
            ],
            const Divider(height: 28),
            TextField(controller: _nome, textCapitalization: TextCapitalization.words, decoration: rotulo('Seu nome')),
            espaco,
            TextField(controller: _tel, keyboardType: TextInputType.phone, decoration: rotulo('Seu WhatsApp')),
            const SizedBox(height: 16),
            Row(children: [
              const Text('Total', style: TextStyle(fontSize: 16)),
              const Spacer(),
              Text(brl(valor), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _enviando || _itens.isEmpty ? null : _enviar,
              icon: const Icon(Icons.send),
              label: const Text('Pedir aluguel'),
            ),
            const SizedBox(height: 6),
            const Text('O pagamento é combinado direto com a barbearia.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B7684), fontSize: 12)),
          ]);
        },
      ),
    );
  }
}

class MeusAlugueisPage extends StatelessWidget {
  const MeusAlugueisPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: alugueisRef.where('locatarioUid', isEqualTo: auth.currentUser?.uid).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final hoje = DateTime.now();
        final docs = s.data!.docs.toList()
          ..sort((a, b) => (toDate(b.data()['inicio']) ?? hoje).compareTo(toDate(a.data()['inicio']) ?? hoje));
        if (docs.isEmpty) return const Vazio('Você ainda não pediu nenhuma cadeira. Procure na aba "Encontrar cadeira".', icone: Icons.chair_outlined);
        return ListView(padding: const EdgeInsets.all(12), children: [
          for (final d in docs)
            Builder(builder: (context) {
              final a = d.data();
              final st = str(a['status']);
              return Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(str(a['barbeariaNome']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                      Text(statusAluguel(st), style: TextStyle(color: corStatus(st), fontWeight: FontWeight.w700, fontSize: 12)),
                    ]),
                    Text('${a['cadeiraNome']} • ${tiposAluguel[a['tipo']]}: ${descricaoItens(a)}'),
                    if (str(a['barbeariaEndereco']).isNotEmpty) Text(str(a['barbeariaEndereco']), style: const TextStyle(color: Color(0xFF6B7684))),
                    Text(brl(toDouble(a['valor'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                    Wrap(children: [
                      if (str(a['barbeariaTelefone']).isNotEmpty && (st == 'solicitado' || st == 'confirmado'))
                        TextButton.icon(
                          onPressed: () => abrirWhats(str(a['barbeariaTelefone']), 'Olá! Sobre o aluguel da ${a['cadeiraNome']} pelo BarberBill...'),
                          icon: const Icon(Icons.chat, size: 18),
                          label: const Text('WhatsApp da barbearia'),
                        ),
                      if (st == 'solicitado')
                        TextButton(
                          onPressed: () async {
                            if (await confirmar(context, 'Desistir deste pedido?')) await AluguelService.desistir(d);
                          },
                          child: const Text('Desistir', style: TextStyle(color: vermelho)),
                        ),
                    ]),
                    if (st == 'confirmado')
                      const Text('Para cancelar um aluguel confirmado, fale com a barbearia.', style: TextStyle(color: Color(0xFF6B7684), fontSize: 12)),
                  ]),
                ),
              );
            }),
        ]);
      },
    );
  }
}

// =====================================================================================
// ADMINISTRADOR (você): taxas de 2% de cada barbearia por mês
// =====================================================================================

class TaxasAluguelAdmin extends StatefulWidget {
  const TaxasAluguelAdmin({super.key});
  @override
  State<TaxasAluguelAdmin> createState() => _TaxasAluguelAdminState();
}

class _TaxasAluguelAdminState extends State<TaxasAluguelAdmin> {
  DateTime _mes = DateTime(DateTime.now().year, DateTime.now().month);

  Future<void> _editarPix(String atual) async {
    final ctl = TextEditingController(text: atual);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sua chave Pix'),
        content: TextField(controller: ctl, decoration: rotulo('Chave Pix', ajuda: 'Aparece para os donos pagarem a taxa dos aluguéis')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok == true) await plataformaRef.set({'pix': ctl.text.trim()}, SetOptions(merge: true));
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: alugueisRef.where('status', isEqualTo: 'confirmado').snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        final porBarb = <String, (String, double, double)>{};
        for (final d in s.data?.docs ?? <Doc>[]) {
          final ce = toDate(d.data()['confirmadoEm']);
          if (ce == null || ce.year != _mes.year || ce.month != _mes.month) continue;
          final bid = str(d.data()['barbeariaId']);
          final atual = porBarb[bid] ?? (str(d.data()['barbeariaNome']), 0.0, 0.0);
          porBarb[bid] = (atual.$1, atual.$2 + toDouble(d.data()['valor']), atual.$3 + taxaDe(d.data()));
        }
        final totalTaxa = porBarb.values.fold<double>(0, (a, v) => a + v.$3);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Secao('Taxas de aluguel de cadeiras (${fmtNum(taxaAluguelPct)}%)'),
          Row(children: [
            IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month - 1)), icon: const Icon(Icons.chevron_left)),
            Expanded(child: Text('${nomeMes(_mes)} — ${brl(totalTaxa)}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
            IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month + 1)), icon: const Icon(Icons.chevron_right)),
          ]),
          if (porBarb.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Nenhum aluguel confirmado neste mês.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B7684))),
            ),
          for (final e in porBarb.entries)
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: cobrancasRef.doc('${e.key}_${chaveMes(_mes)}').snapshots(),
              builder: (c, cs) {
                final pago = cs.data?.data()?['pago'] == true;
                return LinhaBorda(
                  cor: pago ? verdeOk : laranja,
                  titulo: '${e.value.$1}: ${brl(e.value.$3)}',
                  subtitulo: 'Aluguéis ${brl(e.value.$2)} • ${pago ? 'PAGO' : 'em aberto — toque quando receber'}',
                  trailing: Icon(pago ? Icons.check_circle : Icons.radio_button_unchecked, color: pago ? verdeOk : null),
                  onTap: () => cobrancasRef.doc('${e.key}_${chaveMes(_mes)}').set({
                    'barbeariaId': e.key,
                    'mes': chaveMes(_mes),
                    'valor': e.value.$3,
                    'pago': !pago,
                    'pagoEm': !pago ? FieldValue.serverTimestamp() : null,
                  }),
                );
              },
            ),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: plataformaRef.snapshots(),
            builder: (c, ps) {
              final pix = str(ps.data?.data()?['pix']);
              return ListTile(
                leading: const Icon(Icons.pix),
                title: Text(pix.isEmpty ? 'Cadastre sua chave Pix' : 'Sua chave Pix: $pix'),
                subtitle: const Text('Aparece para o dono pagar a taxa'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editarPix(pix),
              );
            },
          ),
        ]);
      },
    );
  }
}
