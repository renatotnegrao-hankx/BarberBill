import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'config.dart';
import 'util.dart';

/// Avaliações dos clientes (1 a 5 estrelas), uma por atendimento concluído:
/// barbearias/{bid}/avaliacoes/{agendamentoId}. Leitura liberada para quem está logado;
/// só o cliente do atendimento cria, e não dá para editar depois.

/// Nota média e quantidade.
class Nota {
  final double media;
  final int qtd;
  const Nota(this.media, this.qtd);
  static const vazia = Nota(0, 0);
  String get texto => media.toStringAsFixed(1).replaceAll('.', ',');
}

/// Resumo de uma barbearia: nota geral e nota de cada profissional.
class ResumoAvaliacoes {
  final Nota geral;
  final Map<String, Nota> porProf;
  const ResumoAvaliacoes(this.geral, this.porProf);
  static const vazio = ResumoAvaliacoes(Nota.vazia, {});
}

class Avaliacoes {
  static CollectionReference<Map<String, dynamic>> col(String bid) => db.collection('barbearias').doc(bid).collection('avaliacoes');

  static final _cache = <String, (DateTime, Future<ResumoAvaliacoes>)>{};

  /// Resumo com cache de 5 minutos (evita reler em cada cartão da lista).
  static Future<ResumoAvaliacoes> resumo(String bid, {bool forcar = false}) {
    final c = _cache[bid];
    if (!forcar && c != null && DateTime.now().difference(c.$1) < const Duration(minutes: 5)) return c.$2;
    final f = _carregar(bid);
    _cache[bid] = (DateTime.now(), f);
    return f;
  }

  static Future<ResumoAvaliacoes> _carregar(String bid) async {
    try {
      final q = await col(bid).get();
      var soma = 0, n = 0;
      final porProf = <String, (int, int)>{};
      for (final d in q.docs) {
        final nota = toInt(d.data()['nota']);
        if (nota < 1 || nota > 5) continue;
        soma += nota;
        n++;
        final p = str(d.data()['profissionalId']);
        final atual = porProf[p] ?? (0, 0);
        porProf[p] = (atual.$1 + nota, atual.$2 + 1);
      }
      return ResumoAvaliacoes(
        n == 0 ? Nota.vazia : Nota(soma / n, n),
        {for (final e in porProf.entries) e.key: Nota(e.value.$1 / e.value.$2, e.value.$2)},
      );
    } catch (_) {
      return ResumoAvaliacoes.vazio;
    }
  }

  /// Notas já dadas pelo cliente nesta barbearia (agendamentoId → nota).
  static Future<Map<String, int>> minhas(String bid, String uid) async {
    try {
      final q = await col(bid).where('clienteUid', isEqualTo: uid).get();
      return {for (final d in q.docs) d.id: toInt(d.data()['nota'])};
    } catch (_) {
      return {};
    }
  }

  static Future<void> enviar({
    required String bid,
    required String agendamentoId,
    required String uid,
    required String clienteNome,
    required String profissionalId,
    required int nota,
    required String comentario,
  }) async {
    await col(bid).doc(agendamentoId).set({
      'clienteUid': uid,
      'clienteNome': clienteNome,
      'profissionalId': profissionalId,
      'nota': nota,
      if (comentario.trim().isNotEmpty) 'comentario': comentario.trim(),
      'criadoEm': FieldValue.serverTimestamp(),
    });
    _cache.remove(bid);
  }
}

/// "⭐ 4,9 (328)" — some quando ainda não há avaliação.
class SeloNota extends StatelessWidget {
  final Nota nota;
  final double tamanho;
  final bool comPalavra; // "(328 avaliações)"
  const SeloNota(this.nota, {super.key, this.tamanho = 13.5, this.comPalavra = false});
  @override
  Widget build(BuildContext context) {
    if (nota.qtd == 0) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.star_rounded, size: tamanho + 4, color: const Color(0xFFFFB020)),
      const SizedBox(width: 3),
      Text(nota.texto, style: TextStyle(color: const Color(0xFFFFB020), fontWeight: FontWeight.w800, fontSize: tamanho)),
      const SizedBox(width: 4),
      Text(comPalavra ? '(${nota.qtd} ${nota.qtd == 1 ? 'avaliação' : 'avaliações'})' : '(${nota.qtd})',
          style: TextStyle(color: textoSuave, fontSize: tamanho - .5)),
    ]);
  }
}

/// Selo da barbearia que busca o resumo sozinho.
class NotaDaBarbearia extends StatelessWidget {
  final String bid;
  final String? profId; // nota de um profissional em vez da geral
  final double tamanho;
  final bool comPalavra;
  const NotaDaBarbearia({super.key, required this.bid, this.profId, this.tamanho = 13.5, this.comPalavra = false});
  @override
  Widget build(BuildContext context) => FutureBuilder<ResumoAvaliacoes>(
        future: Avaliacoes.resumo(bid),
        builder: (c, s) {
          final r = s.data ?? ResumoAvaliacoes.vazio;
          return SeloNota(profId == null ? r.geral : (r.porProf[profId] ?? Nota.vazia), tamanho: tamanho, comPalavra: comPalavra);
        },
      );
}

/// Janela para o cliente dar de 1 a 5 estrelas (e um comentário opcional). Devolve (nota, comentário) ou null.
Future<(int, String)?> pedirAvaliacao(BuildContext context, String titulo) {
  var nota = 0;
  final txt = TextEditingController();
  return showDialog<(int, String)>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('Como foi o atendimento?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(titulo, style: TextStyle(color: textoSuave)),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                tooltip: '$i ${i == 1 ? 'estrela' : 'estrelas'}',
                iconSize: 36,
                onPressed: () => setS(() => nota = i),
                icon: Icon(i <= nota ? Icons.star_rounded : Icons.star_outline_rounded, color: const Color(0xFFFFB020)),
              ),
          ]),
          const SizedBox(height: 6),
          TextField(
            controller: txt,
            maxLength: 300,
            maxLines: 3,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Comentário (opcional)'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Agora não')),
          FilledButton(onPressed: nota == 0 ? null : () => Navigator.pop(c, (nota, txt.text)), child: const Text('Enviar avaliação')),
        ],
      ),
    ),
  );
}
