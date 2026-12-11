import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/perfil.dart' show sairDaConta;
import '../core/planos.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Assinatura pelo Google Play: planos da barbearia (Basic, Standard, Premium) ou plano individual do barbeiro.
/// O app NUNCA libera nada sozinho: grava o comprovante em compras/ e o servidor confere no Google Play.
class AssinaturaProService {
  final bool barbeiro;
  AssinaturaProService({this.barbeiro = false});
  StreamSubscription<List<PurchaseDetails>>? _sub;
  void Function(String msg)? onMensagem;

  Set<String> get _produtos => barbeiro ? {produtoBarbeiroMensal, produtoBarbeiroAnual} : todosProdutosBarbearia;

  void iniciar() {
    if (kIsWeb) return; // no computador a assinatura é feita pelo app do celular
    final iap = InAppPurchase.instance;
    _sub = iap.purchaseStream.listen(_processar, onError: (e) => onMensagem?.call('Erro no pagamento: $e'));
    iap.isAvailable().then((ok) {
      if (ok) iap.restorePurchases();
    }).catchError((_) {});
  }

  void encerrar() => _sub?.cancel();

  Future<void> _processar(List<PurchaseDetails> compras) async {
    for (final p in compras) {
      if (!_produtos.contains(p.productID)) continue;
      if (p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) {
        try {
          final id = (p.purchaseID ?? '').isNotEmpty ? p.purchaseID! : p.verificationData.serverVerificationData.hashCode.toString();
          await db.collection('compras').doc(id.replaceAll('/', '_')).set({
            'tipo': barbeiro ? 'barbeiro' : 'barbearia',
            if (!barbeiro) 'barbeariaId': barbeariaId,
            'uid': auth.currentUser?.uid,
            'produto': p.productID,
            'compraId': p.purchaseID,
            'token': p.verificationData.serverVerificationData,
            'status': p.status.name,
            'em': FieldValue.serverTimestamp(),
          });
          if (p.status == PurchaseStatus.purchased) onMensagem?.call('Pagamento recebido! Confirmando com o Google Play — leva alguns segundos.');
        } catch (e) {
          if (!e.toString().contains('permission-denied')) onMensagem?.call('Pagamento aprovado, mas não consegui registrar: $e');
        }
      } else if (p.status == PurchaseStatus.error) {
        onMensagem?.call('Pagamento não concluído: ${p.error?.message ?? ''}');
      }
      if (p.pendingCompletePurchase) await InAppPurchase.instance.completePurchase(p);
    }
  }

  Future<String?> comprar(String produto) async {
    if (kIsWeb) return 'No computador não dá para assinar. Assine pelo app BarberBills no celular Android (mesma conta).';
    final iap = InAppPurchase.instance;
    if (!await iap.isAvailable()) return 'Pagamento pelo Google Play indisponível neste aparelho.';
    final resp = await iap.queryProductDetails({produto});
    if (resp.productDetails.isEmpty) {
      return 'Este plano ainda não está disponível no Google Play. Tente de novo mais tarde.';
    }
    final ok = await iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: resp.productDetails.first));
    return ok ? null : 'Não foi possível abrir o pagamento.';
  }
}

/// Planos da barbearia: Basic (1 barbeiro), Standard (até 3) e Premium (até 10), mensal ou anual.
class AssinaturaProPage extends StatefulWidget {
  final AssinaturaProService servico;
  final bool bloqueado;
  const AssinaturaProPage({super.key, required this.servico, this.bloqueado = false});
  @override
  State<AssinaturaProPage> createState() => _AssinaturaProPageState();
}

