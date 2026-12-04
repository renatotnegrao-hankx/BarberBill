import 'dart:math';

import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'agenda_service.dart' show travasDe;
import 'config.dart';
import 'util.dart';

/// Modo demonstração: cria uma conta anônima com uma barbearia de exemplo
/// já preenchida (barbeiros, serviços, pacotes, estoque, clientes, agenda,
/// O.S. fechadas, caixa, comissões e contas a pagar) para mostrar o app a clientes.
///
/// No Firebase, ative em Authentication > Sign-in method > "Anônimo".
bool get emDemonstracao => auth.currentUser?.isAnonymous == true;

Future<void> entrarDemonstracao() async {
  final cred = await auth.signInAnonymously();
  final uid = cred.user!.uid;
  final bref = db.collection('barbearias').doc();
  await bref.set({
    'donoUid': uid,
    'donoEmail': null,
    'demo': true,
    'nome': 'Barbearia Dom Bigode (demonstração)',
    'telefone': '(11) 98888-7777',
    'endereco': 'Rua Augusta, 1500 — São Paulo/SP',
    'abre': '09:00',
    'fecha': '19:00',
    'intervalo': 30,
    'dias': [2, 3, 4, 5, 6],
    'modoUmCelular': true,
    'trialAte': Timestamp.fromDate(DateTime.now().add(const Duration(days: 2))), // demo: curta e separada das reais
    'assinaturaAte': null,
    'proximaComanda': 1001,
    'criadoEm': FieldValue.serverTimestamp(),
  });
  final n = await _popular(bref, uid);
  await bref.update({'proximaComanda': n});
  // Por último liga o usuário à barbearia: aí o app abre direto nela.
  await usersRef.doc(uid).set({
    'nome': 'Visitante (demonstração)',
    'email': null,
    'telefone': '',
    'role': 'cliente',
    'criadoEm': FieldValue.serverTimestamp(),
  });
  await usersRef.doc(uid).update({'role': 'dono', 'barbeariaId': bref.id});
}

/// Grava em lotes de até 450 operações (o limite do Firestore é 500).
class _Lotes {
  final List<WriteBatch> _lotes = [db.batch()];
  int _n = 0;
  /// Grava um grupo de documentos sempre no mesmo lote (agendamento + horário + travas).
  void grupo(List<(DocumentReference<Map<String, dynamic>>, Map<String, dynamic>)> itens) {
    if (_n + itens.length > 450) {
      _lotes.add(db.batch());
      _n = 0;
    }
    for (final (r, d) in itens) {
      _lotes.last.set(r, d);
      _n++;
    }
  }

  void set(DocumentReference<Map<String, dynamic>> ref, Map<String, dynamic> dados) {
    if (_n >= 450) {
      _lotes.add(db.batch());
      _n = 0;
    }
    _lotes.last.set(ref, dados);
    _n++;
  }

  Future<void> gravar() async {
    for (final l in _lotes) {
      await l.commit();
    }
  }
}

