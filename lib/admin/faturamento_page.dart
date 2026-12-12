import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';
import '../core/xlsx.dart';

/// Relatório do contador: um único arquivo Excel (.xlsx) com três abas —
/// Contas a Pagar, Contas a Receber e Resumo — sempre do período escolhido.
class FaturamentoPage extends StatefulWidget {
  const FaturamentoPage({super.key});
  @override
  State<FaturamentoPage> createState() => _FaturamentoPageState();
}

class _FaturamentoPageState extends State<FaturamentoPage> {
  DateTime _mes = inicioMes(DateTime.now());
  bool _anoInteiro = false;
  bool _gerando = false;

  DateTime get _ini => _anoInteiro ? DateTime(_mes.year) : _mes;
  DateTime get _fim => _anoInteiro ? DateTime(_mes.year + 1) : proximoMes(_mes);
  String get _rotulo => _anoInteiro ? 'Ano de ${_mes.year}' : fmtMes(_mes);

  static String _status(Map<String, dynamic> m, bool receita) {
    final s = str(m['status']);
    if (s == 'pago') return receita ? 'Recebida' : 'Paga';
    if (s == 'cancelado') return 'Cancelada';
    final v = toDate(m['vencimento']);
    if (v != null && inicioDia(v).isBefore(inicioDia(DateTime.now()))) return 'Vencida';
    return 'A vencer';
  }

  /// Conta entra no período se venceu nele ou foi paga/recebida nele.
  bool _noPeriodo(Map<String, dynamic> m) {
    bool dentro(DateTime? d) => d != null && !d.isBefore(_ini) && d.isBefore(_fim);
    return dentro(toDate(m['vencimento'])) || (m['status'] == 'pago' && dentro(toDate(m['dataPagamento'])));
  }

