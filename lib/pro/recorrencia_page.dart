import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Painel estratégico de recorrência de clientes (Menu › Gestão › Recorrência de clientes).
/// Tudo calculado dos atendimentos concluídos: quem volta, de quanto em quanto tempo,
/// quem está sumindo, fidelidade a cada barbeiro e quem chamar de volta.
class RecorrenciaPage extends StatefulWidget {
  const RecorrenciaPage({super.key});
  @override
  State<RecorrenciaPage> createState() => _RecorrenciaPageState();
}

/// Um atendimento concluído, já com a chave que identifica o cliente.
class _Visita {
  final String cliente, nome, tel, barbeiroId, barbeiro;
  final DateTime data;
  final double valor;
  _Visita(this.cliente, this.nome, this.tel, this.barbeiroId, this.barbeiro, this.data, this.valor);
}

String _chaveCliente(Map<String, dynamic> m) {
  final uid = str(m['clienteUid']);
  if (uid.isNotEmpty) return 'u:$uid';
  final tel = str(m['clienteTelefone']).replaceAll(RegExp(r'\D'), '');
  if (tel.length >= 8) return 't:${tel.length > 11 ? tel.substring(tel.length - 11) : tel}';
  final n = str(m['clienteNome']).trim().toLowerCase();
  return n.isEmpty ? '' : 'n:$n';
}

/// Números de um conjunto de atendimentos (de todos ou de um barbeiro).
class _Numeros {
  final int clientes, novos, recorrentes, visitas, emRisco, perdidos, elegiveis, voltaram, mesmoBarbeiro, retornosTotais;
  final double receita, intervaloMedio;
  final List<(String, String, String, DateTime, int, double)> listaRisco; // chave, nome, tel, última, visitas, gasto
  final List<(String, String, String, DateTime)> retornosPrevistos; // chave, nome, tel, previsto
  final List<(String, String, int, double)> fieis; // nome, tel, visitas, gasto
  _Numeros({
    required this.clientes,
    required this.novos,
    required this.recorrentes,
    required this.visitas,
    required this.emRisco,
    required this.perdidos,
    required this.elegiveis,
    required this.voltaram,
    required this.mesmoBarbeiro,
    required this.retornosTotais,
    required this.receita,
    required this.intervaloMedio,
    required this.listaRisco,
    required this.retornosPrevistos,
    required this.fieis,
  });
  double get taxaRetorno => elegiveis == 0 ? 0 : voltaram / elegiveis * 100;
  double get fidelidade => retornosTotais == 0 ? 0 : mesmoBarbeiro / retornosTotais * 100;
  double get ticket => visitas == 0 ? 0 : receita / visitas;
  double get porCliente => clientes == 0 ? 0 : receita / clientes;
}