class _AssinaturaProPageState extends State<AssinaturaProPage> {
  bool _ocupado = false;
  bool _anual = false;
  String _plano = 'standard';
  bool _iniciou = false;

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final atual = planoAtual(cfg);
    if (!_iniciou) {
      _iniciou = true;
      if (atual != null) _plano = atual.id;
      _anual = cfg.assinaturaCiclo == 'anual' || cfg.assinaturaPlano == 'anual';
    }
    final ativa = atual != null;
    final escolhido = planoPorId(_plano)!;
    final produto = _anual ? escolhido.produtoAnual : escolhido.produtoMensal;
    final mesmo = ativa && atual.id == escolhido.id && (cfg.assinaturaCiclo == (_anual ? 'anual' : 'mensal'));
    final status = ativa
        ? 'Plano ${atual.nome} ativo até ${fmtData(cfg.assinaturaAte!)}'
        : cfg.emTeste
            ? 'Teste grátis: faltam ${cfg.diasRestantesTeste} dias'
            : 'Seu teste grátis terminou';
    final corpo = ListView(padding: EdgeInsets.zero, children: [
      Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: gradEscuro, begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(children: [
          const Text('Planos BarberBills', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(status, style: const TextStyle(color: Color(0xFFC6D3E4))),
          const SizedBox(height: 14),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(backgroundColor: Colors.white10, foregroundColor: Colors.white, selectedBackgroundColor: dourado, selectedForegroundColor: corSobreAcao),
            segments: const [ButtonSegment(value: false, label: Text('Mensal')), ButtonSegment(value: true, label: Text('Anual'))],
            selected: {_anual},
            onSelectionChanged: (v) => setState(() => _anual = v.first),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
        child: LayoutBuilder(builder: (context, box) {
          final cards = [
            for (final p in planosBarbearia)
              _Plano(
                titulo: p.nome,
                preco: _anual ? '${brl(p.anual)}/ano' : '${brl(p.mensal)}/mês',
                detalhe: '${p.limite == 1 ? '1 barbeiro' : 'Até ${p.limite} barbeiros'}'
                    '${p.whatsapp ? '\nAtendente inteligente no WhatsApp (até $limiteRespostasIA respostas/mês)' : ''}'
                    '${_anual ? '\nequivale a ${brl(p.anual / 12)}/mês' : ''}',
                selecionado: _plano == p.id,
                selo: atual?.id == p.id ? 'SEU PLANO' : (p.id == 'standard' ? 'MAIS ESCOLHIDO' : (p.whatsapp ? 'COM IA' : null)),
                onTap: () => setState(() => _plano = p.id),
              ),
          ];
          if (box.maxWidth >= 760) {
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final c in cards) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: c)),
            ]);
          }
          return Column(children: [for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 8), child: c)]);
        }),
      ),
      _AvisoLimite(plano: escolhido),
      _DetalhesAssinatura(cfg: cfg),
      for (final t in const [
        'Todas as funções de gestão: agenda, comandas, caixa, estoque, financeiro e comissões',
        'O limite do plano conta barbeiros ativos (a mesma pessoa conta uma vez)',
        'App BarberBills grátis para seus clientes agendarem',
        'App do barbeiro grátis: agenda de todas as barbearias, financeiro e comissões',
      ])
        ListTile(dense: true, leading: const Icon(Icons.check_circle, color: verdeOk), title: Text(t)),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(
            onPressed: (_ocupado || mesmo)
                ? null
                : () async {
                    setState(() => _ocupado = true);
                    final msg = await widget.servico.comprar(produto);
                    if (!mounted) return;
                    setState(() => _ocupado = false);
                    if (msg != null) aviso(context, msg);
                  },
            child: Text(mesmo
                ? 'Este é o seu plano'
                : ativa
                    ? 'Mudar para ${escolhido.nome} ${_anual ? 'anual' : 'mensal'}'
                    : 'Assinar ${escolhido.nome} ${_anual ? 'anual' : 'mensal'}'),
          ),
          const SizedBox(height: 8),
          Text('Cancele quando quiser pela Google Play. Ao mudar de plano, o Google Play ajusta o valor proporcional.',
              textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12.5)),
          if (!kIsWeb && cfg.assinaturaStatus.isNotEmpty)
            TextButton.icon(
              onPressed: () => launchUrl(
                Uri.parse('https://play.google.com/store/account/subscriptions?package=com.barberbill.pro'
                    '${cfg.assinaturaProduto.isEmpty ? '' : '&sku=${cfg.assinaturaProduto}'}'),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.manage_accounts_outlined),
              label: const Text('Gerenciar ou cancelar no Google Play'),
            ),
          if (kIsWeb)
            Text('No computador, a assinatura é contratada pelo app BarberBills no celular Android (mesma conta).',
                textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12.5)),
          const SizedBox(height: 8),
          const _HistoricoPagamentos(),
          if (widget.bloqueado) ...[
            const SizedBox(height: 16),
            TextButton.icon(onPressed: sairDaConta, icon: const Icon(Icons.logout), label: const Text('Sair')),
          ],
        ]),
      ),
    ]);
    if (!widget.bloqueado) return corpo;
    return Scaffold(appBar: AppBar(title: const Text('Assinatura')), body: corpo);
  }
}

/// Avisa quando o plano escolhido tem limite menor que os barbeiros ativos hoje.
class _AvisoLimite extends StatelessWidget {
  final PlanoBarbearia plano;
  const _AvisoLimite({required this.plano});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').snapshots(),
      builder: (c, s) {
        final n = contarBarbeiros((s.data?.docs ?? <Doc>[]).map((d) => d.data()));
        if (n <= plano.limite) return const SizedBox();
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: tintVermelho, borderRadius: BorderRadius.circular(12)),
          child: Text(
            'Você tem $n barbeiros ativos e o ${plano.nome} permite ${plano.limite}. '
            'Ao assinar, os que passarem do limite ficam inativos (os dados são mantidos) até você escolher quem fica em Equipe.',
            style: const TextStyle(color: vermelho, fontWeight: FontWeight.w600),
          ),
        );
      },
    );
  }
}

