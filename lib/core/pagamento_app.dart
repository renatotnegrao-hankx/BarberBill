import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'util.dart';
import 'widgets.dart';

/// Pagamento antecipado pelo app (Mercado Pago). O dinheiro cai direto na conta
/// Mercado Pago da barbearia; quem cria a cobrança e confere o pagamento é o servidor.
FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'southamerica-east1');

const prazoPagamentoMin = 30;

String _erro(Object e) {
  if (e is FirebaseFunctionsException) return e.message ?? 'Não foi possível falar com o servidor.';
  return '$e';
}

/// Status do pagamento gravado pelo servidor no agendamento.
String statusPagamento(Map<String, dynamic> ag) {
  final p = ag['pagamento'];
  if (p is Map) return str(p['status']);
  return '';
}

bool agendamentoPago(Map<String, dynamic> ag) => statusPagamento(ag) == 'aprovado';

/// Texto curto para a agenda, a comanda e o cliente (null = nada a mostrar).
String? rotuloPagamento(Map<String, dynamic> ag) {
  switch (statusPagamento(ag)) {
    case 'aprovado':
      final p = ag['pagamento'] as Map;
      return 'Pago pelo app · ${brl(toDouble(p['valor']))}';
    case 'pendente':
      return 'Pagamento em análise';
    case 'estornado':
      return 'Pagamento devolvido ao cliente';
  }
  if (ag['pagamentoExigido'] == true && ag['status'] == 'agendado') return 'Aguardando pagamento';
  return null;
}

Color corPagamento(Map<String, dynamic> ag) {
  switch (statusPagamento(ag)) {
    case 'aprovado':
      return verdeOk;
    case 'estornado':
      return textoSuave;
  }
  return douradoTexto;
}

/// Abre o pagamento do agendamento (Pix ou cartão) na página segura do Mercado Pago.
Future<bool> pagarAgendamento(BuildContext context, String agendamentoId) async {
  try {
    final r = await _fn.httpsCallable('mpCriarPagamento').call({'barbeariaId': barbeariaId, 'agendamentoId': agendamentoId});
    final url = str((r.data as Map)['url']);
    if (url.isEmpty) throw 'O Mercado Pago não devolveu o link de pagamento.';
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok) throw 'Não foi possível abrir a página de pagamento.';
    return true;
  } catch (e) {
    if (context.mounted) aviso(context, 'Pagamento: ${_erro(e)}');
    return false;
  }
}

/// Pede ao servidor para conferir no Mercado Pago (útil logo depois de pagar).
Future<void> conferirPagamento(BuildContext context, String agendamentoId) async {
  try {
    final r = await _fn.httpsCallable('mpConferirPagamento').call({'barbeariaId': barbeariaId, 'agendamentoId': agendamentoId});
    final st = str((r.data as Map)['status']);
    if (!context.mounted) return;
    aviso(
        context,
        switch (st) {
          'aprovado' => 'Pagamento confirmado!',
          'pendente' => 'Pagamento em análise. Avisamos aqui assim que cair.',
          'recusado' => 'O pagamento não foi aprovado. Tente de novo.',
          _ => 'Ainda não encontramos o pagamento. Se acabou de pagar, aguarde alguns segundos.',
        });
  } catch (e) {
    if (context.mounted) aviso(context, _erro(e));
  }
}

/// Faixa no cartão do horário do cliente: status + botões Pagar / Já paguei.
class FaixaPagamentoCliente extends StatelessWidget {
  final String agendamentoId;
  final Map<String, dynamic> ag;
  const FaixaPagamentoCliente({super.key, required this.agendamentoId, required this.ag});

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final st = statusPagamento(ag);
    final rotulo = rotuloPagamento(ag);
    final podePagar = cfg.recebePeloApp && st != 'aprovado' && st != 'estornado' && ag['status'] == 'agendado';
    if (!pagamentoAppAtivo && st != 'aprovado' && st != 'estornado') return const SizedBox.shrink();
    if (rotulo == null && !podePagar) return const SizedBox.shrink();
    final criado = toDate(ag['criadoEm']);
    final ate = criado?.add(const Duration(minutes: prazoPagamentoMin));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (rotulo != null)
          Row(children: [
            Icon(st == 'aprovado' ? Icons.verified : Icons.payments_outlined, size: 18, color: corPagamento(ag)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                rotulo + (st != 'aprovado' && ag['pagamentoExigido'] == true && ate != null ? ' até ${fmtHora(ate)} para garantir o horário' : ''),
                style: TextStyle(color: corPagamento(ag), fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ]),
        if (podePagar)
          Wrap(spacing: 8, children: [
            FilledButton.icon(
              onPressed: () => pagarAgendamento(context, agendamentoId),
              icon: const Icon(Icons.pix, size: 18),
              label: Text('Pagar agora${toDouble(ag['valor']) > 0 ? ' ${brl(toDouble(ag['valor']))}' : ''}'),
            ),
            if (st.isNotEmpty)
              TextButton(onPressed: () => conferirPagamento(context, agendamentoId), child: const Text('Já paguei')),
          ]),
      ]),
    );
  }
}

