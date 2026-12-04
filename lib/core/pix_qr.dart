import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'config.dart';
import 'pix.dart';
import 'util.dart';
import 'widgets.dart';

/// Monta o código Pix da barbearia para um valor. Devolve null se a chave não estiver cadastrada.
String? codigoPixBarbearia(AppConfig cfg, double valor, {String txid = ''}) {
  if (cfg.chavePix.trim().isEmpty || valor <= 0) return null;
  return gerarPixCopiaECola(
    chave: cfg.chavePix,
    valor: valor,
    nome: cfg.pixNome.trim().isEmpty ? cfg.nome : cfg.pixNome,
    cidade: cfg.pixCidade.trim().isEmpty ? 'BRASIL' : cfg.pixCidade,
    txid: txid,
  );
}

/// QR code do Pix com valor, botão "Copiar código" e "Compartilhar".
class PixQrCard extends StatelessWidget {
  final String codigo;
  final double valor;
  final String chave;
  const PixQrCard({super.key, required this.codigo, required this.valor, required this.chave});

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        key: const Key('pix-qr'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
        child: QrImageView(data: codigo, size: 210, backgroundColor: Colors.white, version: QrVersions.auto),
      ),
      const SizedBox(height: 8),
      Text('Pix de ${brl(valor)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      Text('Chave: $chave', style: TextStyle(color: textoSuave, fontSize: 12), textAlign: TextAlign.center),
      const SizedBox(height: 6),
      Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copiar código'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: codigo));
            if (context.mounted) aviso(context, 'Código Pix copiado. Cole no WhatsApp do cliente.');
          },
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.share, size: 18),
          label: const Text('Enviar'),
          onPressed: () => SharePlus.instance.share(ShareParams(text: codigo, subject: 'Pix ${brl(valor)}')),
        ),
      ]),
    ]);
  }
}