/// [todas]: histórico completo (para saber quem é novo); [periodoDias]: janela analisada.
_Numeros _calcular(List<_Visita> todas, int periodoDias, {String? barbeiroId, int janelaRetorno = 45, Set<String> comHorarioMarcado = const {}}) {
  final agora = DateTime.now();
  final ini = agora.subtract(Duration(days: periodoDias));
  final base = barbeiroId == null ? todas : todas.where((v) => v.barbeiroId == barbeiroId).toList();
  final porCliente = <String, List<_Visita>>{};
  for (final v in base) {
    porCliente.putIfAbsent(v.cliente, () => []).add(v);
  }
  // sequência completa de cada cliente na barbearia (para fidelidade ao barbeiro)
  final todasPorCliente = <String, List<_Visita>>{};
  for (final v in todas) {
    todasPorCliente.putIfAbsent(v.cliente, () => []).add(v);
  }
  for (final l in [...porCliente.values, ...todasPorCliente.values]) {
    l.sort((a, b) => a.data.compareTo(b.data));
  }
  var clientes = 0, novos = 0, visitas = 0, emRisco = 0, perdidos = 0, elegiveis = 0, voltaram = 0;
  var mesmo = 0, retornos = 0;
  double receita = 0;
  final gaps = <int>[];
  final risco = <(String, String, String, DateTime, int, double)>[];
  final previstos = <(String, String, String, DateTime)>[];
  final fieis = <(String, String, int, double)>[];
  porCliente.forEach((k, l) {
    final noPeriodo = l.where((v) => !v.data.isBefore(ini)).toList();
    final ultima = l.last;
    final diasSem = agora.difference(ultima.data).inDays;
    // intervalo habitual do cliente
    final meusGaps = [for (var i = 1; i < l.length; i++) l[i].data.difference(l[i - 1].data).inDays].where((g) => g > 0).toList();
    final habitual = meusGaps.isEmpty ? null : (meusGaps.reduce((a, b) => a + b) / meusGaps.length);
    if (noPeriodo.isNotEmpty) {
      clientes++;
      visitas += noPeriodo.length;
      receita += noPeriodo.fold<double>(0, (a, v) => a + v.valor);
      if (!l.first.data.isBefore(ini)) novos++; // primeira visita dentro do período
      for (var i = 1; i < l.length; i++) {
        if (!l[i].data.isBefore(ini)) gaps.add(l[i].data.difference(l[i - 1].data).inDays);
      }
      fieis.add((ultima.nome, ultima.tel, noPeriodo.length, noPeriodo.fold<double>(0, (a, v) => a + v.valor)));
    }
    // taxa de retorno: visitas no período que já tiveram tempo de ter retorno
    for (var i = 0; i < l.length; i++) {
      final v = l[i];
      if (v.data.isBefore(ini) || agora.difference(v.data).inDays < janelaRetorno) continue;
      elegiveis++;
      if (i + 1 < l.length && l[i + 1].data.difference(v.data).inDays <= janelaRetorno) voltaram++;
    }
    // sumindo: passou bem do intervalo habitual (ou de 45 dias), mas ainda não 90
    final limite = habitual == null ? 45.0 : (habitual * 1.5).clamp(25, 75).toDouble();
    final marcado = comHorarioMarcado.contains(k);
    if (!marcado && diasSem > 90) {
      perdidos++;
    } else if (!marcado && diasSem > limite) {
      emRisco++;
      risco.add((k, ultima.nome, ultima.tel, ultima.data, l.length, l.fold<double>(0, (a, v) => a + v.valor)));
    } else if (!marcado && habitual != null) {
      final prev = ultima.data.add(Duration(days: habitual.round()));
      if (prev.isAfter(agora.subtract(const Duration(days: 3))) && prev.isBefore(agora.add(const Duration(days: 7)))) {
        previstos.add((k, ultima.nome, ultima.tel, prev));
      }
    }
  });
  // fidelidade: retornos (na barbearia) feitos com o mesmo barbeiro da visita anterior
  todasPorCliente.forEach((k, l) {
    for (var i = 1; i < l.length; i++) {
      if (l[i].data.isBefore(ini)) continue;
      if (barbeiroId != null && l[i - 1].barbeiroId != barbeiroId) continue;
      retornos++;
      if (l[i].barbeiroId == l[i - 1].barbeiroId) mesmo++;
    }
  });
  gaps.sort();
  risco.sort((a, b) => b.$6.compareTo(a.$6)); // quem mais gastou primeiro
  previstos.sort((a, b) => a.$4.compareTo(b.$4));
  fieis.sort((a, b) => b.$3 != a.$3 ? b.$3.compareTo(a.$3) : b.$4.compareTo(a.$4));
  return _Numeros(
    clientes: clientes,
    novos: novos,
    recorrentes: clientes - novos,
    visitas: visitas,
    emRisco: emRisco,
    perdidos: perdidos,
    elegiveis: elegiveis,
    voltaram: voltaram,
    mesmoBarbeiro: mesmo,
    retornosTotais: retornos,
    receita: receita,
    intervaloMedio: gaps.isEmpty ? 0 : gaps[gaps.length ~/ 2].toDouble(),
    listaRisco: risco,
    retornosPrevistos: previstos,
    fieis: fieis.take(10).toList(),
  );
}

class _RecorrenciaPageState extends State<RecorrenciaPage> {
  int _periodo = 90;
  String? _barbeiro; // null = todos
  Future<(List<_Visita>, Set<String>, Map<String, String>)>? _dados;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  void _carregar() {
    _dados = () async {
      final q = await col('agendamentos').where('status', isEqualTo: 'concluido').get();
      final vis = <_Visita>[];
      for (final d in q.docs) {
        final m = d.data();
        if (m['tipo'] == 'bloqueio') continue;
        final k = _chaveCliente(m);
        final dt = toDate(m['data']);
        if (k.isEmpty || dt == null) continue;
        vis.add(_Visita(k, str(m['clienteNome']), str(m['clienteTelefone']), str(m['profissionalId']), str(m['profissionalNome']), dt, toDouble(m['valor'])));
      }
      // quem já tem horário marcado não entra em "sumindo" nem em "chamar de volta"
      final futuros = await col('agendamentos').where('data', isGreaterThanOrEqualTo: Timestamp.now()).get();
      final marcados = <String>{
        for (final d in futuros.docs)
          if (d.data()['tipo'] != 'bloqueio' && const {'agendado', 'confirmado'}.contains(str(d.data()['status']).isEmpty ? 'agendado' : str(d.data()['status'])))
            _chaveCliente(d.data()),
      };
      final profs = await col('profissionais').get();
      final nomes = {for (final p in profs.docs) if (p.data()['ativo'] != false) p.id: str(p.data()['nome'])};
      return (vis, marcados, nomes);
    }();
  }