/// Histórico de pagamentos/renovações informados pelo Google Play (gravado pelo servidor).
class _HistoricoPagamentos extends StatelessWidget {
  const _HistoricoPagamentos();
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('assinatura_eventos').orderBy('em', descending: true).limit(24).snapshots(),
      builder: (c, s) {
        final docs = s.data?.docs ?? <Doc>[];
        if (docs.isEmpty) return const SizedBox();
        return Card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(padding: EdgeInsets.fromLTRB(14, 12, 14, 4), child: Text('Histórico da assinatura', style: TextStyle(fontWeight: FontWeight.w800))),
            for (final d in docs)
              ListTile(
                dense: true,
                title: Text(str(d.data()['descricao'])),
                subtitle: Text('${fmtDataHora(toDate(d.data()['em']) ?? DateTime.now())}'
                    '${toDate(d.data()['validoAte']) == null ? '' : ' • válido até ${fmtData(toDate(d.data()['validoAte'])!)}'}'),
                trailing: Text(str(d.data()['plano'])),
              ),
          ]),
        );
      },
    );
  }
}

/// Cartão de escolha do plano (mensal ou anual).
class _Plano extends StatelessWidget {
  final String titulo, preco, detalhe;
  final String? selo;
  final bool selecionado;
  final VoidCallback onTap;
  const _Plano({required this.titulo, required this.preco, required this.detalhe, required this.selecionado, required this.onTap, this.selo});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        constraints: const BoxConstraints(minHeight: 132),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selecionado ? dourado.withAlpha(30) : superficie,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selecionado ? dourado : linhaCor, width: 2),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(selecionado ? Icons.radio_button_checked : Icons.radio_button_off, color: selecionado ? douradoTexto : textoSuave, size: 20),
            const SizedBox(width: 6),
            Text(titulo, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: textoApp)),
          ]),
          const SizedBox(height: 8),
          Visibility(
            visible: selo != null,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(color: dourado, borderRadius: BorderRadius.circular(6)),
              child: Text(selo ?? '—', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: corSobreAcao)),
            ),
          ),
          const SizedBox(height: 8),
          Text(preco, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: textoApp)),
          Text(detalhe, style: TextStyle(color: textoSuave, fontSize: 12.5)),
        ]),
      ),
    );
  }
}


/// Situação da conta: plano, status, datas e dias restantes do teste.
class _DetalhesAssinatura extends StatelessWidget {
  final AppConfig cfg;
  const _DetalhesAssinatura({required this.cfg});
  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    final pago = cfg.assinaturaAte?.isAfter(agora) ?? false;
    final situacao = pago
        ? switch (cfg.assinaturaStatus) {
            'SUBSCRIPTION_STATE_CANCELED' => 'Cancelada — vale até o vencimento',
            'SUBSCRIPTION_STATE_IN_GRACE_PERIOD' => 'Pagamento pendente (período de carência)',
            _ => 'Ativa',
          }
        : cfg.emTeste
            ? 'Teste grátis'
            : switch (cfg.assinaturaStatus) {
                'SUBSCRIPTION_STATE_ON_HOLD' => 'Suspensa: pagamento recusado',
                'SUBSCRIPTION_STATE_PAUSED' => 'Pausada',
                'SUBSCRIPTION_STATE_PENDING' => 'Pagamento em processamento',
                _ => cfg.assinaturaAte != null ? 'Expirada' : 'Teste grátis encerrado',
              };
    Widget linha(String a, String b) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: textoSuave))),
            Text(b, style: TextStyle(fontWeight: FontWeight.w700, color: textoApp)),
          ]),
        );
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(children: [
          linha('Situação', situacao),
          linha('Plano', planoAtual(cfg) == null ? '—' : '${planoAtual(cfg)!.nome} ${cfg.assinaturaCiclo}'),
          linha('Barbeiros permitidos', '${limiteBarbeiros(cfg)}'),
          if (cfg.trialInicio != null) linha('Início do teste', fmtData(cfg.trialInicio!)),
          if (cfg.trialAte != null) linha('Fim do teste', fmtData(cfg.trialAte!)),
          if (cfg.emTeste) linha('Dias restantes do teste', '${cfg.diasRestantesTeste}'),
          if (cfg.assinaturaAte != null)
            linha(pago && cfg.assinaturaRenova ? 'Próxima renovação' : 'Vencimento', fmtData(cfg.assinaturaAte!)),
        ]),
      ),
    );
  }
}
