import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Assinatura do BarberBills Pro pela barbearia (Google Play), após 30 dias de teste grátis.
class AssinaturaProService {
  StreamSubscription<List<PurchaseDetails>>? _sub;
  void Function(String msg)? onMensagem;

  void iniciar() {
    if (kIsWeb) return; // no computador a assinatura é feita pelo app do celular
    final iap = InAppPurchase.instance;
    _sub = iap.purchaseStream.listen(_processar, onError: (e) => onMensagem?.call('Erro no pagamento: $e'));
    // Renovação mensal: ao abrir o app, o Google Play devolve as assinaturas ativas.
    iap.isAvailable().then((ok) {
      if (ok) iap.restorePurchases();
    }).catchError((_) {});
  }

  void encerrar() => _sub?.cancel();

  Future<void> _processar(List<PurchaseDetails> compras) async {
    for (final p in compras) {
      final anual = p.productID == produtoAssinaturaProAnual;
      if (p.productID != produtoAssinaturaPro && !anual) continue;
      if (p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) {
        try {
          // O app NÃO libera a assinatura sozinho: grava o comprovante e o servidor confere no Google Play.
          final id = (p.purchaseID ?? '').isNotEmpty ? p.purchaseID! : p.verificationData.serverVerificationData.hashCode.toString();
          await db.collection('compras').doc(id.replaceAll('/', '_')).set({
            'barbeariaId': barbeariaId,
            'uid': auth.currentUser?.uid,
            'produto': p.productID,
            'compraId': p.purchaseID,
            'token': p.verificationData.serverVerificationData,
            'status': p.status.name,
            'em': FieldValue.serverTimestamp(),
          });
          if (p.status == PurchaseStatus.purchased) onMensagem?.call('Pagamento recebido! Confirmando com o Google Play — leva alguns segundos.');
        } catch (e) {
          // Já registrada antes (restauração da mesma compra): nada a fazer.
          if (!e.toString().contains('permission-denied')) onMensagem?.call('Pagamento aprovado, mas não consegui registrar: $e');
        }
      } else if (p.status == PurchaseStatus.error) {
        onMensagem?.call('Pagamento não concluído: ${p.error?.message ?? ''}');
      }
      if (p.pendingCompletePurchase) await InAppPurchase.instance.completePurchase(p);
    }
  }

  Future<String?> assinar({bool anual = false}) async {
    if (kIsWeb) return 'No computador não dá para assinar. Assine pelo app BarberBills Pro no celular (mesma conta).';
    final iap = InAppPurchase.instance;
    if (!await iap.isAvailable()) return 'Pagamento pelo Google Play indisponível neste aparelho.';
    final resp = await iap.queryProductDetails({anual ? produtoAssinaturaProAnual : produtoAssinaturaPro});
    if (resp.productDetails.isEmpty) {
      return 'A assinatura ainda não está disponível no Google Play (o app precisa estar publicado).';
    }
    final ok = await iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: resp.productDetails.first));
    return ok ? null : 'Não foi possível abrir o pagamento.';
  }
}

class AssinaturaProPage extends StatefulWidget {
  final AssinaturaProService servico;
  final bool bloqueado;
  const AssinaturaProPage({super.key, required this.servico, this.bloqueado = false});
  @override
  State<AssinaturaProPage> createState() => _AssinaturaProPageState();
}