/// Bloco da tela Empresa: conectar a conta Mercado Pago e escolher o modo.
class ConfigPagamentoApp extends StatefulWidget {
  final AppConfig cfg;
  const ConfigPagamentoApp({super.key, required this.cfg});
  @override
  State<ConfigPagamentoApp> createState() => _ConfigPagamentoAppState();
}

class _ConfigPagamentoAppState extends State<ConfigPagamentoApp> {
  bool _ocupado = false;

  Future<void> _conectar() async {
    setState(() => _ocupado = true);
    try {
      final r = await _fn.httpsCallable('mpIniciarConexao').call({'barbeariaId': barbeariaId});
      final url = str((r.data as Map)['url']);
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (mounted) aviso(context, 'Entre na conta Mercado Pago da barbearia e autorize. Depois volte para o app.');
    } catch (e) {
      if (mounted) aviso(context, _erro(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _desconectar() async {
    if (!await confirmar(context, 'Desconectar a conta Mercado Pago? Os clientes deixam de pagar pelo app.', ok: 'Desconectar')) return;
    setState(() => _ocupado = true);
    try {
      await _fn.httpsCallable('mpDesconectar').call({'barbeariaId': barbeariaId});
    } catch (e) {
      if (mounted) aviso(context, _erro(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _modo(String? v) async {
    if (v == null) return;
    try {
      await configRef.update({'pagamentoApp': v});
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível salvar: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.cfg;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.payments_outlined),
            SizedBox(width: 8),
            Expanded(child: Text('Pagamento antecipado pelo app', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          ]),
          const SizedBox(height: 6),
          Text('O cliente paga o serviço no app (Pix ou cartão) e o dinheiro cai direto na conta Mercado Pago da barbearia. '
              'Horário pago e depois cancelado ou recusado é devolvido ao cliente automaticamente.',
              style: TextStyle(color: textoSuave)),
          const SizedBox(height: 12),
          if (cfg.mpConectado) ...[
            Row(children: [
              const Icon(Icons.check_circle, color: verdeOk, size: 20),
              const SizedBox(width: 6),
              Expanded(child: Text('Mercado Pago conectado${cfg.mpConta.isEmpty ? '' : ': ${cfg.mpConta}'}', style: const TextStyle(fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: cfg.pagamentoApp,
              decoration: rotulo('Pagamento pelo app'),
              items: const [
                DropdownMenuItem(value: 'desligado', child: Text('Desligado')),
                DropdownMenuItem(value: 'opcional', child: Text('Opcional — cliente escolhe')),
                DropdownMenuItem(value: 'obrigatorio', child: Text('Obrigatório para agendar')),
              ],
              onChanged: _ocupado ? null : _modo,
            ),
            if (cfg.pagamentoApp == 'obrigatorio')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Horário não pago em $prazoPagamentoMin minutos é liberado automaticamente.', style: TextStyle(color: textoSuave, fontSize: 12.5)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _ocupado ? null : _desconectar, child: const Text('Desconectar conta', style: TextStyle(color: vermelho))),
            ),
          ] else ...[
            if (cfg.mpReconectar)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('A conexão com o Mercado Pago expirou. Conecte de novo.', style: TextStyle(color: vermelho, fontWeight: FontWeight.w700)),
              ),
            FilledButton.icon(
              onPressed: _ocupado ? null : _conectar,
              icon: const Icon(Icons.link),
              label: const Text('Conectar conta Mercado Pago'),
            ),
          ],
        ]),
      ),
    );
  }
}