Future<int> _popular(DocumentReference<Map<String, dynamic>> bref, String uid) async {
  CollectionReference<Map<String, dynamic>> c(String nome) => bref.collection(nome);
  final rnd = Random(7);
  final w = _Lotes();
  Timestamp ts(DateTime d) => Timestamp.fromDate(d);
  final agora = DateTime.now();
  final hoje = DateTime(agora.year, agora.month, agora.day);

  // ---------- Barbeiros ----------
  final barbeiros = [
    ('Rafael Costa', 50.0, '(11) 97777-1001'),
    ('Diego Martins', 45.0, '(11) 97777-1002'),
    ('Lucas Almeida', 45.0, '(11) 97777-1003'),
    ('Thiago Rocha', 40.0, '(11) 97777-1004'),
  ];
  final profIds = <String>[];
  // Fotos fictícias (geradas para a demonstração, uma pessoa diferente por barbeiro).
  final fotos = <String?>[];
  for (var i = 1; i <= barbeiros.length; i++) {
    try {
      fotos.add(base64Encode((await rootBundle.load('assets/demo/barbeiro$i.jpg')).buffer.asUint8List()));
    } catch (_) {
      fotos.add(null);
    }
  }
  for (final (nome, pct, tel) in barbeiros) {
    final r = c('profissionais').doc();
    profIds.add(r.id);
    w.set(r, {
      'nome': nome,
      'telefone': tel,
      'documento': '',
      'pix': tel,
      'comissaoPct': pct,
      'ativo': true,
      'fotoB64': fotos[profIds.length - 1],
    });
  }

  // ---------- Estoque ----------
  // (nome, unidade, qtd, mínimo, custo, preço de venda)
  final itens = [
    ('Lâmina descartável', 'un', 180.0, 50.0, 0.45, 0.0),
    ('Pomada modeladora', 'un', 14.0, 5.0, 18.0, 45.0),
    ('Óleo para barba', 'un', 9.0, 4.0, 22.0, 55.0),
    ('Shampoo profissional', 'ml', 3500.0, 1000.0, 0.04, 0.0),
    ('Toalha descartável', 'un', 40.0, 60.0, 0.60, 0.0),
    ('Cerveja long neck', 'un', 36.0, 12.0, 4.50, 10.0),
    ('Refrigerante lata', 'un', 24.0, 12.0, 2.80, 6.0),
    ('Água mineral', 'un', 30.0, 12.0, 1.20, 4.0),
    ('Salgadinho', 'un', 18.0, 10.0, 3.20, 7.0),
    ('Café expresso (cápsula)', 'un', 60.0, 20.0, 1.10, 5.0),
  ];
  final itemIds = <String, String>{};
  for (final (nome, un, qtd, min, custo, venda) in itens) {
    final r = c('estoque_itens').doc();
    itemIds[nome] = r.id;
    w.set(r, {'nome': nome, 'unidade': un, 'quantidade': qtd, 'minimo': min, 'custoUnit': custo, 'precoVenda': venda});
    w.set(c('estoque_movs').doc(), {
      'itemId': r.id,
      'itemNome': nome,
      'tipo': 'entrada',
      'origem': 'nf',
      'qtd': qtd,
      'custoUnit': custo,
      'nfNumero': '4521',
      'fornecedor': 'Distribuidora Barber Shop Ltda',
      'data': ts(hoje.subtract(const Duration(days: 12))),
      'obs': 'NF 4521 — Distribuidora Barber Shop Ltda',
    });
  }
  Map<String, dynamic> cons(String item, double q) => {'itemId': itemIds[item], 'nome': item, 'qtd': q};

  // ---------- Serviços e pacotes ----------
  final servicos = [
    ('Corte masculino', 45.0, 30, [cons('Toalha descartável', 1), cons('Shampoo profissional', 20)]),
    ('Barba completa', 35.0, 30, [cons('Lâmina descartável', 1), cons('Toalha descartável', 1)]),
    ('Corte + barba', 70.0, 60, [cons('Lâmina descartável', 1), cons('Toalha descartável', 2), cons('Shampoo profissional', 20)]),
    ('Pezinho / acabamento', 15.0, 15, [cons('Lâmina descartável', 1)]),
    ('Sobrancelha', 15.0, 15, <Map<String, dynamic>>[]),
    ('Pigmentação de barba', 40.0, 30, <Map<String, dynamic>>[]),
    ('Corte infantil', 35.0, 30, [cons('Toalha descartável', 1)]),
    ('Hidratação capilar', 30.0, 30, [cons('Shampoo profissional', 30)]),
  ];
  final servIds = <String>[];
  for (final (nome, preco, dur, consumos) in servicos) {
    final r = c('servicos').doc();
    servIds.add(r.id);
    w.set(r, {'nome': nome, 'preco': preco, 'duracaoMin': dur, 'ativo': true, 'consumos': consumos});
  }
  Map<String, dynamic> itemPac(int i, int q) =>
      {'servicoId': servIds[i], 'nome': servicos[i].$1, 'qtd': q, 'precoUnit': servicos[i].$2};
  w.set(c('pacotes').doc(), {
    'nome': 'Clube do Corte — 4 cortes/mês',
    'descricao': 'Um corte por semana com 20% de desconto.',
    'preco': 144.0,
    'validadeDias': 30,
    'ativo': true,
    'itens': [itemPac(0, 4)],
  });
  w.set(c('pacotes').doc(), {
    'nome': 'Barba Pro — 4 barbas/mês',
    'descricao': 'Barba sempre alinhada, uma vez por semana.',
    'preco': 112.0,
    'validadeDias': 30,
    'ativo': true,
    'itens': [itemPac(1, 4)],
  });
  w.set(c('pacotes').doc(), {
    'nome': 'Dia do Noivo',
    'descricao': 'Corte, barba, sobrancelha e hidratação.',
    'preco': 130.0,
    'validadeDias': 60,
    'ativo': true,
    'itens': [itemPac(2, 1), itemPac(4, 1), itemPac(7, 1)],
  });

  // ---------- Clientes ----------
  final clientes = [
    'João Pereira', 'Marcos Silva', 'André Souza', 'Bruno Lima', 'Felipe Santos', 'Gustavo Oliveira',
    'Henrique Ribeiro', 'Igor Fernandes', 'Leonardo Gomes', 'Matheus Carvalho', 'Paulo Mendes', 'Ricardo Barbosa',
  ];
  final telCli = <String, String>{};
  for (var i = 0; i < clientes.length; i++) {
    final tel = '(11) 9${(91000000 + i * 13579).toString()}';
    telCli[clientes[i]] = tel;
    w.set(c('clientes').doc('demo_cli_$i'), {
      'nome': clientes[i],
      'telefone': tel,
      'email': '${clientes[i].split(' ').first.toLowerCase()}@exemplo.com',
      'desde': ts(hoje.subtract(Duration(days: 40 + i * 5))),
      'demo': true,
    });
  }

  void agendar(DateTime ini, int prof, int serv, String cliente, String status) {
    final dur = servicos[serv].$3;
    final fim = ini.add(Duration(minutes: dur));
    final r = c('agendamentos').doc();
    final ocupa = status == 'agendado' || status == 'em_atendimento';
    w.grupo([
      (r, {
      'data': ts(ini),
      'fim': ts(fim),
      'tipo': 'atendimento',
      'clienteUid': null,
      'clienteNome': cliente,
      'clienteTelefone': telCli[cliente] ?? '',
      'servicoId': servIds[serv],
      'servicoNome': servicos[serv].$1,
      'duracaoMin': dur,
      'valor': servicos[serv].$2,
      'profissionalId': profIds[prof],
      'profissionalNome': barbeiros[prof].$1,
      'status': status,
      'confirmado': status == 'agendado' && rnd.nextDouble() < 0.45,
      if (status == 'cancelado') 'canceladoPor': 'cliente',
      'obs': '',
      'origem': rnd.nextBool() ? 'app' : 'balcao',
      'criadoEm': ts(ini.subtract(const Duration(days: 2))),
    }),
      if (ocupa) (c('ocupados').doc(r.id), {'inicio': ts(ini), 'fim': ts(fim), 'profissionalId': profIds[prof], 'clienteUid': null}),
      if (ocupa)
        for (final t in travasDe(profIds[prof], ini, fim))
          (c('travas').doc(t), {'agendamentoId': r.id, 'profissionalId': profIds[prof], 'clienteUid': null}),
    ]);
  }

  // ---------- Agenda de hoje e dos próximos dias ----------
  for (var dia = 0; dia < 7; dia++) {
    final d = hoje.add(Duration(days: dia));
    if (d.weekday == DateTime.sunday || d.weekday == DateTime.monday) continue;
    for (var p = 0; p < profIds.length; p++) {
      var min = 9 * 60 + (p * 30) % 60;
      while (min < 18 * 60) {
        final folgaThiago = dia == 3 && p == 3 && min + 90 > 14 * 60; // tarde bloqueada abaixo
        if (!folgaThiago && rnd.nextDouble() < (dia == 0 ? 0.65 : 0.5)) {
          final s = [0, 0, 1, 2, 2, 3, 4, 5, 6, 7][rnd.nextInt(10)];
          final ini = d.add(Duration(minutes: min));
          final fimS = ini.add(Duration(minutes: servicos[s].$3));
          final sorte = rnd.nextDouble();
          final status = dia == 0 && fimS.isBefore(agora)
              ? (sorte < 0.08 ? 'faltou' : 'concluido')
              : dia == 0 && ini.isBefore(agora)
                  ? 'em_atendimento'
                  : (sorte < 0.06 ? 'cancelado' : 'agendado');
          agendar(ini, p, s, clientes[rnd.nextInt(clientes.length)], status);
          min += servicos[s].$3;
        }
        min += 30;
      }
    }
  }
  // Exemplo de bloqueio: folga do Thiago daqui a 3 dias (tarde)
  final folga = hoje.add(const Duration(days: 3));
  final grupo = c('agendamentos').doc().id;
  final bIni = DateTime(folga.year, folga.month, folga.day, 14);
  final bFim = DateTime(folga.year, folga.month, folga.day, 19);
  final br = c('agendamentos').doc();
  final bDados = <String, dynamic>{
    'data': ts(bIni),
    'fim': ts(bFim),
    'tipo': 'bloqueio',
    'clienteUid': null,
    'clienteNome': 'Agenda bloqueada',
    'clienteTelefone': '',
    'servicoId': '',
    'servicoNome': 'Consulta médica',
    'duracaoMin': 300,
    'valor': 0,
    'profissionalId': profIds[3],
    'profissionalNome': barbeiros[3].$1,
    'status': 'agendado',
    'obs': '',
    'origem': 'bloqueio',
    'grupoBloqueio': grupo,
    'criadoEm': ts(hoje),
  };
  w.grupo([
    (br, bDados),
    (c('ocupados').doc(br.id), {'inicio': ts(bIni), 'fim': ts(bFim), 'profissionalId': profIds[3], 'clienteUid': null}),
    for (final t in travasDe(profIds[3], bIni, bFim)) (c('travas').doc(t), {'agendamentoId': br.id, 'profissionalId': profIds[3], 'clienteUid': null}),
  ]);

  // ---------- Histórico dos últimos 30 dias: O.S. fechadas, caixa e comissões ----------
  const formas = ['Pix', 'Pix', 'Cartão de crédito', 'Cartão de débito', 'Dinheiro'];
  const consumiveis = ['Cerveja long neck', 'Refrigerante lata', 'Café expresso (cápsula)', 'Salgadinho', 'Água mineral', 'Pomada modeladora'];
  var numero = 1001;
  for (var dia = 30; dia >= 1; dia--) {
    final d = hoje.subtract(Duration(days: dia));
    if (d.weekday == DateTime.sunday || d.weekday == DateTime.monday) continue;
    final qtdOs = 7 + rnd.nextInt(6);
    for (var k = 0; k < qtdOs; k++) {
      final p = rnd.nextInt(profIds.length);
      final s = [0, 0, 0, 1, 2, 2, 3, 4, 6, 7][rnd.nextInt(10)];
      final cli = clientes[rnd.nextInt(clientes.length)];
      final quando = d.add(Duration(hours: 9 + rnd.nextInt(9), minutes: rnd.nextBool() ? 0 : 30));
      final forma = formas[rnd.nextInt(formas.length)];
      final itensOs = <Map<String, dynamic>>[
        {
          'tipo': 'servico',
          'nome': servicos[s].$1,
          'valor': servicos[s].$2,
          'qtd': 1,
          'servicoId': servIds[s],
          'profissionalId': profIds[p],
          'profissionalNome': barbeiros[p].$1,
        },
      ];
      if (rnd.nextDouble() < 0.35) {
        final nomeProd = consumiveis[rnd.nextInt(consumiveis.length)];
        final it = itens.firstWhere((e) => e.$1 == nomeProd);
        itensOs.add({'tipo': 'produto', 'nome': nomeProd, 'valor': it.$6, 'qtd': 1, 'estoqueItemId': itemIds[nomeProd]});
      }
      final total = itensOs.fold<double>(0, (a, i) => a + (i['valor'] as double));
      final osRef = c('comandas').doc();
      final lancRef = c('lancamentos').doc();
      w.set(osRef, {
        'numero': numero,
        'clienteNome': cli,
        'clienteUid': null,
        'agendamentoId': null,
        'itens': itensOs,
        'status': 'fechada',
        'profissionalId': profIds[p],
        'profissionalNome': barbeiros[p].$1,
        'subtotal': total,
        'desconto': 0.0,
        'total': total,
        'formaPagamento': forma,
        'fechadaPor': 'demonstracao',
        'criadaEm': ts(quando),
        'fechadaEm': ts(quando.add(const Duration(minutes: 40))),
        'lancamentoId': lancRef.id,
      });
      w.set(lancRef, {
        'tipo': 'receber',
        'descricao': 'O.S. nº $numero — $cli',
        'categoria': 'Serviços',
        'cliente': cli,
        'valor': total,
        'subtotal': total,
        'desconto': 0.0,
        'osNumero': numero,
        'comandaId': osRef.id,
        'profissionalId': profIds[p],
        'profissionalNome': barbeiros[p].$1,
        'itens': [
          for (final i in itensOs)
            {'tipo': i['tipo'], 'nome': i['nome'], 'qtd': 1, 'valorUnit': i['valor'], 'desconto': 0.0, 'total': i['valor'],
             'profissionalNome': str(i['profissionalNome'])},
        ],
        'vencimento': ts(quando),
        'status': 'pago',
        'dataPagamento': ts(quando),
        'formaPagamento': forma,
        'origem': 'comanda',
        'refId': osRef.id,
        'criadoEm': ts(quando),
      });
      final pct = barbeiros[p].$2;
      w.set(c('comissoes').doc(), {
        'profissionalId': profIds[p],
        'profissionalNome': barbeiros[p].$1,
        'descricao': '${servicos[s].$1} — $cli',
        'valorBase': servicos[s].$2,
        'pct': pct,
        'valor': double.parse((servicos[s].$2 * pct / 100).toStringAsFixed(2)),
        'data': ts(quando),
        'comandaId': osRef.id,
        'fechamentoId': null,
      });
      numero++;
    }
    // Vendas de consumíveis direto no caixa (sem O.S.)
    if (rnd.nextDouble() < 0.6) {
      final nomeProd = consumiveis[rnd.nextInt(4)];
      final it = itens.firstWhere((e) => e.$1 == nomeProd);
      final q = 1 + rnd.nextInt(3);
      final quando = d.add(const Duration(hours: 17));
      w.set(c('lancamentos').doc(), {
        'tipo': 'receber',
        'descricao': 'Venda: $q x $nomeProd',
        'categoria': 'Venda de produtos',
        'valor': it.$6 * q,
        'vencimento': ts(quando),
        'status': 'pago',
        'dataPagamento': ts(quando),
        'formaPagamento': 'Pix',
        'origem': 'venda',
        'criadoEm': ts(quando),
      });
    }
  }

  // ---------- Contas a pagar ----------
  void pagar(String desc, String cat, String forn, double valor, DateTime venc, bool pago) {
    w.set(c('lancamentos').doc(), {
      'tipo': 'pagar',
      'descricao': desc,
      'categoria': cat,
      'fornecedor': forn,
      'valor': valor,
      'vencimento': ts(venc),
      'status': pago ? 'pago' : 'aberto',
      'dataPagamento': pago ? ts(venc) : null,
      'formaPagamento': pago ? 'Pix' : null,
      'origem': 'manual',
      'criadoEm': ts(venc.subtract(const Duration(days: 10))),
    });
  }

  final m0 = DateTime(hoje.year, hoje.month, 1);
  final mAnt = DateTime(hoje.year, hoje.month - 1, 1);
  pagar('Aluguel do salão', 'Aluguel', 'Imobiliária Centro', 3200, mAnt.add(const Duration(days: 4)), true);
  pagar('Conta de luz', 'Água / luz / internet', 'Enel', 410.35, mAnt.add(const Duration(days: 9)), true);
  pagar('Internet fibra', 'Água / luz / internet', 'Vivo', 129.90, mAnt.add(const Duration(days: 14)), true);
  pagar('NF 4521 — produtos e bebidas', 'Compra de materiais', 'Distribuidora Barber Shop Ltda', 1185.40,
      hoje.subtract(const Duration(days: 12)), true);
  pagar('Aluguel do salão', 'Aluguel', 'Imobiliária Centro', 3200, m0.add(const Duration(days: 4)), !m0.add(const Duration(days: 4)).isAfter(hoje));
  pagar('Conta de luz', 'Água / luz / internet', 'Enel', 438.20, hoje.add(const Duration(days: 3)), false);
  pagar('Internet fibra', 'Água / luz / internet', 'Vivo', 129.90, hoje.add(const Duration(days: 8)), false);
  pagar('Contador — honorários', 'Outras despesas', 'Escritório Contábil Silva', 450, hoje.add(const Duration(days: 5)), false);
  pagar('Sistema BarberBills Pro', 'Outras despesas', 'BarberBills', precoAssinaturaPro, hoje.add(const Duration(days: 10)), false);

  await w.gravar();
  return numero;
}