  Future<void> _chamar(String nome, String tel) async {
    final cfg = ConfigScope.of(context);
    var t = tel.replaceAll(RegExp(r'\D'), '');
    if (t.isEmpty) {
      aviso(context, 'Esse cliente não tem telefone cadastrado.');
      return;
    }
    if (t.length <= 11) t = '55$t';
    final primeiro = nome.trim().split(' ').first;
    final msg = 'Olá${primeiro.isEmpty ? '' : ', $primeiro'}! Aqui é da ${cfg.nome} 💈 Faz um tempinho que você não vem. '
        'Quer que eu reserve um horário para você esta semana?';
    await launchUrl(Uri.parse('https://wa.me/$t?text=${Uri.encodeComponent(msg)}'), mode: LaunchMode.externalApplication);
  }

  Widget _kpi(String titulo, String valor, IconData icone, {Color? cor, String? ajuda}) => SizedBox(
        width: 170,
        child: Tooltip(
          message: ajuda ?? '',
          child: Indicador(titulo: titulo, valor: valor, icone: icone, cor: cor),
        ),
      );

  Widget _listaClientes(String titulo, String explicacao, List<Widget> itens, {String vazio = 'Ninguém por aqui.'}) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Text(explicacao, style: TextStyle(color: textoSuave, fontSize: 12.5)),
            const SizedBox(height: 6),
            if (itens.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(vazio, style: TextStyle(color: textoSuave))) else ...itens,
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<_Visita>, Set<String>, Map<String, String>)>(
      future: _dados,
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final (visitas, marcados, nomes) = s.data!;
        final n = _calcular(visitas, _periodo, barbeiroId: _barbeiro, comHorarioMarcado: marcados);
        final porBarbeiro = [
          for (final e in nomes.entries) (e.value, _calcular(visitas, _periodo, barbeiroId: e.key, comHorarioMarcado: marcados)),
        ]..sort((a, b) => b.$2.clientes.compareTo(a.$2.clientes));
        final largo = MediaQuery.sizeOf(context).width >= 900;
        return RefreshIndicator(
          onRefresh: () async {
            setState(_carregar);
            await _dados;
          },
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 32), children: [
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final p in const [(30, '30 dias'), (90, '3 meses'), (180, '6 meses'), (365, '12 meses')])
                ChoiceChip(label: Text(p.$2), selected: _periodo == p.$1, onSelected: (_) => setState(() => _periodo = p.$1)),
              const SizedBox(width: 8),
              DropdownButton<String?>(
                value: _barbeiro,
                hint: const Text('Todos os barbeiros'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Todos os barbeiros')),
                  for (final e in nomes.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _barbeiro = v),
              ),
            ]),
            const SizedBox(height: 10),
            if (visitas.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Os números aparecem conforme os atendimentos forem concluídos (comanda fechada ou horário marcado como concluído).'),
              ),
            Wrap(spacing: 4, runSpacing: 4, children: [
              _kpi('Clientes atendidos', '${n.clientes}', Icons.people, ajuda: 'Clientes diferentes atendidos no período'),
              _kpi('Taxa de retorno', '${n.taxaRetorno.toStringAsFixed(0)}%', Icons.replay, cor: n.taxaRetorno >= 50 ? verdeOk : laranja,
                  ajuda: 'Dos atendimentos do período, quantos tiveram o cliente de volta em até 45 dias'),
              _kpi('Volta a cada', n.intervaloMedio == 0 ? '—' : '${n.intervaloMedio.toStringAsFixed(0)} dias', Icons.timelapse,
                  ajuda: 'Intervalo típico entre uma visita e a próxima'),
              _kpi('Recorrentes', '${n.recorrentes}', Icons.loyalty, cor: verdeOk, ajuda: 'Clientes que já vinham antes do período'),
              _kpi('Novos', '${n.novos}', Icons.person_add_alt, ajuda: 'Primeira visita dentro do período'),
              _kpi('Visitas por cliente', n.clientes == 0 ? '—' : (n.visitas / n.clientes).toStringAsFixed(1), Icons.repeat),
              _kpi('Ticket médio', brl(n.ticket), Icons.receipt),
              _kpi('Receita por cliente', brl(n.porCliente), Icons.savings_outlined, ajuda: 'Quanto cada cliente deixou, em média, no período'),
              _kpi('Fidelidade ao barbeiro', '${n.fidelidade.toStringAsFixed(0)}%', Icons.handshake_outlined,
                  ajuda: 'Dos retornos, quantos foram com o mesmo barbeiro da visita anterior'),
              _kpi('Sumindo', '${n.emRisco}', Icons.warning_amber, cor: n.emRisco > 0 ? laranja : null, ajuda: 'Passaram do tempo de costume e não têm horário marcado'),
              _kpi('Perdidos', '${n.perdidos}', Icons.person_off_outlined, cor: n.perdidos > 0 ? vermelho : null, ajuda: 'Mais de 90 dias sem vir'),
            ]),
            const SizedBox(height: 12),
            if (_barbeiro == null && porBarbeiro.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Por barbeiro', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    Text('Quem segura melhor os clientes. Toque para ver só os números do barbeiro.', style: TextStyle(color: textoSuave, fontSize: 12.5)),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        showCheckboxColumn: false,
                        headingTextStyle: const TextStyle(fontWeight: FontWeight.w800),
                        columns: const [
                          DataColumn(label: Text('Barbeiro')),
                          DataColumn(label: Text('Clientes'), numeric: true),
                          DataColumn(label: Text('Retorno'), numeric: true),
                          DataColumn(label: Text('Fidelidade'), numeric: true),
                          DataColumn(label: Text('Novos'), numeric: true),
                          DataColumn(label: Text('Sumindo'), numeric: true),
                          DataColumn(label: Text('Ticket'), numeric: true),
                        ],
                        rows: [
                          for (final b in porBarbeiro)
                            DataRow(
                              onSelectChanged: (_) => setState(() => _barbeiro = nomes.entries.firstWhere((e) => e.value == b.$1).key),
                              cells: [
                                DataCell(Text(b.$1, style: const TextStyle(fontWeight: FontWeight.w700))),
                                DataCell(Text('${b.$2.clientes}')),
                                DataCell(Text('${b.$2.taxaRetorno.toStringAsFixed(0)}%')),
                                DataCell(Text('${b.$2.fidelidade.toStringAsFixed(0)}%')),
                                DataCell(Text('${b.$2.novos}')),
                                DataCell(Text('${b.$2.emRisco}')),
                                DataCell(Text(brl(b.$2.ticket))),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ]),
                ),
              ),
            const SizedBox(height: 6),
            Builder(builder: (context) {
              final chamar = _listaClientes(
                    'Chamar de volta (${n.listaRisco.length})',
                    'Passaram do tempo de costume e não têm horário marcado. Os que mais gastaram aparecem primeiro.',
                    [
                      for (final r in n.listaRisco.take(20))
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.warning_amber, color: laranja),
                          title: Text(r.$2.isEmpty ? 'Cliente' : r.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('Última vez: ${fmtData(r.$4)} (${DateTime.now().difference(r.$4).inDays} dias) • ${r.$5} visita(s) • ${brl(r.$6)}'),
                          trailing: IconButton(
                            tooltip: 'Chamar no WhatsApp',
                            icon: const Icon(Icons.chat, color: Color(0xFF25A55A)),
                            onPressed: () => _chamar(r.$2, r.$3),
                          ),
                        ),
                    ],
                    vazio: 'Nenhum cliente sumindo. 👏',
                  );
              final previstos = _listaClientes(
                    'Devem voltar esta semana (${n.retornosPrevistos.length})',
                    'Pelo intervalo de costume, já está na hora deles — e ainda não marcaram.',
                    [
                      for (final r in n.retornosPrevistos.take(20))
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event_repeat, color: verdeOk),
                          title: Text(r.$2.isEmpty ? 'Cliente' : r.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('Previsto para ${fmtData(r.$4)}'),
                          trailing: IconButton(
                            tooltip: 'Chamar no WhatsApp',
                            icon: const Icon(Icons.chat, color: Color(0xFF25A55A)),
                            onPressed: () => _chamar(r.$2, r.$3),
                          ),
                        ),
                    ],
                    vazio: 'Ninguém previsto para os próximos dias.',
                  );
              return largo
                  ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: chamar), const SizedBox(width: 8), Expanded(child: previstos)])
                  : Column(children: [chamar, previstos]);
            }),
            const SizedBox(height: 8),
            _listaClientes(
              'Clientes mais fiéis',
              'Quem mais veio no período.',
              [
                for (final (i, f) in n.fieis.indexed)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                    title: Text(f.$1.isEmpty ? 'Cliente' : f.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${f.$3} visita(s) • ${brl(f.$4)}'),
                  ),
              ],
            ),
          ]),
        );
      },
    );
  }
}
