import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:share_plus/share_plus.dart';

import '../admin/lancamento_detalhe.dart';
import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Módulo financeiro no padrão Hankx: Início, Calendário, Lançamentos, Gráficos e Relatórios.
///
/// Regra única de saldo (igual ao Hankx): saldo do dia = saldo informado + entradas − saídas com data até o dia.
/// A data de um lançamento é a do pagamento (quando realizado) ou a do vencimento (quando pendente).
/// Lançamentos cancelados continuam no histórico (riscados), mas saem de saldos, totais, gráficos e relatórios.
///
/// O mesmo módulo atende a barbearia e o barbeiro, cada um com o SEU banco de lançamentos:
/// - barbearia: barbearias/{id}/lancamentos (+ barbearias/{id}/fin_config/geral)
/// - barbeiro:  barbeiros/{uid}/lancamentos (+ barbeiros/{uid}/fin_config/geral)
/// Os dois nunca se misturam; o que vem de fora (comissões e aluguéis) entra só para leitura.
class FinanceiroEspaco {
  final String titulo;
  final CollectionReference<Map<String, dynamic>> lancamentos;
  final DocumentReference<Map<String, dynamic>> config;
  final List<String> categoriasReceber;
  final List<String> categoriasPagar;

  /// Itens somente leitura vindos de outros módulos (ex.: comissões a receber, aluguel de cadeira a pagar).
  final Stream<List<Map<String, dynamic>>>? extras;
  final bool podeEditar;
  const FinanceiroEspaco({
    required this.titulo,
    required this.lancamentos,
    required this.config,
    required this.categoriasReceber,
    required this.categoriasPagar,
    this.extras,
    this.podeEditar = true,
  });
}

/// Um lançamento já normalizado para os cálculos.
class Lanc {
  final String id;
  final bool receita;
  final double valor;
  final DateTime data; // data efetiva (pagamento ou vencimento)
  final DateTime venc;
  final bool pago;
  final bool cancelado;
  final String descricao;
  final String categoria;
  final String forma;
  final Map<String, dynamic> m;
  final Doc? doc;
  final bool somenteLeitura;
  Lanc._(this.id, this.receita, this.valor, this.data, this.venc, this.pago, this.cancelado, this.descricao, this.categoria, this.forma,
      this.m, this.doc, this.somenteLeitura);

  factory Lanc.de(Map<String, dynamic> m, {Doc? doc, String? id}) {
    final venc = toDate(m['vencimento']) ?? DateTime.now();
    final pago = m['status'] == 'pago';
    final data = pago ? (toDate(m['dataPagamento']) ?? venc) : venc;
    return Lanc._(
      doc?.id ?? id ?? str(m['id']),
      m['tipo'] == 'receber',
      toDouble(m['valor']),
      data,
      venc,
      pago,
      m['status'] == 'cancelado',
      str(m['descricao']),
      str(m['categoria']).isEmpty ? 'Outros' : str(m['categoria']),
      str(m['formaPagamento']),
      m,
      doc,
      doc == null,
    );
  }
  double get sinal => receita ? valor : -valor;
  DateTime get dia => inicioDia(data);
}

enum _Modo { mensal, anual, periodo }

/// Ponto de entrada do módulo (abre na aba pedida).
class FinanceiroHankxPage extends StatefulWidget {
  final FinanceiroEspaco espaco;
  final int abaInicial; // 0 Início, 1 Calendário, 2 Lançamentos, 3 Gráficos, 4 Relatórios
  final String? tipoInicial; // 'receber' | 'pagar' (filtro inicial em Lançamentos)
  const FinanceiroHankxPage({super.key, required this.espaco, this.abaInicial = 0, this.tipoInicial});
  @override
  State<FinanceiroHankxPage> createState() => _FinanceiroHankxPageState();
}

