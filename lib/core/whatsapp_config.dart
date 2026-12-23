import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'planos.dart';
import 'util.dart';
import 'widgets.dart';

/// Empresa › WhatsApp da barbearia e atendente inteligente.
/// O número é conectado pela janela oficial da Meta (página whatsapp.html do site); o token fica só no servidor.
FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'southamerica-east1');

String _erro(Object e) {
  if (e is FirebaseFunctionsException) return e.message ?? 'Não foi possível falar com o servidor.';
  return '$e';
}

class ConfigWhatsapp extends StatefulWidget {
  final AppConfig cfg;
  const ConfigWhatsapp({super.key, required this.cfg});
  @override
  State<ConfigWhatsapp> createState() => _ConfigWhatsappState();
}

class _ConfigWhatsappState extends State<ConfigWhatsapp> {
  bool _ocupado = false;

  Future<void> _conectar() async {
    setState(() => _ocupado = true);
    try {
      final r = await _fn.httpsCallable('waIniciarConexao').call({'barbeariaId': barbeariaId});
      await launchUrl(Uri.parse(str((r.data as Map)['url'])), mode: LaunchMode.externalApplication);
      if (mounted) aviso(context, 'Siga a janela da Meta para conectar o número da barbearia. Depois volte para o app.');
    } catch (e) {
      if (mounted) aviso(context, _erro(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _desconectar() async {
    if (!await confirmar(context, 'Desconectar o WhatsApp da barbearia? As mensagens deixam de chegar no Atendimento e o atendente para de responder.',
        ok: 'Desconectar')) {
      return;
    }
    setState(() => _ocupado = true);
    try {
      await _fn.httpsCallable('waDesconectar').call({'barbeariaId': barbeariaId});
    } catch (e) {
      if (mounted) aviso(context, _erro(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cfg;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.chat, color: Color(0xFF25D366)),
            const SizedBox(width: 10),
            const Expanded(child: Text('WhatsApp da barbearia', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            if (_ocupado) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const SizedBox(height: 6),
          Text(
            c.whatsappConectado
                ? 'Conectado: ${c.whatsappNumero.isEmpty ? 'número da barbearia' : c.whatsappNumero}. As mensagens dos clientes chegam no Atendimento.'
                : 'Conecte o número de WhatsApp da barbearia: as mensagens dos clientes chegam no Atendimento do app e o atendente '
                    'inteligente pode responder, agendar e cancelar sozinho. As mensagens são cobradas pela Meta no cartão da barbearia.',
            style: TextStyle(color: textoMedio),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (!c.whatsappConectado)
              FilledButton.icon(onPressed: _ocupado ? null : _conectar, icon: const Icon(Icons.link), label: const Text('Conectar meu WhatsApp')),
            if (c.whatsappConectado) OutlinedButton(onPressed: _ocupado ? null : _desconectar, child: const Text('Desconectar')),
          ]),
          const Divider(height: 24),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.smart_toy_outlined),
            title: const Text('Atendente inteligente', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(c.temAtendenteIA
                ? 'Responde no WhatsApp com os serviços, preços e horários reais, agenda e cancela. '
                    'Se o cliente pedir uma pessoa, ou você responder pelo Atendimento, ele fica quieto naquela conversa por 12 horas.'
                : c.iaAdmin == 'desligada'
                    ? 'Desativado pelo BarberBills. Fale com o suporte.'
                    : 'Disponível no plano Premium + WhatsApp.'),
            value: c.atendenteIA && c.temAtendenteIA,
            onChanged: !c.temAtendenteIA ? null : (v) => configRef.update({'atendenteIA': v}),
          ),
          if (c.temAtendenteIA)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                c.iaUsoMes >= limiteRespostasIA
                    ? 'Limite do mês atingido ($limiteRespostasIA respostas). O atendente volta no próximo mês; até lá, responda pelo Atendimento.'
                    : 'Respostas do atendente neste mês: ${c.iaUsoMes} de $limiteRespostasIA.',
                style: TextStyle(color: c.iaUsoMes >= limiteRespostasIA ? vermelho : textoSuave, fontSize: 12.5),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Aviso para quem não tem o plano com WhatsApp.
class WhatsappSoPremium extends StatelessWidget {
  const WhatsappSoPremium({super.key});
  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lock_outline, color: Color(0xFF25D366)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('WhatsApp da barbearia e atendente inteligente', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 4),
              Text(
                'Disponível na assinatura Premium + WhatsApp: conecte o número da barbearia e deixe a IA responder, '
                'agendar, remarcar e cancelar pelo WhatsApp.',
                style: TextStyle(color: textoMedio),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