  Future<void> _exportar(List<Map<String, dynamic>> pagar, List<Map<String, dynamic>> receber, AppConfig cfg) async {
    setState(() => _gerando = true);
    try {
      List<List<CelulaXlsx>> linhas(List<Map<String, dynamic>> l, bool receita) => [
            for (final m in l)
              [
                CelulaXlsx.data(toDate(m['criadoEm']) ?? toDate(m['vencimento'])),
                CelulaXlsx.data(toDate(m['vencimento'])),
                CelulaXlsx.texto(str(m[receita ? 'cliente' : 'fornecedor'])),
                CelulaXlsx.texto(str(m['descricao'])),
                CelulaXlsx.texto(str(m['categoria']).isEmpty ? 'Outros' : str(m['categoria'])),
                CelulaXlsx.moeda(toDouble(m['valor'])),
                CelulaXlsx.texto(_status(m, receita)),
                CelulaXlsx.data(m['status'] == 'pago' ? toDate(m['dataPagamento']) : null),
                CelulaXlsx.texto(str(m['formaPagamento'])),
              ]
          ];
      double soma(List<Map<String, dynamic>> l, bool Function(Map<String, dynamic>) f) =>
          r2(l.where(f).fold<double>(0, (a, m) => a + toDouble(m['valor'])));
      bool vivo(Map<String, dynamic> m) => m['status'] != 'cancelado';
      bool pago(Map<String, dynamic> m) => m['status'] == 'pago';
      bool aberto(Map<String, dynamic> m) => vivo(m) && !pago(m);
      bool vencido(Map<String, dynamic> m) => aberto(m) && _status(m, false) == 'Vencida';
      final totP = soma(pagar, vivo), totR = soma(receber, vivo);
      final pagas = soma(pagar, pago), recebidas = soma(receber, pago);
      final abP = soma(pagar, aberto), abR = soma(receber, aberto);
      CelulaXlsx t(String s, {bool n = false}) => CelulaXlsx.texto(s, negrito: n);
      CelulaXlsx v(double x, {bool n = false}) => CelulaXlsx.moeda(x, negrito: n);
      final resumo = <List<CelulaXlsx>>[
        [t('Empresa'), t(cfg.razaoSocial.isEmpty ? cfg.nome : cfg.razaoSocial), t('')],
        [t('CNPJ'), t(cfg.cnpj), t('')],
        [t('Período'), t('${fmtData(_ini)} a ${fmtData(_fim.subtract(const Duration(days: 1)))}'), t('')],
        [t(''), t(''), t('')],
        [t('Total de contas a pagar', n: true), v(totP, n: true), CelulaXlsx.numero(pagar.where(vivo).length)],
        [t('   Pagas'), v(pagas), CelulaXlsx.numero(pagar.where(pago).length)],
        [t('   Em aberto'), v(abP), CelulaXlsx.numero(pagar.where(aberto).length)],
        [t('   Vencidas'), v(soma(pagar, vencido)), CelulaXlsx.numero(pagar.where(vencido).length)],
        [t('Total de contas a receber', n: true), v(totR, n: true), CelulaXlsx.numero(receber.where(vivo).length)],
        [t('   Recebidas'), v(recebidas), CelulaXlsx.numero(receber.where(pago).length)],
        [t('   Em aberto'), v(abR), CelulaXlsx.numero(receber.where(aberto).length)],
        [t('   Vencidas'), v(soma(receber, vencido)), CelulaXlsx.numero(receber.where(vencido).length)],
        [t(''), t(''), t('')],
        [t('Resultado realizado (recebidas − pagas)', n: true), v(r2(recebidas - pagas), n: true), t('')],
        [t('Saldo previsto (a receber − a pagar)', n: true), v(r2(totR - totP), n: true), t('')],
        [t('Contas canceladas não entram nos totais.'), t(''), t('')],
      ];
      const larg = [13.0, 13.0, 26.0, 38.0, 18.0, 14.0, 12.0, 15.0, 18.0];
      final bytes = gerarXlsx([
        AbaXlsx(
          nome: 'Contas a Pagar',
          cabecalho: const ['Lançamento', 'Vencimento', 'Fornecedor', 'Descrição', 'Categoria', 'Valor', 'Status', 'Data pagamento', 'Forma'],
          linhas: linhas(pagar, false),
          larguras: larg,
        ),
        AbaXlsx(
          nome: 'Contas a Receber',
          cabecalho: const ['Lançamento', 'Vencimento', 'Cliente', 'Descrição', 'Categoria', 'Valor', 'Status', 'Data recebimento', 'Forma'],
          linhas: linhas(receber, true),
          larguras: larg,
        ),
        AbaXlsx(nome: 'Resumo', cabecalho: const ['Indicador', 'Valor', 'Quantidade'], linhas: resumo, larguras: const [42, 18, 12], filtro: false),
      ]);
      final sufixo = _anoInteiro ? '${_mes.year}' : '${_mes.year}-${_mes.month.toString().padLeft(2, '0')}';
      final nome = 'relatorio_contador_$sufixo.xlsx';
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, name: nome, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        fileNameOverrides: [nome],
        subject: '${cfg.nome} — Relatório do contador ($_rotulo)',
        text: 'Relatório do contador — $_rotulo',
      ));
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível gerar a planilha: $e');
    } finally {
      if (mounted) setState(() => _gerando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: false, label: Text('Mês')), ButtonSegment(value: true, label: Text('Ano inteiro'))],
          selected: {_anoInteiro},
          onSelectionChanged: (s) => setState(() => _anoInteiro = s.first),
        ),
      ),
      if (_anoInteiro)
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year - 1, _mes.month)), icon: const Icon(Icons.chevron_left)),
          Text('${_mes.year}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          IconButton(onPressed: () => setState(() => _mes = DateTime(_mes.year + 1, _mes.month)), icon: const Icon(Icons.chevron_right)),
        ])
      else
        SeletorMes(mes: _mes, onChanged: (m) => setState(() => _mes = m)),
      Expanded(
        // vencimento no período + pagos no período (podem ter vencido antes): junta as duas consultas sem repetir
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          key: ValueKey('v_${_ini.millisecondsSinceEpoch}_${_fim.millisecondsSinceEpoch}'),
          stream: col('lancamentos')
              .where('vencimento', isGreaterThanOrEqualTo: Timestamp.fromDate(_ini))
              .where('vencimento', isLessThan: Timestamp.fromDate(_fim))
              .snapshots(),
          builder: (c, sv) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            key: ValueKey('p_${_ini.millisecondsSinceEpoch}_${_fim.millisecondsSinceEpoch}'),
            stream: col('lancamentos')
                .where('dataPagamento', isGreaterThanOrEqualTo: Timestamp.fromDate(_ini))
                .where('dataPagamento', isLessThan: Timestamp.fromDate(_fim))
                .snapshots(),
            builder: (c, sp) {
              if (sv.hasError) return ErroTela(sv.error);
              if (sp.hasError) return ErroTela(sp.error);
              if (!sv.hasData || !sp.hasData) return const Center(child: CircularProgressIndicator());
              final porId = <String, Map<String, dynamic>>{
                for (final d in [...sv.data!.docs, ...sp.data!.docs]) d.id: {...d.data(), '_id': d.id}
              };
              int ordem(Map<String, dynamic> a, Map<String, dynamic> b) =>
                  (toDate(a['vencimento']) ?? DateTime(2000)).compareTo(toDate(b['vencimento']) ?? DateTime(2000));
              final todos = porId.values.where(_noPeriodo).toList()..sort(ordem);
              final pagar = todos.where((m) => m['tipo'] == 'pagar').toList();
              final receber = todos.where((m) => m['tipo'] == 'receber').toList();
              double s(List<Map<String, dynamic>> l, bool pagos) => l
                  .where((m) => m['status'] != 'cancelado' && (m['status'] == 'pago') == pagos)
                  .fold<double>(0, (a, m) => a + toDouble(m['valor']));
              Widget kpi(String t, double v, Color cor) => Expanded(
                    child: Container(
                      margin: const EdgeInsets.all(4),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(14), border: Border.all(color: linhaCor)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: textoSuave)),
                        FittedBox(child: Text(brl(v), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: cor))),
                      ]),
                    ),
                  );
              Widget lista(String titulo, List<Map<String, dynamic>> l, bool receita) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Secao('$titulo (${l.length})'),
                    if (l.isEmpty) Padding(padding: const EdgeInsets.all(14), child: Text('Nada neste período.', style: TextStyle(color: textoSuave))),
                    for (final m in l.take(30))
                      ListTile(
                        dense: true,
                        title: Text(str(m['descricao']), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text([
                          'venc. ${fmtData(toDate(m['vencimento']) ?? DateTime.now())}',
                          if (str(m[receita ? 'cliente' : 'fornecedor']).isNotEmpty) str(m[receita ? 'cliente' : 'fornecedor']),
                          _status(m, receita),
                        ].join(' • ')),
                        trailing: Text(brl(toDouble(m['valor'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    if (l.length > 30)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: Text('+ ${l.length - 30} na planilha', style: TextStyle(color: textoSuave, fontSize: 12)),
                      ),
                  ]);
              return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Column(children: [
                    Row(children: [kpi('Pagas', s(pagar, true), vermelho), kpi('A pagar', s(pagar, false), laranja)]),
                    Row(children: [kpi('Recebidas', s(receber, true), verdeOk), kpi('A receber', s(receber, false), const Color(0xFF3B82F6))]),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: FilledButton.icon(
                    onPressed: _gerando || todos.isEmpty ? null : () => _exportar(pagar, receber, cfg),
                    icon: _gerando ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.table_view),
                    label: const Text('Gerar planilha Excel para o contador'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Um arquivo só, com as abas Contas a Pagar, Contas a Receber e Resumo — $_rotulo.',
                      style: TextStyle(color: textoSuave, fontSize: 12.5)),
                ),
                lista('Contas a pagar', pagar, false),
                lista('Contas a receber', receber, true),
              ]);
            },
          ),
        ),
      ),
    ]);
  }
}