class _FinanceiroHankxPageState extends State<FinanceiroHankxPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this, initialIndex: widget.abaInicial);
  final _hoje = inicioDia(DateTime.now());
  // filtros (compartilhados entre as abas, como no Hankx)
  _Modo _modo = _Modo.mensal;
  DateTime _mes = inicioMes(DateTime.now());
  int _ano = DateTime.now().year;
  DateTime _de = inicioMes(DateTime.now());
  DateTime _ate = inicioDia(DateTime.now());
  String _status = 'todos'; // todos | pendentes | realizados | cancelados
  late String _tipo = widget.tipoInicial ?? 'todos'; // todos | receber | pagar
  String _busca = '';
  bool _calSaldo = true;
  DateTime? _calDia;
  int _projMeses = 6;

  // dados
  StreamSubscription? _s1, _s2, _s3;
  List<Lanc> _docs = [];
  List<Lanc> _extras = [];
  Map<String, dynamic> _cfg = {};
  bool _carregou = false;
  Object? _erro;

  DateTime get _corte => DateTime(DateTime.now().year - 1, 1, 1);

  @override
  void initState() {
    super.initState();
    _s1 = widget.espaco.lancamentos.where('vencimento', isGreaterThanOrEqualTo: Timestamp.fromDate(_corte)).snapshots().listen(
      (q) => setState(() {
        _docs = [for (final d in q.docs) Lanc.de(d.data(), doc: d)];
        _carregou = true;
      }),
      onError: (e) => setState(() => _erro = e),
    );
    _s2 = widget.espaco.config.snapshots().listen((d) => setState(() => _cfg = d.data() ?? {}), onError: (_) {});
    _s3 = widget.espaco.extras?.listen((l) => setState(() => _extras = [for (final m in l) Lanc.de(m, id: str(m['id']))]), onError: (_) {});
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _s1?.cancel();
    _s2?.cancel();
    _s3?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ cálculos
  List<Lanc> get _todos => [..._docs, ..._extras];
  List<Lanc> get _vivos => _todos.where((l) => !l.cancelado).toList();
  double get _saldoInformado => toDouble(_cfg['saldoInicial']);
  DateTime get _dataSaldo => toDate(_cfg['saldoData']) ?? _corte.subtract(const Duration(days: 1));

  /// Saldo informado + entradas − saídas até a data (inclusive). Antes da data informada, desconta para trás.
/// Até hoje conta só o realizado; depois de hoje soma também o que está agendado (projeção).
  double saldoEm(DateTime dia, {bool soRealizados = false}) {
    var s = _saldoInformado;
    final base = inicioDia(_dataSaldo);
    final alvo = inicioDia(dia);
    for (final l in _vivos) {
      // Até hoje o saldo é o dinheiro que de fato entrou/saiu (só o que foi pago/recebido).
      // Contas em aberto só entram na projeção, a partir de amanhã (atrasadas não contam até serem baixadas).
      if (!l.pago && (soRealizados || !l.dia.isAfter(_hoje))) continue;
      final d = l.dia;
      if (!alvo.isBefore(base)) {
        if (d.isAfter(base) && !d.isAfter(alvo)) s += l.sinal;
      } else {
        if (d.isAfter(alvo) && !d.isAfter(base)) s -= l.sinal;
      }
    }
    return r2(s);
  }

  (DateTime, DateTime) _faixa([_Modo? m]) => switch (m ?? _modo) {
        _Modo.mensal => (_mes, proximoMes(_mes).subtract(const Duration(days: 1))),
        _Modo.anual => (DateTime(_ano), DateTime(_ano, 12, 31)),
        _Modo.periodo => _de.isAfter(_ate) ? (_ate, _de) : (_de, _ate),
      };

  bool _statusOk(Lanc l, [String? st]) => switch (st ?? _status) {
        'pendentes' => !l.pago && !l.cancelado,
        'realizados' => l.pago && !l.cancelado,
        'cancelados' => l.cancelado,
        _ => !l.cancelado,
      };

  List<Lanc> _noPeriodo({bool ignorarTipo = false, String? status}) {
    final (a, b) = _faixa();
    final q = _busca.toLowerCase();
    return _todos
        .where((l) =>
            !l.dia.isBefore(a) &&
            !l.dia.isAfter(b) &&
            _statusOk(l, status) &&
            (ignorarTipo || _tipo == 'todos' || (l.receita == (_tipo == 'receber'))) &&
            (q.isEmpty || '${l.descricao} ${l.categoria} ${l.m['cliente'] ?? ''} ${l.m['fornecedor'] ?? ''}'.toLowerCase().contains(q)))
        .toList()
      ..sort((x, y) => x.data.compareTo(y.data));
  }

  static double _soma(Iterable<Lanc> l, bool receita) => r2(l.where((x) => x.receita == receita).fold<double>(0, (a, x) => a + x.valor));

  // ------------------------------------------------------------ ações
  Future<void> _novo([bool? receita]) => editarLancamentoHankx(context, widget.espaco, receita: receita ?? _tipo != 'pagar');

  Future<void> _abrir(Lanc l) async {
    if (l.somenteLeitura) {
      await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: ListTile(
            title: Text(l.descricao, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${l.categoria} • ${fmtData(l.data)} • ${l.pago ? 'realizado' : 'pendente'}\n'
                '${str(l.m['origemTxt']).isEmpty ? 'Informação de outro módulo (somente leitura).' : l.m['origemTxt']}'),
            trailing: Text(brl(l.valor), style: const TextStyle(fontWeight: FontWeight.w800)),
            isThreeLine: true,
          ),
        ),
      );
      return;
    }
    final d = l.doc!;
    final origem = str(l.m['origem']);
    final automatico = const ['comanda', 'estorno', 'venda', 'aluguel', 'taxa_aluguel', 'fechamento', 'comissao_pacote', 'comissao_pacote_estorno'].contains(origem);
    final podeBaixar = !automatico || const ['aluguel', 'taxa_aluguel', 'fechamento', 'comissao_pacote', 'comissao_pacote_estorno'].contains(origem);
    await detalheLancamento(context, d, acoes: [
      if (widget.espaco.podeEditar && !l.cancelado && podeBaixar)
        ListTile(
          leading: Icon(l.pago ? Icons.undo : Icons.check_circle, color: l.pago ? null : verdeOk),
          title: Text(l.pago ? 'Voltar para pendente' : (l.receita ? 'Marcar como recebido' : 'Marcar como pago')),
          onTap: () async {
            Navigator.pop(context);
            if (l.pago) {
              await d.reference.update({'status': 'aberto', 'dataPagamento': null});
              if (origem == 'aluguel' && str(l.m['refId']).isNotEmpty) {
                await db.collection('alugueis').doc(str(l.m['refId'])).update({'pagamentoStatus': 'pendente', 'pagoEm': null}).catchError((_) {});
              }
              if (origem == 'fechamento' && str(l.m['refId']).isNotEmpty) {
                await marcarComissoesPagas(d.reference.parent.parent!, str(l.m['refId']), null).catchError((_) {});
              }
              if (origem == 'comissao_pacote' && str(l.m['refId']).isNotEmpty) {
                await d.reference.parent.parent!.collection('comissoes').doc(str(l.m['refId'])).update({'pagaEm': null}).catchError((_) {});
              }
            } else {
              await baixarLancamento(context, d);
            }
          },
        ),
      if (widget.espaco.podeEditar && !automatico && !l.cancelado)
        ListTile(
          leading: const Icon(Icons.edit),
          title: const Text('Editar'),
          onTap: () {
            Navigator.pop(context);
            editarLancamentoHankx(context, widget.espaco, doc: d);
          },
        ),
      if (widget.espaco.podeEditar && !automatico)
        ListTile(
          leading: Icon(l.cancelado ? Icons.restore : Icons.block, color: l.cancelado ? verdeOk : laranja),
          title: Text(l.cancelado ? 'Reativar lançamento' : 'Cancelar lançamento'),
          subtitle: Text(l.cancelado ? 'Volta a contar nos saldos.' : 'Continua no histórico, riscado, mas sai dos saldos.'),
          onTap: () async {
            Navigator.pop(context);
            await d.reference.update(l.cancelado
                ? {'status': str(l.m['statusAntes']).isEmpty ? 'aberto' : l.m['statusAntes'], 'canceladoEm': null}
                : {'statusAntes': l.m['status'], 'status': 'cancelado', 'canceladoEm': FieldValue.serverTimestamp(), 'canceladoPor': str(auth.currentUser?.email)});
          },
        ),
      if (automatico)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            origem == 'comanda'
                ? 'Lançamento gerado pela comanda. Para desfazer, estorne a comanda (o histórico é preservado).'
                : 'Lançamento automático: não pode ser alterado aqui.',
            style: TextStyle(color: textoSuave, fontSize: 13),
          ),
        ),
    ]);
  }

  // ------------------------------------------------------------ widgets comuns
  Widget _seg<T>(List<(T, String)> ops, T atual, ValueChanged<T> f) => SegmentedButton<T>(
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: [for (final (v, t) in ops) ButtonSegment(value: v, label: Text(t))],
        selected: {atual},
        onSelectionChanged: (s) => setState(() => f(s.first)),
      );

  Widget _navPeriodo({bool soMes = false}) {
    final modo = soMes ? _Modo.mensal : _modo;
    String rotuloP;
    switch (modo) {
      case _Modo.mensal:
        rotuloP = fmtMes(_mes);
      case _Modo.anual:
        rotuloP = '$_ano';
      case _Modo.periodo:
        rotuloP = '${fmtData(_faixa().$1)} a ${fmtData(_faixa().$2)}';
    }
    void mover(int k) => setState(() {
          if (modo == _Modo.mensal) {
            _mes = DateTime(_mes.year, _mes.month + k);
            _calDia = null;
          } else if (modo == _Modo.anual) {
            _ano += k;
          }
        });
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      if (modo != _Modo.periodo) IconButton(icon: Icon(Icons.chevron_left, color: azulAcao), onPressed: () => mover(-1)),
      TextButton(
        onPressed: modo == _Modo.periodo
            ? () async {
                final r = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  initialDateRange: DateTimeRange(start: _faixa().$1, end: _faixa().$2),
                );
                if (r != null) {
                  setState(() {
                    _de = inicioDia(r.start);
                    _ate = inicioDia(r.end);
                  });
                }
              }
            : () => setState(() {
                  _mes = inicioMes(DateTime.now());
                  _ano = DateTime.now().year;
                }),
        child: Text(rotuloP, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      if (modo != _Modo.periodo) IconButton(icon: Icon(Icons.chevron_right, color: azulAcao), onPressed: () => mover(1)),
    ]);
  }

  Widget _filtrosPeriodo({bool comStatus = true, bool comCancelados = false}) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Column(children: [
          _seg<_Modo>([(_Modo.mensal, 'Mensal'), (_Modo.anual, 'Anual'), (_Modo.periodo, 'Período')], _modo, (v) => _modo = v),
          _navPeriodo(),
          if (comStatus)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (v, t) in [
                  ('todos', 'Todos'),
                  ('pendentes', 'Pendentes'),
                  ('realizados', 'Realizados'),
                  if (comCancelados) ('cancelados', 'Cancelados'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(t), selected: _status == v, onSelected: (_) => setState(() => _status = v)),
                  ),
              ]),
            ),
        ]),
      );

  Widget _cartao({required Widget child, EdgeInsets? margem, Color? cor, VoidCallback? onTap}) => Container(
        margin: margem ?? const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: Material(
          color: cor ?? superficie,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: linhaCor)),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(padding: const EdgeInsets.all(14), child: child),
          ),
        ),
      );

  Widget _linhaLanc(Lanc l, {bool data = true}) {
    final cor = l.cancelado ? textoSuave : (l.receita ? corEntrada : corSaida);
    final atrasado = !l.pago && !l.cancelado && l.venc.isBefore(_hoje);
    return InkWell(
      onTap: () => _abrir(l),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: linhaCor), left: BorderSide(color: cor, width: 3))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.descricao,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, decoration: l.cancelado ? TextDecoration.lineThrough : null)),
              Text(
                [
                  if (data) fmtData(l.data),
                  l.categoria,
                  if (l.cancelado) 'CANCELADO' else if (l.pago) (l.receita ? 'recebido' : 'pago') else (atrasado ? 'ATRASADO' : 'pendente'),
                  if (l.somenteLeitura) str(l.m['origemCurta']),
                ].where((x) => x.isNotEmpty).join(' • '),
                style: TextStyle(color: atrasado ? vermelho : textoSuave, fontSize: 12.5),
              ),
            ]),
          ),
          Text('${l.receita ? '+' : '−'} ${brl(l.valor)}',
              style: TextStyle(fontWeight: FontWeight.w800, color: cor, decoration: l.cancelado ? TextDecoration.lineThrough : null)),
        ]),
      ),
    );
  }

  Widget _lista(List<Lanc> l, {String vazio = 'Nenhum lançamento neste período.'}) {
    if (l.isEmpty) return Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(vazio, style: TextStyle(color: textoSuave))));
    final grupos = <DateTime, List<Lanc>>{};
    for (final x in l) {
      grupos.putIfAbsent(x.dia, () => []).add(x);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final e in grupos.entries) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Row(children: [
            Expanded(
              child: Text('${fmtDiaSemana(e.key)}, ${fmtData(e.key)}', style: TextStyle(color: textoSuave, fontWeight: FontWeight.w700)),
            ),
            Text(brl(e.value.where((x) => !x.cancelado).fold<double>(0, (a, x) => a + x.sinal)),
                style: TextStyle(color: textoSuave, fontWeight: FontWeight.w700)),
          ]),
        ),
        for (final x in e.value) _linhaLanc(x, data: false),
      ],
    ]);
  }

  Widget _tres(double rec, double desp, double saldo) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: Row(children: [
          for (final (t, v, cor) in [('Entradas', rec, corEntrada), ('Saídas', desp, corSaida), ('Saldo final', saldo, corSaldo(saldo))])
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(14), border: Border.all(color: linhaCor)),
                child: Column(children: [
                  Text(t, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                  FittedBox(child: Text(brl(v), style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 16))),
                ]),
              ),
            ),
        ]),
      );

  // ------------------------------------------------------------ abas
  Widget _inicio(bool largo) {
    final (a, b) = _faixa();
    final lista = _noPeriodo(ignorarTipo: true);
    final rec = _soma(lista, true), desp = _soma(lista, false), per = r2(rec - desp);
    final soReal = _status == 'realizados';
    final temHoje = !_hoje.isBefore(a) && !_hoje.isAfter(b);
    final acum = saldoEm(b.isAfter(_hoje) && !temHoje ? b : _hoje, soRealizados: soReal);
    final atual = saldoEm(_hoje);
    final pct = rec > 0 ? (per / rec).clamp(0.0, 1.0) : 0.0;
    final pendentes = _vivos.where((l) => !l.pago).toList();
    final aReceber = pendentes.where((l) => l.receita && !l.dia.isBefore(a) && !l.dia.isAfter(b));
    final aPagar = pendentes.where((l) => !l.receita && !l.dia.isBefore(a) && !l.dia.isAfter(b));
    final atrasadosR = pendentes.where((l) => l.receita && l.venc.isBefore(_hoje)).length;
    final atrasadosP = pendentes.where((l) => !l.receita && l.venc.isBefore(_hoje)).length;
    final vencendo = pendentes
        .where((l) => !l.receita && !l.venc.isAfter(_hoje.add(const Duration(days: 7))) && l.venc.isAfter(_hoje.subtract(const Duration(days: 60))))
        .toList()
      ..sort((x, y) => x.venc.compareTo(y.venc));

    final resumo = Column(children: [
      _cartao(
        child: Column(children: [
          Row(children: [
            SizedBox(
              width: 96,
              height: 96,
              child: Stack(alignment: Alignment.center, children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(value: pct.toDouble(), strokeWidth: 10, backgroundColor: superficie2, color: azulMarinho),
                ),
                Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${(pct * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                  Text('sobra', style: TextStyle(color: textoSuave, fontSize: 11)),
                ]),
              ]),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Saldo acumulado', style: TextStyle(color: textoSuave)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(brl(acum), style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: corSaldo(acum))),
                ),
                InkWell(
                  onTap: widget.espaco.podeEditar ? _informarSaldo : null,
                  child: Row(children: [
                    Text('Saldo atual: ', style: TextStyle(color: textoSuave, fontSize: 13)),
                    Text(brl(atual), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: corSaldo(atual))),
                    if (widget.espaco.podeEditar) Icon(Icons.edit, size: 14, color: textoSuave),
                  ]),
                ),
              ]),
            ),
          ]),
          const Divider(height: 22),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Saldo do período', style: TextStyle(color: textoSuave, fontSize: 12.5)),
                Text(brl(per), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: corSaldo(per))),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('Saldo do dia', style: TextStyle(color: textoSuave, fontSize: 12.5)),
              Text(brl(atual), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: corSaldo(atual))),
            ]),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            for (final (t, v, cor, fundo) in [('Entradas', rec, corEntrada, corEntrada.withAlpha(24)), ('Saídas', desp, corSaida, tintVermelho)])
              Expanded(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: fundo, borderRadius: BorderRadius.circular(12)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t, style: TextStyle(color: cor, fontSize: 12.5)),
                    FittedBox(child: Text(brl(v), style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 17))),
                  ]),
                ),
              ),
          ]),
        ]),
      ),
      Row(children: [
        Expanded(
          child: _cartao(
            margem: const EdgeInsets.fromLTRB(12, 10, 5, 0),
            onTap: () => setState(() {
              _tipo = 'receber';
              _status = 'pendentes';
              _tabs.animateTo(2);
            }),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [const Icon(Icons.download_for_offline_outlined, color: corEntrada, size: 18), const SizedBox(width: 4), Text('A receber', style: TextStyle(color: textoSuave))]),
              FittedBox(child: Text(brl(_soma(aReceber, true)), style: const TextStyle(color: corEntrada, fontWeight: FontWeight.w800, fontSize: 18))),
              Text(atrasadosR > 0 ? '$atrasadosR atrasada(s)' : 'em dia', style: TextStyle(color: atrasadosR > 0 ? vermelho : textoSuave, fontSize: 12)),
            ]),
          ),
        ),
        Expanded(
          child: _cartao(
            margem: const EdgeInsets.fromLTRB(5, 10, 12, 0),
            onTap: () => setState(() {
              _tipo = 'pagar';
              _status = 'pendentes';
              _tabs.animateTo(2);
            }),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [const Icon(Icons.credit_card, color: vermelho, size: 18), const SizedBox(width: 4), Text('A pagar', style: TextStyle(color: textoSuave))]),
              FittedBox(child: Text(brl(_soma(aPagar, false)), style: const TextStyle(color: vermelho, fontWeight: FontWeight.w800, fontSize: 18))),
              Text(atrasadosP > 0 ? '$atrasadosP atrasada(s)' : 'em dia', style: TextStyle(color: atrasadosP > 0 ? vermelho : textoSuave, fontSize: 12)),
            ]),
          ),
        ),
      ]),
      if (vencendo.isNotEmpty)
        _cartao(
          cor: tintAmarelo,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [Icon(Icons.notifications_active_outlined, color: laranja), SizedBox(width: 6), Text('Vencimentos próximos', style: TextStyle(fontWeight: FontWeight.w800))]),
            const SizedBox(height: 6),
            for (final l in vencendo.take(6))
              InkWell(
                onTap: () => _abrir(l),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: Text(l.descricao, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text(l.venc.isBefore(_hoje) ? 'atrasada ${fmtDataCurta(l.venc)}  ' : '${fmtDataCurta(l.venc)}  ',
                        style: TextStyle(color: l.venc.isBefore(_hoje) ? vermelho : textoSuave, fontSize: 12)),
                    Text(brl(l.valor), style: const TextStyle(color: vermelho, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
            if (vencendo.length > 6) Text('+ ${vencendo.length - 6} outras', style: TextStyle(color: textoSuave, fontSize: 12)),
          ]),
        ),
    ]);
    final proximos = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
        child: Text('Lançamentos do período', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      ),
      _lista(lista),
    ]);
    return ListView(padding: const EdgeInsets.only(bottom: 100), children: [
      _filtrosPeriodo(),
      _painelContas(a, b),
      if (largo)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: resumo), Expanded(child: proximos)])
      else ...[resumo, proximos],
    ]);
  }

  /// Visão consolidada das contas no período: previsto (em aberto) separado do realizado (pago/recebido).
  Widget _painelContas(DateTime a, DateTime b) {
    bool noPeriodoVenc(Lanc l) => !inicioDia(l.venc).isBefore(a) && !inicioDia(l.venc).isAfter(b);
    bool noPeriodoReal(Lanc l) => !l.dia.isBefore(a) && !l.dia.isAfter(b);
    final abertas = _vivos.where((l) => !l.pago && noPeriodoVenc(l)).toList();
    final aPagar = _soma(abertas, false), aReceber = _soma(abertas, true);
    final vencidas = _vivos.where((l) => !l.pago && inicioDia(l.venc).isBefore(_hoje)).toList();
    final aVencer = abertas.where((l) => !inicioDia(l.venc).isBefore(_hoje)).toList();
    final pagas = _soma(_vivos.where((l) => l.pago && noPeriodoReal(l)), false);
    final recebidas = _soma(_vivos.where((l) => l.pago && noPeriodoReal(l)), true);
    // saldo projetado do período = realizado no período + o que ainda está previsto para o período
    final projetado = r2(recebidas - pagas + aReceber - aPagar);
    Widget ind(String t, double v, Color cor, IconData ic, String sub, VoidCallback? onTap) => SizedBox(
          width: 180,
          child: _cartao(
            margem: EdgeInsets.zero,
            onTap: onTap,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(ic, color: cor, size: 17),
                const SizedBox(width: 5),
                Expanded(child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5))),
              ]),
              FittedBox(fit: BoxFit.scaleDown, child: Text(brl(v), style: TextStyle(color: cor, fontWeight: FontWeight.w900, fontSize: 17))),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 11.5)),
            ]),
          ),
        );
    void ver(String tipo, String status) => setState(() {
          _tipo = tipo;
          _status = status;
          _tabs.animateTo(2);
        });
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Contas do período', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ind('Contas a pagar', aPagar, vermelho, Icons.credit_card, '${abertas.where((l) => !l.receita).length} em aberto', () => ver('pagar', 'pendentes')),
          ind('Contas a receber', aReceber, corEntrada, Icons.download_for_offline_outlined, '${abertas.where((l) => l.receita).length} em aberto',
              () => ver('receber', 'pendentes')),
          ind('Vencidas', r2(_soma(vencidas, false) + _soma(vencidas, true)), vermelho, Icons.warning_amber,
              '${vencidas.where((l) => !l.receita).length} a pagar • ${vencidas.where((l) => l.receita).length} a receber', () => ver('todos', 'pendentes')),
          ind('A vencer', r2(_soma(aVencer, false) + _soma(aVencer, true)), laranja, Icons.schedule, '${aVencer.length} conta(s)', () => ver('todos', 'pendentes')),
          ind('Pagas', pagas, textoApp, Icons.task_alt, 'saídas realizadas', () => ver('pagar', 'realizados')),
          ind('Recebidas', recebidas, verdeOk, Icons.savings_outlined, 'entradas realizadas', () => ver('receber', 'realizados')),
          ind('Saldo projetado', projetado, corSaldo(projetado), Icons.trending_up, 'realizado + previsto no período', null),
        ]),
      ]),
    );
  }

  Future<void> _informarSaldo() async {
    final ctl = TextEditingController(text: saldoEm(_hoje).toStringAsFixed(2).replaceAll('.', ','));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Saldo atual'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Informe o saldo que existe hoje (no banco + caixa). Os lançamentos de hoje em diante somam ou subtraem a partir dele.'),
          espaco,
          TextField(controller: ctl, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: rotulo('Saldo de hoje', prefixo: r'R$ ')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok != true) return;
    // O saldo informado vale no fim de hoje: guarda o saldo sem os lançamentos de hoje (eles somam de novo).
    final hojeMov = _vivos.where((l) => l.pago && mesmoDia(l.dia, _hoje)).fold<double>(0, (a, l) => a + l.sinal);
    await widget.espaco.config.set({
      'saldoInicial': r2(parseNum(ctl.text) - hojeMov),
      'saldoData': Timestamp.fromDate(_hoje.subtract(const Duration(days: 1))),
      'saldoInformadoEm': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Widget _calendario(bool largo) {
    final ini = _mes;
    final fim = proximoMes(_mes);
    final dias = fim.subtract(const Duration(days: 1)).day;
    bool tipoOk(Lanc l) => _tipo == 'todos' || l.receita == (_tipo == 'receber');
    final doMes = _todos.where((l) => !l.dia.isBefore(ini) && l.dia.isBefore(fim) && tipoOk(l) && _statusOk(l)).toList();
    final porDia = <int, List<Lanc>>{};
    for (final l in doMes) {
      porDia.putIfAbsent(l.dia.day, () => []).add(l);
    }
    // saldo no fim de cada dia (com os mesmos filtros de status/tipo do Hankx)
    final saldos = <int, double>{};
    // O saldo é sempre do caixa inteiro (entradas e saídas), mesmo com filtro de tipo na lista.
    for (var d = 1; d <= dias; d++) {
      saldos[d] = saldoEm(DateTime(ini.year, ini.month, d), soRealizados: _status == 'realizados');
    }
    final rec = _soma(doMes.where((l) => !l.cancelado), true), desp = _soma(doMes.where((l) => !l.cancelado), false);
    final listaDia = _calDia == null ? doMes : doMes.where((l) => mesmoDia(l.dia, _calDia!)).toList();
    final largura = MediaQuery.sizeOf(context).width;
    final fonteValor = largura >= 900 ? 15.0 : (largura >= 600 ? 14.0 : 12.5);

    // Valores do calendário sempre com duas casas decimais (ex.: 1.234,56).
    final fmt2 = NumberFormat('#,##0.00', 'pt_BR');
    String curto(double v) => fmt2.format(v);
    const verdeSaldo = Color(0xFF1E8E3E);
    Color corAcum(double v) => v < 0 ? vermelho : verdeSaldo;

    final grade = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: LayoutBuilder(builder: (context, box) {
        final cw = box.maxWidth / 7;
        final altura = math.max(cw * 1.08, fonteValor * 4.6);
        return Column(children: [
          Row(children: [
            for (final t in const ['DOM', 'SEG', 'TER', 'QUA', 'QUI', 'SEX', 'SÁB'])
              SizedBox(width: cw, child: Center(child: Text(t, style: TextStyle(fontSize: 12, color: textoSuave, fontWeight: FontWeight.w700)))),
          ]),
          const SizedBox(height: 4),
          Wrap(children: [
            for (var i = 0; i < ini.weekday % 7; i++) SizedBox(width: cw, height: altura),
            for (var d = 1; d <= dias; d++)
              Builder(builder: (context) {
                final data = DateTime(ini.year, ini.month, d);
                final l = (porDia[d] ?? const <Lanc>[]).where((x) => !x.cancelado);
                final ent = _soma(l, true), sai = _soma(l, false);
                final sel = _calDia != null && mesmoDia(_calDia!, data);
                final ehHoje = mesmoDia(data, _hoje);
                final saldo = saldos[d]!;
                final temPend = l.any((x) => !x.pago);
                return SizedBox(
                  width: cw,
                  height: altura,
                  child: Padding(
                    padding: const EdgeInsets.all(1.5),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setState(() => _calDia = sel ? null : data),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
                        decoration: BoxDecoration(
                          color: ehHoje ? azulMarinho.withAlpha(28) : superficie,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: sel ? azulAcao : linhaCor, width: sel ? 2 : 1),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Row(children: [
                            Text('$d', style: TextStyle(fontWeight: FontWeight.w800, fontSize: fonteValor, color: ehHoje ? douradoTexto : null)),
                            const Spacer(),
                            if (temPend) Container(width: 7, height: 7, decoration: const BoxDecoration(color: laranja, shape: BoxShape.circle)),
                          ]),
                          const Spacer(),
                          if (_calSaldo) ...[
                            if (ent > 0) _valorCel('+${curto(ent)}', corEntrada, fonteValor - 1.5),
                            if (sai > 0) _valorCel('−${curto(sai)}', vermelho, fonteValor - 1.5),
                            _valorCel(curto(saldo), corAcum(saldo), fonteValor, forte: !data.isBefore(_hoje) || ehHoje || d == dias),
                          ] else if (ent > 0 || sai > 0)
                            _valorCel('${ent - sai >= 0 ? '+' : '−'}${curto((ent - sai).abs())}', corSaldo(ent - sai), fonteValor, forte: true),
                        ]),
                      ),
                    ),
                  ),
                );
              }),
          ]),
        ]);
      }),
    );
    final filtros = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(children: [
        _navPeriodo(soMes: true),
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
          _seg<String>([('todos', 'Todos'), ('receber', 'Receitas'), ('pagar', 'Despesas')], _tipo, (v) => _tipo = v),
          _seg<String>([('todos', 'Todos'), ('pendentes', 'Pend.'), ('realizados', 'Real.')], _status == 'cancelados' ? 'todos' : _status, (v) => _status = v),
          _seg<bool>([(false, 'Fluxo'), (true, 'Saldo')], _calSaldo, (v) => _calSaldo = v),
        ]),
      ]),
    );
    final legenda = Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Wrap(spacing: 14, runSpacing: 4, children: [
        if (_calSaldo) ...[
          _leg(corEntrada, 'Entradas do dia'),
          _leg(vermelho, 'Saídas do dia'),
          _leg(const Color(0xFF1E8E3E), 'Saldo acumulado positivo'),
          _leg(vermelho, 'Saldo acumulado negativo'),
        ] else
          _leg(textoApp, 'Resultado do dia (vermelho se negativo)'),
        _leg(laranja, 'Tem pendência', bolinha: true),
      ]),
    );
    final listaW = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
        child: Row(children: [
          Expanded(
            child: Text(_calDia == null ? 'Lançamentos do mês (${doMes.length})' : 'Dia ${fmtData(_calDia!)}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
          if (_calDia != null) TextButton(onPressed: () => setState(() => _calDia = null), child: const Text('ver mês')),
        ]),
      ),
      _lista(listaDia, vazio: 'Nada neste dia.'),
    ]);
    final cal = Column(children: [filtros, grade, legenda, _tres(rec, desp, saldos[dias] ?? 0)]);
    return ListView(padding: const EdgeInsets.only(bottom: 100), children: [
      if (largo) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 3, child: cal), Expanded(flex: 2, child: listaW)]) else ...[cal, listaW],
    ]);
  }

  Widget _valorCel(String t, Color cor, double tam, {bool forte = false}) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(t, style: TextStyle(color: cor, fontSize: tam, fontWeight: forte ? FontWeight.w800 : FontWeight.w600, height: 1.15)),
      );

  Widget _leg(Color c, String t, {bool bolinha = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: bolinha ? BoxShape.circle : BoxShape.rectangle, borderRadius: bolinha ? null : BorderRadius.circular(2))),
        const SizedBox(width: 4),
        Text(t, style: TextStyle(fontSize: 12, color: textoSuave)),
      ]);

  Widget _lancamentos() {
    final lista = _noPeriodo();
    final vivos = lista.where((l) => !l.cancelado);
    final rec = _soma(vivos, true), desp = _soma(vivos, false);
    return ListView(padding: const EdgeInsets.only(bottom: 100), children: [
      _filtrosPeriodo(comCancelados: true),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: _seg<String>([('todos', 'Todas'), ('receber', 'Contas a receber'), ('pagar', 'Contas a pagar')], _tipo, (v) => _tipo = v),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          decoration: rotulo('Buscar').copyWith(prefixIcon: const Icon(Icons.search), isDense: true),
          onChanged: (v) => setState(() => _busca = v.trim()),
        ),
      ),
      _tres(rec, desp, r2(rec - desp)),
      _lista(lista),
    ]);
  }

  List<(DateTime, double, double, double)> _meses(DateTime inicio, int n, {bool soRealizados = false}) {
    final r = <(DateTime, double, double, double)>[];
    for (var i = 0; i < n; i++) {
      final m = DateTime(inicio.year, inicio.month + i);
      final f = proximoMes(m);
      final l = _vivos.where((x) => !x.dia.isBefore(m) && x.dia.isBefore(f) && (!soRealizados || x.pago));
      r.add((m, _soma(l, true), _soma(l, false), saldoEm(f.subtract(const Duration(days: 1)), soRealizados: soRealizados)));
    }
    return r;
  }

  Widget _graficos(bool largo) {
    final proj = _meses(inicioMes(_hoje), _projMeses);
    final hist = _meses(DateTime(_hoje.year, _hoje.month - 5), 6, soRealizados: true);
    final (a, b) = _faixa();
    final porCat = <String, double>{};
    final ehRec = _tipo == 'receber';
    for (final l in _vivos.where((l) => l.receita == ehRec && !l.dia.isBefore(a) && !l.dia.isAfter(b))) {
      porCat[l.categoria] = (porCat[l.categoria] ?? 0) + l.valor;
    }
    final ranking = porCat.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    final totCat = ranking.fold<double>(0, (s, e) => s + e.value);
    final cores = [azulMarinho, verdeOk, vermelho, laranja, const Color(0xFF8E5BD6), const Color(0xFF2F78D4), const Color(0xFF14B8A6), const Color(0xFFDB2777)];

    final projecao = _cartao(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Projeção do saldo', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          _seg<int>([(6, '6m'), (12, '12m'), (24, '24m')], _projMeses, (v) => _projMeses = v),
        ]),
        const SizedBox(height: 4),
        Text('Saldo no fim de cada mês, contando o que está pendente.', style: TextStyle(color: textoSuave, fontSize: 12)),
        const SizedBox(height: 10),
        SizedBox(height: 210, child: _GraficoBarrasLinha(dados: proj, corLinha: azulMarinho)),
      ]),
    );
    final historico = _cartao(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Receitas x despesas (últimos 6 meses, realizados)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 10),
        SizedBox(height: 210, child: _GraficoBarrasLinha(dados: hist, corLinha: azulMarinho)),
      ]),
    );
    final categorias = _cartao(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Por categoria', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          _seg<String>([('pagar', 'Despesas'), ('receber', 'Receitas')], ehRec ? 'receber' : 'pagar', (v) => _tipo = v),
        ]),
        _navPeriodo(),
        if (ranking.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('Sem dados no período.', style: TextStyle(color: textoSuave))),
        for (var i = 0; i < ranking.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: cores[i % cores.length], shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Expanded(child: Text(ranking[i].key)),
                Text('${(ranking[i].value / totCat * 100).toStringAsFixed(1)}%  ', style: TextStyle(color: textoSuave, fontSize: 12)),
                Text(brl(ranking[i].value), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 3),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: ranking[i].value / totCat, minHeight: 7, backgroundColor: superficie2, color: cores[i % cores.length]),
              ),
            ]),
          ),
      ]),
    );
    return ListView(padding: const EdgeInsets.only(bottom: 100), children: [
      if (largo)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(children: [projecao, historico])),
          Expanded(child: categorias),
        ])
      else ...[projecao, historico, categorias],
    ]);
  }

  Widget _relatorios() {
    final (a, b) = _faixa();
    final lista = _noPeriodo(ignorarTipo: true);
    final vivos = lista.where((l) => !l.cancelado).toList();
    // fluxo por mês do período
    final meses = <DateTime, (double, double)>{};
    for (final l in vivos) {
      final k = inicioMes(l.data);
      final v = meses[k] ?? (0.0, 0.0);
      meses[k] = l.receita ? (v.$1 + l.valor, v.$2) : (v.$1, v.$2 + l.valor);
    }
    final chaves = meses.keys.toList()..sort();
    final cats = <String, (double, double)>{};
    for (final l in vivos) {
      final v = cats[l.categoria] ?? (0.0, 0.0);
      cats[l.categoria] = l.receita ? (v.$1 + l.valor, v.$2) : (v.$1, v.$2 + l.valor);
    }
    String csvLanc() {
      final b = StringBuffer('Data;Tipo;Descrição;Categoria;Situação;Forma;Valor\n');
      for (final l in lista) {
        b.writeln([
          fmtData(l.data),
          l.receita ? 'Receita' : 'Despesa',
          l.descricao.replaceAll(';', ','),
          l.categoria,
          l.cancelado ? 'Cancelado' : (l.pago ? 'Realizado' : 'Pendente'),
          l.forma,
          l.valor.toStringAsFixed(2).replaceAll('.', ','),
        ].join(';'));
      }
      return b.toString();
    }

    String csvCat() {
      final b = StringBuffer('Categoria;Receitas;Despesas\n');
      for (final e in cats.entries) {
        b.writeln('${e.key};${e.value.$1.toStringAsFixed(2).replaceAll('.', ',')};${e.value.$2.toStringAsFixed(2).replaceAll('.', ',')}');
      }
      return b.toString();
    }

    var acum = saldoEm(a.subtract(const Duration(days: 1)));
    return ListView(padding: const EdgeInsets.only(bottom: 100), children: [
      _filtrosPeriodo(comStatus: false),
      _cartao(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Fluxo de caixa', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text('${fmtData(a)} a ${fmtData(b)}', style: TextStyle(color: textoSuave, fontSize: 12)),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              columns: const [
                DataColumn(label: Text('Mês')),
                DataColumn(label: Text('Receitas'), numeric: true),
                DataColumn(label: Text('Despesas'), numeric: true),
                DataColumn(label: Text('Resultado'), numeric: true),
                DataColumn(label: Text('Saldo acumulado'), numeric: true),
              ],
              rows: [
                for (final k in chaves)
                  () {
                    final (r, d) = meses[k]!;
                    acum += r - d;
                    return DataRow(cells: [
                      DataCell(Text(fmtMes(k))),
                      DataCell(Text(brl(r), style: const TextStyle(color: corEntrada))),
                      DataCell(Text(brl(d), style: const TextStyle(color: corSaida))),
                      DataCell(Text(brl(r - d), style: TextStyle(fontWeight: FontWeight.w800, color: corSaldo(r - d)))),
                      DataCell(Text(brl(acum), style: TextStyle(fontWeight: FontWeight.w900, color: corSaldo(acum)))),
                    ]);
                  }(),
              ],
            ),
          ),
        ]),
      ),
      _cartao(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Por categoria', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              columns: const [DataColumn(label: Text('Categoria')), DataColumn(label: Text('Receitas'), numeric: true), DataColumn(label: Text('Despesas'), numeric: true)],
              rows: [
                for (final e in (cats.entries.toList()..sort((x, y) => (y.value.$1 + y.value.$2).compareTo(x.value.$1 + x.value.$2))))
                  DataRow(cells: [DataCell(Text(e.key)), DataCell(Text(brl(e.value.$1))), DataCell(Text(brl(e.value.$2)))]),
              ],
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            onPressed: () => SharePlus.instance.share(ShareParams(text: csvLanc(), subject: 'Lançamentos ${widget.espaco.titulo}')),
            icon: const Icon(Icons.table_view),
            label: const Text('Exportar lançamentos (CSV)'),
          ),
          OutlinedButton.icon(
            onPressed: () => SharePlus.instance.share(ShareParams(text: csvCat(), subject: 'Categorias ${widget.espaco.titulo}')),
            icon: const Icon(Icons.pie_chart_outline),
            label: const Text('Exportar por categoria (CSV)'),
          ),
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final largo = MediaQuery.sizeOf(context).width >= 900;
    Widget corpo;
    if (_erro != null) {
      corpo = ErroTela(_erro);
    } else if (!_carregou) {
      corpo = const Center(child: CircularProgressIndicator());
    } else {
      corpo = TabBarView(controller: _tabs, children: [_inicio(largo), _calendario(largo), _lancamentos(), _graficos(largo), _relatorios()]);
    }
    return Scaffold(
      backgroundColor: superficie2,
      floatingActionButton: widget.espaco.podeEditar
          ? FloatingActionButton.extended(
              heroTag: 'novoLancHankx',
              onPressed: () => _novo(),
              icon: const Icon(Icons.add),
              label: const Text('Lançamento'),
            )
          : null,
      body: Column(children: [
        Material(
          color: superficie,
          child: Row(children: [
            Expanded(
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: const [
                  Tab(icon: Icon(Icons.dashboard_outlined, size: 20), text: 'Início'),
                  Tab(icon: Icon(Icons.calendar_month, size: 20), text: 'Calendário'),
                  Tab(icon: Icon(Icons.receipt_long, size: 20), text: 'Lançamentos'),
                  Tab(icon: Icon(Icons.show_chart, size: 20), text: 'Gráficos'),
                  Tab(icon: Icon(Icons.description_outlined, size: 20), text: 'Relatórios'),
                ],
              ),
            ),
            if (widget.espaco.podeEditar)
              IconButton(
                tooltip: 'Categorias e saldo',
                icon: const Icon(Icons.tune),
                onPressed: () => _ajustes(),
              ),
          ]),
        ),
        Expanded(child: corpo),
      ]),
    );
  }

  Future<void> _ajustes() async {
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: const Text('Informar saldo atual'),
            subtitle: Text('Hoje: ${brl(saldoEm(_hoje))}'),
            onTap: () {
              Navigator.pop(c);
              _informarSaldo();
            },
          ),
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Categorias de receitas'),
            onTap: () {
              Navigator.pop(c);
              _editarCategorias(true);
            },
          ),
          ListTile(
            leading: const Icon(Icons.category),
            title: const Text('Categorias de despesas'),
            onTap: () {
              Navigator.pop(c);
              _editarCategorias(false);
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _editarCategorias(bool receita) async {
    final campo = receita ? 'categoriasReceber' : 'categoriasPagar';
    final lista = categoriasDe(_cfg, widget.espaco, receita).toList();
    final nova = TextEditingController();
    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(receita ? 'Categorias de receitas' : 'Categorias de despesas'),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final x in lista)
                    ListTile(
                      dense: true,
                      title: Text(x),
                      trailing: IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setS(() => lista.remove(x))),
                    ),
                ]),
              ),
              Row(children: [
                Expanded(child: TextField(controller: nova, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Nova categoria'))),
                IconButton(
                  icon: const Icon(Icons.add_circle, color: verdeOk),
                  onPressed: () => setS(() {
                    if (nova.text.trim().isNotEmpty && !lista.contains(nova.text.trim())) lista.add(nova.text.trim());
                    nova.clear();
                  }),
                ),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Voltar')),
            FilledButton(
              onPressed: () async {
                await widget.espaco.config.set({campo: lista}, SetOptions(merge: true));
                if (c.mounted) Navigator.pop(c);
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
  }
}

List<String> categoriasDe(Map<String, dynamic> cfg, FinanceiroEspaco e, bool receita) {
  final l = (cfg[receita ? 'categoriasReceber' : 'categoriasPagar'] as List?)?.map((x) => str(x)).where((x) => x.isNotEmpty).toList();
  return (l == null || l.isEmpty) ? (receita ? e.categoriasReceber : e.categoriasPagar) : l;
}

/// Barras de receitas (verde) e despesas (vermelho) por mês, com a linha do saldo no fim do mês.
class _GraficoBarrasLinha extends StatelessWidget {
  final List<(DateTime, double, double, double)> dados;
  final Color corLinha;
  const _GraficoBarrasLinha({required this.dados, required this.corLinha});
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _PintorBL(dados, corLinha, textoSuave, linhaCor), size: Size.infinite);
}

class _PintorBL extends CustomPainter {
  final List<(DateTime, double, double, double)> d;
  final Color linha, texto, grade;
  _PintorBL(this.d, this.linha, this.texto, this.grade);

  @override
  void paint(Canvas c, Size s) {
    if (d.isEmpty) return;
    const base = 22.0, esq = 44.0;
    final h = s.height - base - 6;
    final w = s.width - esq;
    var maxV = 1.0, minV = 0.0;
    for (final (_, r, p, sal) in d) {
      maxV = math.max(maxV, math.max(r, math.max(p, sal)));
      minV = math.min(minV, sal);
    }
    final faixa = maxV - minV;
    double y(double v) => 6 + h - (v - minV) / faixa * h;
    final pg = Paint()..color = grade;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i <= 4; i++) {
      final v = minV + faixa * i / 4;
      c.drawLine(Offset(esq, y(v)), Offset(s.width, y(v)), pg);
      tp.text = TextSpan(text: _k(v), style: TextStyle(color: texto, fontSize: 10));
      tp.layout();
      tp.paint(c, Offset(esq - tp.width - 4, y(v) - 6));
    }
    final passo = w / d.length;
    final bw = math.min(16.0, passo / 3);
    final pts = <Offset>[];
    for (var i = 0; i < d.length; i++) {
      final (m, r, p, sal) = d[i];
      final x = esq + passo * i + passo / 2;
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x - bw - 1, y(r), x - 1, y(0)), const Radius.circular(3)), Paint()..color = corEntrada);
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x + 1, y(p), x + bw + 1, y(0)), const Radius.circular(3)), Paint()..color = vermelho);
      pts.add(Offset(x, y(sal)));
      tp.text = TextSpan(text: DateFormatMes.curto(m), style: TextStyle(color: texto, fontSize: 10));
      tp.layout();
      tp.paint(c, Offset(x - tp.width / 2, s.height - base + 6));
    }
    final pl = Paint()
      ..color = linha
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    c.drawPath(path, pl);
    for (final p in pts) {
      c.drawCircle(p, 3.5, Paint()..color = linha);
    }
  }

  static String _k(double v) => v.abs() >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : v.round().toString();

  @override
  bool shouldRepaint(covariant _PintorBL o) => o.d != d;
}