class _AssinaturaProPageState extends State<AssinaturaProPage> {
  bool _ocupado = false;
  static const _anualCompensa = precoAssinaturaProAnual < precoAssinaturaPro * 12;
  bool _anual = _anualCompensa;

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final ativa = cfg.assinaturaAte?.isAfter(DateTime.now()) ?? false;
    final status = ativa
        ? 'Assinatura ativa até ${fmtData(cfg.assinaturaAte!)}'
        : cfg.emTeste
            ? 'Teste grátis: faltam ${cfg.diasRestantesTeste} dias'
            : 'Seu teste grátis terminou';
    final corpo = ListView(padding: EdgeInsets.zero, children: [
      Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: gradEscuro, begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        padding: const EdgeInsets.fromLTRB(20, 30, 20, 26),
        child: Column(children: [
          const Text('BarberBills Pro', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(_anual ? '${brl(precoAssinaturaProAnual)}/ano' : '${brl(precoAssinaturaPro)}/mês',
              style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800)),
          if (_anual)
            Text('equivale a ${brl(precoAssinaturaProAnual / 12)}/mês', style: const TextStyle(color: Color(0xFFF2B33D), fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(status, style: const TextStyle(color: Color(0xFFC6D3E4))),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Row(children: [
          Expanded(
            child: _Plano(
              titulo: 'Mensal',
              preco: '${brl(precoAssinaturaPro)}/mês',
              detalhe: 'Renova todo mês',
              selecionado: !_anual,
              onTap: () => setState(() => _anual = false),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _Plano(
              titulo: 'Anual',
              preco: '${brl(precoAssinaturaProAnual)}/ano',
              detalhe: _anualCompensa
                  ? 'Economize ${((1 - precoAssinaturaProAnual / (precoAssinaturaPro * 12)) * 100).round()}%'
                  : 'Pague uma vez por ano',
              selecionado: _anual,
              selo: _anualCompensa ? 'MAIS VANTAJOSO' : null,
              onTap: () => setState(() => _anual = true),
            ),
          ),
        ]),
      ),
      _DetalhesAssinatura(cfg: cfg),
      for (final t in const [
        'Agenda por profissional e jornada de trabalho',
        'Ordens de serviço (O.S.), caixa e comissões dos terceirizados',
        'Estoque com entrada por nota fiscal',
        'Contas a pagar e receber, fluxo de caixa e envio ao contador',
        'App BarberBills grátis para seus clientes agendarem',
      ])
        ListTile(leading: const Icon(Icons.check_circle, color: verdeOk), title: Text(t)),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(
            onPressed: (_ocupado || ativa)
                ? null
                : () async {
                    setState(() => _ocupado = true);
                    final msg = await widget.servico.assinar(anual: _anual);
                    if (!mounted) return;
                    setState(() => _ocupado = false);
                    if (msg != null) aviso(context, msg);
                  },
            child: Text(ativa ? 'Assinatura ativa' : (_anual ? 'Assinar plano anual' : 'Assinar plano mensal')),
          ),
          const SizedBox(height: 8),
          Text('Cancele quando quiser pela Google Play.', textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
          if (!kIsWeb && cfg.assinaturaStatus.isNotEmpty)
            TextButton.icon(
              onPressed: () => launchUrl(
                Uri.parse('https://play.google.com/store/account/subscriptions?package=com.barberbill.pro'
                    '${cfg.assinaturaPlano.isEmpty ? '' : '&sku=barberbill_pro_${cfg.assinaturaPlano}'}'),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.manage_accounts_outlined),
              label: const Text('Gerenciar assinatura no Google Play'),
            ),
          if (kIsWeb)
            Text('No computador, a assinatura é contratada pelo app BarberBills no celular Android (mesma conta).',
                textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12.5)),
          if (widget.bloqueado) ...[
            const SizedBox(height: 16),
            TextButton.icon(onPressed: () => auth.signOut(), icon: const Icon(Icons.logout), label: const Text('Sair')),
          ],
        ]),
      ),
    ]);
    if (!widget.bloqueado) return corpo;
    return Scaffold(appBar: AppBar(title: const Text('Assinatura')), body: corpo);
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
              child: Text(selo ?? '—', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: corSobreAcao)),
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
          linha('Plano', cfg.assinaturaPlano.isEmpty ? (pago ? 'BarberBills Pro' : '—') : 'BarberBills Pro ${cfg.assinaturaPlano}'),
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
