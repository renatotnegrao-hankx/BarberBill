import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Assinatura do BarberBill Pro pela barbearia (Google Play), após 30 dias de teste grátis.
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
          final batch = db.batch();
          batch.update(configRef, {
            'assinaturaAte': Timestamp.fromDate(DateTime.now().add(Duration(days: anual ? 366 : 31))),
            'assinaturaOrigem': 'google_play',
            'assinaturaPlano': anual ? 'anual' : 'mensal',
          });
          batch.set(db.collection('compras').doc(), {
            'barbeariaId': barbeariaId,
            'uid': auth.currentUser?.uid,
            'produto': p.productID,
            'compraId': p.purchaseID,
            'token': p.verificationData.serverVerificationData,
            'status': p.status.name,
            'em': FieldValue.serverTimestamp(),
          });
          await batch.commit();
          if (p.status == PurchaseStatus.purchased) onMensagem?.call('Assinatura ativada! Obrigado.');
        } catch (e) {
          onMensagem?.call('Pagamento aprovado, mas não consegui ativar: $e');
        }
      } else if (p.status == PurchaseStatus.error) {
        onMensagem?.call('Pagamento não concluído: ${p.error?.message ?? ''}');
      }
      if (p.pendingCompletePurchase) await InAppPurchase.instance.completePurchase(p);
    }
  }

  Future<String?> assinar({bool anual = false}) async {
    if (kIsWeb) return 'No computador não dá para assinar. Assine pelo app BarberBill Pro no celular (mesma conta).';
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
          const Text('BarberBill Pro', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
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
      for (final t in const [
        'Agenda por profissional e jornada de trabalho',
        'Ordens de serviço (O.S.), caixa e comissões dos terceirizados',
        'Estoque com entrada por nota fiscal',
        'Contas a pagar e receber, fluxo de caixa e envio ao contador',
        'App BarberBill grátis para seus clientes agendarem',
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