class DateFormatMes {
  static const _m = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'];
  static String curto(DateTime d) => '${_m[d.month - 1]}/${(d.year % 100).toString().padLeft(2, '0')}';
}


/// Confirmar recebimento/pagamento (data e forma).
Future<void> baixarLancamento(BuildContext context, Doc d) async {
  final receber = d.data()['tipo'] == 'receber';
  DateTime data = inicioDia(DateTime.now());
  String forma = formasPagamento.contains(str(d.data()['formaPagamento'])) ? str(d.data()['formaPagamento']) : 'Pix';
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(receber ? 'Confirmar recebimento' : 'Confirmar pagamento'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          CampoData(rotulo: 'Data', data: data, onChanged: (v) => setS(() => data = v)),
          espaco,
          DropdownButtonFormField<String>(
            initialValue: forma,
            decoration: rotulo('Forma'),
            items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
            onChanged: (v) => forma = v ?? forma,
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirmar')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  final agora = DateTime.now();
  final quando = Timestamp.fromDate(DateTime(data.year, data.month, data.day, agora.hour, agora.minute));
  await d.reference.update({'status': 'pago', 'dataPagamento': quando, 'formaPagamento': forma});
  // Aluguel de cadeira: o barbeiro acompanha o pagamento pelo próprio pedido (sem ver o financeiro da barbearia).
  if (d.data()['origem'] == 'aluguel' && str(d.data()['refId']).isNotEmpty) {
    await db.collection('alugueis').doc(str(d.data()['refId'])).update({'pagamentoStatus': 'pago', 'pagoEm': quando}).catchError((_) {});
  }
  // Fechamento de comissões pago: marca as comissões como pagas (o barbeiro vê no financeiro dele).
  if (d.data()['origem'] == 'fechamento' && str(d.data()['refId']).isNotEmpty) {
    await marcarComissoesPagas(d.reference.parent.parent!, str(d.data()['refId']), quando);
  }
  // Comissão de serviço de pacote: quitação da obrigação marca a comissão como paga (histórico mantido).
  if (d.data()['origem'] == 'comissao_pacote' && str(d.data()['refId']).isNotEmpty) {
    await d.reference.parent.parent!.collection('comissoes').doc(str(d.data()['refId'])).update({'pagaEm': quando}).catchError((_) {});
  }
}

Future<void> marcarComissoesPagas(DocumentReference<Map<String, dynamic>> barbearia, String fechamentoId, Timestamp? quando) async {
  final q = await barbearia.collection('comissoes').where('fechamentoId', isEqualTo: fechamentoId).get();
  final b = db.batch();
  // só muda quem precisa: pagar o que está em aberto, ou desfazer o que está pago (nunca paga duas vezes)
  for (final c in q.docs) {
    if ((quando == null) == (c.data()['pagaEm'] == null)) continue;
    b.update(c.reference, {'pagaEm': quando});
  }
  b.update(barbearia.collection('fechamentos').doc(fechamentoId), {'pagoEm': quando});
  await b.commit();
}

const _repeticoes = {'nao': 'Não repete', 'diaria': 'Diária', 'semanal': 'Semanal', 'quinzenal': 'Quinzenal', 'mensal': 'Mensal', 'anual': 'Anual'};

DateTime _proxData(DateTime d, String rep, int k) => switch (rep) {
      'diaria' => d.add(Duration(days: k)),
      'semanal' => d.add(Duration(days: 7 * k)),
      'quinzenal' => d.add(Duration(days: 14 * k)),
      'anual' => DateTime(d.year + k, d.month, math.min(d.day, DateUtils.getDaysInMonth(d.year + k, d.month))),
      'mensal' => DateTime(d.year, d.month + k, math.min(d.day, DateUtils.getDaysInMonth(d.year, d.month + k))),
      _ => d,
    };

/// Novo lançamento (receita ou despesa) com repetição/parcelas, ou edição ("só nesta" / "nesta e nas próximas").
Future<void> editarLancamentoHankx(BuildContext context, FinanceiroEspaco e, {Doc? doc, bool receita = true}) async {
  final m = doc?.data() ?? {};
  if (doc != null) receita = m['tipo'] == 'receber';
  final cfg = (await e.config.get()).data() ?? {};
  if (!context.mounted) return;
  var cats = categoriasDe(cfg, e, receita);
  final desc = TextEditingController(text: str(m['descricao']));
  final valor = TextEditingController(text: m['valor'] == null ? '' : toDouble(m['valor']).toStringAsFixed(2).replaceAll('.', ','));
  final pessoa = TextEditingController(text: str(m[receita ? 'cliente' : 'fornecedor']));
  final nota = TextEditingController(text: str(m['nota']));
  final vezes = TextEditingController(text: '2');
  String cat = cats.contains(str(m['categoria'])) ? str(m['categoria']) : cats.first;
  DateTime venc = toDate(m['vencimento']) ?? inicioDia(DateTime.now());
  bool jaPago = m['status'] == 'pago';
  String forma = formasPagamento.contains(str(m['formaPagamento'])) ? str(m['formaPagamento']) : 'Pix';
  String rep = 'nao';
  bool parcelas = false;
  final serie = str(m['serieId']);

  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(doc == null ? 'Novo lançamento' : 'Editar lançamento'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (doc == null)
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('Receita'), icon: Icon(Icons.arrow_downward, color: corEntrada)),
                    ButtonSegment(value: false, label: Text('Despesa'), icon: Icon(Icons.arrow_upward, color: vermelho)),
                  ],
                  selected: {receita},
                  onSelectionChanged: (v) => setS(() {
                    receita = v.first;
                    cats = categoriasDe(cfg, e, receita);
                    cat = cats.first;
                  }),
                ),
              espaco,
              TextField(controller: desc, textCapitalization: TextCapitalization.sentences, decoration: rotulo('Descrição')),
              espaco,
              TextField(controller: valor, keyboardType: tecladoValor, decoration: rotulo(parcelas ? 'Valor total (será dividido)' : 'Valor', prefixo: r'R$ ')),
              espaco,
              DropdownButtonFormField<String>(
                key: ValueKey('cat_$receita'),
                initialValue: cat,
                isExpanded: true,
                decoration: rotulo('Categoria'),
                items: [for (final x in cats) DropdownMenuItem(value: x, child: Text(x))],
                onChanged: (v) => cat = v ?? cat,
              ),
              espaco,
              TextField(controller: pessoa, decoration: rotulo(receita ? 'Cliente / pagador (opcional)' : 'Fornecedor (opcional)')),
              espaco,
              CampoData(rotulo: 'Vencimento', data: venc, onChanged: (v) => setS(() => venc = v)),
              if (doc == null) ...[
                espaco,
                DropdownButtonFormField<String>(
                  initialValue: rep,
                  decoration: rotulo('Repetição'),
                  items: [for (final r in _repeticoes.entries) DropdownMenuItem(value: r.key, child: Text(r.value))],
                  onChanged: (v) => setS(() => rep = v ?? rep),
                ),
                if (rep != 'nao') ...[
                  espaco,
                  Row(children: [
                    Expanded(child: TextField(controller: vezes, keyboardType: TextInputType.number, decoration: rotulo('Quantas vezes?'))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Parcelar o valor'),
                        value: parcelas,
                        onChanged: (v) => setS(() => parcelas = v ?? false),
                      ),
                    ),
                  ]),
                ],
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(receita ? 'Já recebido' : 'Já pago'),
                value: jaPago,
                onChanged: (v) => setS(() => jaPago = v),
              ),
              if (jaPago)
                DropdownButtonFormField<String>(
                  initialValue: forma,
                  decoration: rotulo('Forma'),
                  items: [for (final f in formasPagamento) DropdownMenuItem(value: f, child: Text(f))],
                  onChanged: (v) => forma = v ?? forma,
                ),
              espaco,
              TextField(controller: nota, decoration: rotulo('Nota (opcional)')),
            ]),
          ),
        ),
        actions: [
          if (doc != null && str(m['origem']) == 'manual')
            TextButton(
              onPressed: () async {
                if (await confirmar(c, 'Excluir este lançamento? Ele some do histórico. Para manter o registro, use "Cancelar lançamento".', ok: 'Excluir')) {
                  await doc.reference.delete();
                  if (c.mounted) Navigator.pop(c, false);
                }
              },
              child: const Text('Excluir', style: TextStyle(color: vermelho)),
            ),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
        ],
      ),
    ),
  );
  if (ok != true || desc.text.trim().isEmpty || parseNum(valor.text) <= 0) return;
  Map<String, dynamic> dados(DateTime v, double val, bool pago) => {
        'tipo': receita ? 'receber' : 'pagar',
        'descricao': desc.text.trim(),
        'valor': r2(val),
        'categoria': cat,
        (receita ? 'cliente' : 'fornecedor'): pessoa.text.trim(),
        'vencimento': Timestamp.fromDate(v),
        'status': pago ? 'pago' : 'aberto',
        'dataPagamento': pago ? (m['dataPagamento'] ?? Timestamp.fromDate(v)) : null,
        'formaPagamento': pago ? forma : null,
        'nota': nota.text.trim(),
      };
  if (doc != null) {
    var todas = false;
    if (serie.isNotEmpty && context.mounted) {
      todas = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Lançamento repetido'),
              content: const Text('Aplicar a alteração só neste lançamento ou neste e nos próximos da série?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Só nesta')),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Nesta e nas próximas')),
              ],
            ),
          ) ??
          false;
    }
    if (!todas) {
      await doc.reference.update(dados(venc, parseNum(valor.text), jaPago));
      return;
    }
    final prox = (await e.lancamentos.where('serieId', isEqualTo: serie).get()).docs.where((x) => toInt(x.data()['serieN']) >= toInt(m['serieN']));
    final b = db.batch();
    for (final x in prox) {
      final dif = toInt(x.data()['serieN']) - toInt(m['serieN']);
      final v = _proxData(venc, str(m['repeticao']), dif);
      final up = dados(v, parseNum(valor.text), x.id == doc.id ? jaPago : x.data()['status'] == 'pago');
      up['descricao'] = '${desc.text.trim()} (${x.data()['serieN']}/${x.data()['serieTotal']})';
      if (x.id != doc.id && x.data()['status'] == 'pago') {
        up['dataPagamento'] = x.data()['dataPagamento'];
        up['formaPagamento'] = x.data()['formaPagamento'];
      }
      b.update(x.reference, up);
    }
    await b.commit();
    return;
  }
  final n = rep == 'nao' ? 1 : (int.tryParse(vezes.text.trim()) ?? 1).clamp(1, 120).toInt();
  final total = parseNum(valor.text);
  final parcela = parcelas && n > 1 ? r2(total / n) : total;
  final serieId = n > 1 ? e.lancamentos.doc().id : null;
  final b = db.batch();
  for (var i = 0; i < n; i++) {
    final v = _proxData(venc, rep, i);
    var val = parcela;
    if (parcelas && n > 1 && i == n - 1) val = r2(total - parcela * (n - 1)); // centavos na última
    final x = dados(v, val, i == 0 && jaPago);
    if (n > 1) {
      x['descricao'] = '${desc.text.trim()} (${i + 1}/$n)';
      x['serieId'] = serieId;
      x['serieN'] = i + 1;
      x['serieTotal'] = n;
      x['repeticao'] = rep;
    }
    x['origem'] = 'manual';
    x['criadoPor'] = str(auth.currentUser?.email);
    x['criadoEm'] = FieldValue.serverTimestamp();
    b.set(e.lancamentos.doc(), x);
  }
  await b.commit();
}
