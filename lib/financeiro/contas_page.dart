import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/util.dart';
import 'financeiro_hankx.dart';
import 'grafico_fluxo.dart';

/// Contas a pagar ou Contas a receber: resumo no topo, filtros por mês e situação, lista agrupada por vencimento
/// com baixa rápida e, nas contas a pagar, as comissões separadas em serviços avulsos e pacotes.
class ContasPage extends StatefulWidget {
  final FinanceiroEspaco espaco;
  final bool receber;
  const ContasPage({super.key, required this.espaco, required this.receber});
  @override
  State<ContasPage> createState() => _ContasPageState();
}

class _ContasPageState extends State<ContasPage> {
  final _hoje = inicioDia(DateTime.now());
  DateTime _mes = inicioMes(DateTime.now());
  String _sit = 'aberto'; // aberto | vencidas | pagas | todas
  String _busca = '';
  StreamSubscription? _s1, _s2, _s3;
  List<Lanc> _docs = [];
  List<Lanc> _extras = [];
  final Map<String, (double, double)> _fech = {}; // fechamento → (avulso, pacote)
  bool _carregou = false;
  Object? _erro;

  bool get _rec => widget.receber;
  String get _verboFeito => _rec ? 'Recebida' : 'Paga';

  @override
  void initState() {
    super.initState();
    final tipo = _rec ? 'receber' : 'pagar';
    _s1 = widget.espaco.lancamentos.where('tipo', isEqualTo: tipo).snapshots().listen((q) {
      if (!mounted) return;
      setState(() {
        _docs = [for (final d in q.docs) Lanc.de(d.data(), doc: d)];
        _carregou = true;
      });
    }, onError: (e) {
      if (mounted) setState(() => _erro = e);
    });
    _s2 = widget.espaco.extras?.listen((l) {
      if (!mounted) return;
      setState(() => _extras = [for (final m in l) Lanc.de(m, id: str(m['id']))].where((x) => x.receita == _rec).toList());
    }, onError: (_) {});
    final dono = widget.espaco.lancamentos.parent;
    if (!_rec && dono != null) {
      _s3 = dono.collection('fechamentos').snapshots().listen((q) {
        if (!mounted) return;
        setState(() {
          for (final d in q.docs) {
            _fech[d.id] = (toDouble(d.data()['valorAvulso']), toDouble(d.data()['valorPacote']));
          }
        });
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    _s1?.cancel();
    _s2?.cancel();
    _s3?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------ regras

  /// Comissão dividida em (serviços avulsos, pacotes); null quando não é comissão.
  (double, double)? _comissao(Lanc l) {
    final origem = str(l.m['origem']);
    if (origem == 'comissao_pacote' || origem == 'comissao_pacote_estorno') return (0, l.valor);
    if (origem == 'fechamento') {
      if (l.m['valorAvulso'] != null || l.m['valorPacote'] != null) return (toDouble(l.m['valorAvulso']), toDouble(l.m['valorPacote']));
      final f = _fech[str(l.m['refId'])];
      if (f != null && (f.$1 + f.$2) > 0) return f;
      return (l.valor, 0);
    }
    if (l.categoria.toLowerCase().startsWith('comiss')) return (l.valor, 0);
    return null;
  }

  bool _podeBaixar(Lanc l) {
    if (l.somenteLeitura || !widget.espaco.podeEditar || l.pago || l.cancelado) return false;
    final origem = str(l.m['origem']);
    const automaticos = ['comanda', 'estorno', 'venda', 'aluguel', 'taxa_aluguel', 'fechamento', 'comissao_pacote', 'comissao_pacote_estorno'];
    const baixaveis = ['aluguel', 'taxa_aluguel', 'fechamento', 'comissao_pacote', 'comissao_pacote_estorno'];
    return !automaticos.contains(origem) || baixaveis.contains(origem);
  }

  bool _noMes(DateTime d) => d.year == _mes.year && d.month == _mes.month;

  List<Lanc> _filtrados() {
    final q = _busca.toLowerCase();
    final todos = [..._docs, ..._extras];
    final l = todos.where((x) {
      final ok = switch (_sit) {
        'aberto' => !x.pago && !x.cancelado && _noMes(x.venc),
        'vencidas' => !x.pago && !x.cancelado && x.venc.isBefore(_hoje),
        'pagas' => x.pago && !x.cancelado && _noMes(x.data),
        _ => _noMes(x.pago ? x.data : x.venc),
      };
      if (!ok) return false;
      if (q.isEmpty) return true;
      return '${x.descricao} ${x.categoria} ${x.m['fornecedor'] ?? ''} ${x.m['cliente'] ?? ''}'.toLowerCase().contains(q);
    }).toList();
    l.sort((a, b) => _sit == 'pagas' ? b.data.compareTo(a.data) : a.venc.compareTo(b.venc));
    return l;
  }

  // ------------------------------------------------------------ peças

  Widget _kpi(String titulo, double valor, String sub, Color cor, IconData ic, {VoidCallback? onTap, bool ativo = false}) => Material(
        color: ativo ? cor.withAlpha(22) : superficie,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: ativo ? cor : linhaCor, width: ativo ? 1.6 : 1)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: cor.withAlpha(30), borderRadius: BorderRadius.circular(9)),
                  child: Icon(ic, size: 17, color: cor),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontWeight: FontWeight.w700, fontSize: 12.5))),
              ]),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(brl(valor), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: cor)),
              ),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 11.5)),
            ]),
          ),
        ),
      );

  Widget _caixa({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(16)}) => Container(
        padding: padding,
        decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(18), border: Border.all(color: linhaCor)),
        child: child,
      );

  (String, Color) _situacao(Lanc l) {
    if (l.cancelado) return ('Cancelada', textoSuave);
    if (l.pago) return ('$_verboFeito ${fmtDataCurta(l.data)}', verdeOk);
    final dias = inicioDia(l.venc).difference(_hoje).inDays;
    if (dias < 0) return ('Vencida há ${-dias} dia${dias == -1 ? '' : 's'}', vermelho);
    if (dias == 0) return ('Vence hoje', laranja);
    if (dias <= 7) return ('Vence em $dias dia${dias == 1 ? '' : 's'}', laranja);
    return ('Em aberto', textoSuave);
  }

  Widget _linha(Lanc l) {
    final (txtSit, corSit) = _situacao(l);
    final com = _comissao(l);
    final pessoa = str(l.m[_rec ? 'cliente' : 'fornecedor']);
    final corValor = l.cancelado ? textoSuave : (_rec ? corEntrada : corSaida);
    return InkWell(
      onTap: () => abrirLancamento(context, widget.espaco, l),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(children: [
          Container(
            width: 46,
            height: 50,
            decoration: BoxDecoration(color: corSit.withAlpha(26), borderRadius: BorderRadius.circular(12)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${l.venc.day}', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: corSit == textoSuave ? textoApp : corSit)),
              Text(const ['JAN', 'FEV', 'MAR', 'ABR', 'MAI', 'JUN', 'JUL', 'AGO', 'SET', 'OUT', 'NOV', 'DEZ'][l.venc.month - 1],
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: textoSuave)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.descricao.isEmpty ? l.categoria : l.descricao,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800, decoration: l.cancelado ? TextDecoration.lineThrough : null)),
              const SizedBox(height: 2),
              Text([l.categoria, if (pessoa.isNotEmpty) pessoa, if (l.somenteLeitura) str(l.m['origemCurta'])].where((x) => x.isNotEmpty).join(' • '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
              if (com != null && (com.$1 > 0 || com.$2 > 0)) ...[
                const SizedBox(height: 5),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  if (com.$1 != 0) _etiqueta('Serviços ${brl(com.$1)}', azulMarinho),
                  if (com.$2 != 0) _etiqueta('Pacotes ${brl(com.$2)}', corPacote),
                ]),
              ],
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(brl(l.valor),
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: corValor, decoration: l.cancelado ? TextDecoration.lineThrough : null)),
            const SizedBox(height: 4),
            _etiqueta(txtSit, corSit),
          ]),
          SizedBox(
            width: 44,
            child: _podeBaixar(l)
                ? IconButton(
                    tooltip: _rec ? 'Receber' : 'Pagar',
                    icon: Icon(Icons.check_circle_outline, color: verdeOk),
                    onPressed: () => baixarLancamento(context, l.doc!),
                  )
                : null,
          ),
        ]),
      ),
    );
  }

  Widget _etiqueta(String t, Color cor) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: cor.withAlpha(24), borderRadius: BorderRadius.circular(20)),
        child: Text(t, style: TextStyle(color: cor == textoSuave ? textoApp : cor, fontSize: 11, fontWeight: FontWeight.w800)),
      );

  Widget _lista(List<Lanc> l) {
    if (l.isEmpty) {
      return _caixa(
        child: Column(children: [
          Icon(_rec ? Icons.savings_outlined : Icons.receipt_long_outlined, size: 44, color: textoSuave),
          const SizedBox(height: 8),
          Text(
            switch (_sit) {
              'aberto' => 'Nenhuma conta em aberto em ${fmtMes(_mes).toLowerCase()}.',
              'vencidas' => 'Nenhuma conta vencida. Tudo em dia!',
              'pagas' => 'Nenhuma conta ${_rec ? 'recebida' : 'paga'} em ${fmtMes(_mes).toLowerCase()}.',
              _ => 'Nenhuma conta em ${fmtMes(_mes).toLowerCase()}.',
            },
            textAlign: TextAlign.center,
            style: TextStyle(color: textoSuave),
          ),
        ]),
      );
    }
    final grupos = <DateTime, List<Lanc>>{};
    for (final x in l) {
      grupos.putIfAbsent(inicioDia(_sit == 'pagas' ? x.data : x.venc), () => []).add(x);
    }
    return _caixa(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final e in grupos.entries) ...[
          Container(
            color: superficie2,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Row(children: [
              Expanded(
                child: Text(
                  '${fmtDiaSemana(e.key)}, ${fmtData(e.key)}${e.key == _hoje ? ' • hoje' : ''}',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: textoSuave),
                ),
              ),
              Text(brl(e.value.where((x) => !x.cancelado).fold<double>(0, (a, x) => a + x.valor)),
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: textoSuave)),
            ]),
          ),
          for (var i = 0; i < e.value.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 72, color: linhaCor),
            _linha(e.value[i]),
          ],
        ],
      ]),
    );
  }

  Widget _cartaoComissoes(List<Lanc> vivos) {
    var avulso = 0.0, pacote = 0.0, pagas = 0.0, abertas = 0.0;
    for (final l in vivos.where((l) => _noMes(l.pago ? l.data : l.venc))) {
      final c = _comissao(l);
      if (c == null) continue;
      avulso += c.$1;
      pacote += c.$2;
      if (l.pago) {
        pagas += l.valor;
      } else {
        abertas += l.valor;
      }
    }
    return _caixa(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.content_cut, color: azulMarinho, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('Comissões do mês', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5))),
          Text(brl(avulso + pacote), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5)),
        ]),
        const SizedBox(height: 4),
        Text('Separadas entre serviços avulsos e serviços de pacote.', style: TextStyle(color: textoSuave, fontSize: 12)),
        const SizedBox(height: 12),
        BarraDividida(partes: [('Serviços avulsos', avulso, azulMarinho), ('Pacotes', pacote, corPacote)]),
        const SizedBox(height: 12),
        Divider(height: 1, color: linhaCor),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _miniValor('Pagas', pagas, verdeOk)),
          Expanded(child: _miniValor('A pagar', abertas, laranja)),
        ]),
      ]),
    );
  }

  Widget _miniValor(String t, double v, Color cor) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t, style: TextStyle(color: textoSuave, fontSize: 12)),
        Text(brl(v), style: TextStyle(color: cor, fontWeight: FontWeight.w900, fontSize: 15)),
      ]);

  Widget _cartaoCategorias(List<Lanc> vivos) {
    final porCat = <String, double>{};
    for (final l in vivos.where((l) => _noMes(l.pago ? l.data : l.venc))) {
      porCat[l.categoria] = (porCat[l.categoria] ?? 0) + l.valor;
    }
    final r = porCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final tot = r.fold<double>(0, (a, e) => a + e.value);
    final cores = [azulMarinho, corPacote, laranja, verdeOk, const Color(0xFF2F78D4), const Color(0xFFDB2777), const Color(0xFF8B5E3C), textoSuave];
    return _caixa(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Por categoria em ${fmtMes(_mes).toLowerCase()}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5)),
        const SizedBox(height: 10),
        if (r.isEmpty) Text('Sem contas neste mês.', style: TextStyle(color: textoSuave)),
        for (var i = 0; i < math.min(r.length, 8); i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(r[i].key, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                Text(brl(r[i].value), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                SizedBox(
                  width: 44,
                  child: Text('${(r[i].value / tot * 100).round()}%', textAlign: TextAlign.end, style: TextStyle(color: textoSuave, fontSize: 12)),
                ),
              ]),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: r[i].value / tot, minHeight: 8, backgroundColor: superficie2, color: cores[i % cores.length]),
              ),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_erro != null) return Center(child: Text('Não foi possível carregar: $_erro'));
    if (!_carregou) return const Center(child: CircularProgressIndicator());
    final vivos = [..._docs, ..._extras].where((l) => !l.cancelado).toList();
    final abertas = vivos.where((l) => !l.pago).toList();
    final vencidas = abertas.where((l) => l.venc.isBefore(_hoje)).toList();
    final semana = abertas.where((l) => !l.venc.isBefore(_hoje) && !l.venc.isAfter(_hoje.add(const Duration(days: 7)))).toList();
    final feitasMes = vivos.where((l) => l.pago && _noMes(l.data)).toList();
    double soma(List<Lanc> l) => l.fold<double>(0, (a, x) => a + x.valor);
    final abertasMes = abertas.where((l) => _noMes(l.venc)).toList();
    final lista = _filtrados();
    final corTipo = _rec ? corEntrada : corSaida;

    final kpis = [
      _kpi('Em aberto no mês', soma(abertasMes), '${abertasMes.length} conta(s)', corTipo, _rec ? Icons.call_received : Icons.call_made,
          onTap: () => setState(() => _sit = 'aberto'), ativo: _sit == 'aberto'),
      _kpi('Vencidas', soma(vencidas), vencidas.isEmpty ? 'tudo em dia' : '${vencidas.length} conta(s) atrasada(s)', vermelho, Icons.warning_amber_rounded,
          onTap: () => setState(() => _sit = 'vencidas'), ativo: _sit == 'vencidas'),
      _kpi('Próximos 7 dias', soma(semana), '${semana.length} vencimento(s)', laranja, Icons.event_outlined),
      _kpi(_rec ? 'Recebidas no mês' : 'Pagas no mês', soma(feitasMes), '${feitasMes.length} conta(s)', verdeOk, Icons.task_alt,
          onTap: () => setState(() => _sit = 'pagas'), ativo: _sit == 'pagas'),
    ];

    final barra = _caixa(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(tooltip: 'Mês anterior', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month - 1))),
          Expanded(
            child: TextButton(
              onPressed: () => setState(() => _mes = inicioMes(DateTime.now())),
              child: Text(fmtMes(_mes), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ),
          ),
          IconButton(tooltip: 'Próximo mês', icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => _mes = DateTime(_mes.year, _mes.month + 1))),
        ]),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: 'aberto', label: Text('Em aberto')),
              const ButtonSegment(value: 'vencidas', label: Text('Vencidas')),
              ButtonSegment(value: 'pagas', label: Text(_rec ? 'Recebidas' : 'Pagas')),
              const ButtonSegment(value: 'todas', label: Text('Todas')),
            ],
            selected: {_sit},
            onSelectionChanged: (s) => setState(() => _sit = s.first),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            hintText: _rec ? 'Buscar por descrição, cliente ou categoria' : 'Buscar por descrição, fornecedor ou categoria',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onChanged: (v) => setState(() => _busca = v.trim()),
        ),
        if (_sit == 'vencidas')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Mostrando todas as contas vencidas, de qualquer mês.', style: TextStyle(color: textoSuave, fontSize: 12)),
          ),
      ]),
    );

    final totalLista = lista.where((l) => !l.cancelado).fold<double>(0, (a, x) => a + x.valor);
    final cabLista = Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(children: [
        Expanded(
          child: Text('${lista.length} conta${lista.length == 1 ? '' : 's'}',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
        ),
        Text('Total ${brl(totalLista)}', style: TextStyle(fontWeight: FontWeight.w800, color: corTipo)),
      ]),
    );

    return Scaffold(
      backgroundColor: superficie2,
      floatingActionButton: widget.espaco.podeEditar
          ? FloatingActionButton.extended(
              heroTag: 'novaConta${_rec ? 'R' : 'P'}',
              onPressed: () => editarLancamentoHankx(context, widget.espaco, receita: _rec),
              icon: const Icon(Icons.add),
              label: Text(_rec ? 'Nova conta a receber' : 'Nova conta a pagar'),
            )
          : null,
      body: LayoutBuilder(builder: (context, cx) {
        final largo = cx.maxWidth >= 1000;
        final medio = cx.maxWidth >= 640;
        final grade = medio
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var i = 0; i < kpis.length; i++) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: kpis[i])],
              ])
            : Column(children: [
                Row(children: [Expanded(child: kpis[0]), const SizedBox(width: 10), Expanded(child: kpis[1])]),
                const SizedBox(height: 10),
                Row(children: [Expanded(child: kpis[2]), const SizedBox(width: 10), Expanded(child: kpis[3])]),
              ]);
        final lateral = [
          if (!_rec) ...[_cartaoComissoes(vivos), const SizedBox(height: 12)],
          _cartaoCategorias(vivos),
        ];
        return ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 100), children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1400),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                grade,
                const SizedBox(height: 12),
                if (largo)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [barra, cabLista, _lista(lista)])),
                    const SizedBox(width: 14),
                    SizedBox(width: 360, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lateral)),
                  ])
                else ...[
                  barra,
                  if (!_rec) ...[const SizedBox(height: 12), _cartaoComissoes(vivos)],
                  cabLista,
                  _lista(lista),
                  const SizedBox(height: 12),
                  _cartaoCategorias(vivos),
                ],
              ]),
            ),
          ),
        ]);
      }),
    );
  }
}

/// Cor usada para tudo que é de pacote (comissões de pacote, créditos).
const corPacote = Color(0xFF7C3AED);

/// Atalho usado pelas barbearias e pelo barbeiro para abrir as contas a pagar / a receber.
Future<void> abrirContas(BuildContext context, FinanceiroEspaco espaco, {required bool receber}) => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            backgroundColor: fundoApp,
            foregroundColor: textoApp,
            centerTitle: false,
            titleTextStyle: TextStyle(color: textoApp, fontSize: 18, fontWeight: FontWeight.w700),
            title: Text(receber ? 'Contas a receber' : 'Contas a pagar'),
          ),
          body: ContasPage(espaco: espaco, receber: receber),
        ),
      ),
    );
