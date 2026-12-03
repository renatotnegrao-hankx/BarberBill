import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'util.dart';

/// Vínculo do barbeiro com uma barbearia. A identidade do barbeiro é o E-MAIL:
/// vinculos/{email}/barbearias/{barbeariaId} = { profissionalId, nome, barbeariaNome, endereco, ativo }.
/// Só o dono da barbearia cria, altera ou remove o vínculo (ao cadastrar o e-mail do barbeiro na equipe).
/// Um mesmo e-mail pode estar em várias barbearias: o barbeiro vê tudo numa agenda só,
/// e cada barbearia continua vendo apenas os próprios dados.
class Vinculo {
  final String barbeariaId;
  final String barbeariaNome;
  final String endereco;
  final String profissionalId;
  final String nome;
  final bool ativo;
  const Vinculo({
    required this.barbeariaId,
    required this.barbeariaNome,
    required this.endereco,
    required this.profissionalId,
    required this.nome,
    this.ativo = true,
  });

  factory Vinculo.de(String bid, Map<String, dynamic> m) => Vinculo(
        barbeariaId: bid,
        barbeariaNome: str(m['barbeariaNome']).isEmpty ? 'Barbearia' : str(m['barbeariaNome']),
        endereco: str(m['endereco']),
        profissionalId: str(m['profissionalId']),
        nome: str(m['nome']),
        ativo: m['ativo'] != false,
      );

  DocumentReference<Map<String, dynamic>> get barbearia => db.collection('barbearias').doc(barbeariaId);
  CollectionReference<Map<String, dynamic>> colecao(String nome) => barbearia.collection(nome);
}

String emailAtual() => str(auth.currentUser?.email).toLowerCase();

CollectionReference<Map<String, dynamic>> vinculosDe(String email) => db.collection('vinculos').doc(email.toLowerCase()).collection('barbearias');

/// Vínculos ativos do barbeiro logado (inclui o vínculo antigo gravado no perfil, de antes desta versão).
Stream<List<Vinculo>> meusVinculos() {
  final email = emailAtual();
  final uid = auth.currentUser?.uid;
  if (email.isEmpty || uid == null) return Stream.value(const []);
  final ctl = StreamController<List<Vinculo>>();
  List<Vinculo> novos = [];
  Vinculo? antigo;
  var temNovos = false;
  void emitir() {
    if (!temNovos) return;
    final l = [...novos];
    if (antigo != null && !l.any((v) => v.barbeariaId == antigo!.barbeariaId)) l.add(antigo!);
    l.sort((a, b) => a.barbeariaNome.compareTo(b.barbeariaNome));
    ctl.add(l.where((v) => v.ativo && v.profissionalId.isNotEmpty).toList());
  }

  final s1 = vinculosDe(email).snapshots().listen((q) {
    novos = [for (final d in q.docs) Vinculo.de(d.id, d.data())];
    temNovos = true;
    emitir();
  }, onError: (e) {
    temNovos = true;
    emitir();
  });
  final s2 = db.collection('users').doc(uid).snapshots().listen((d) async {
    final m = d.data() ?? {};
    if (m['role'] == 'barbeiro' && str(m['barbeariaId']).isNotEmpty && str(m['profissionalId']).isNotEmpty) {
      final b = (await db.collection('barbearias').doc(str(m['barbeariaId'])).get()).data() ?? {};
      antigo = Vinculo(
        barbeariaId: str(m['barbeariaId']),
        barbeariaNome: str(b['nome']),
        endereco: str(b['endereco']),
        profissionalId: str(m['profissionalId']),
        nome: str(m['nome']),
      );
    } else {
      antigo = null;
    }
    emitir();
  }, onError: (_) {});
  ctl.onCancel = () {
    s1.cancel();
    s2.cancel();
  };
  return ctl.stream;
}

/// Grava (ou remove) o vínculo do e-mail do profissional com a barbearia atual. Usado pelo dono.
Future<void> gravarVinculo({
  required String profissionalId,
  required String nome,
  required String emailNovo,
  required String emailAntigo,
  required bool ativo,
  required String barbeariaNome,
  required String endereco,
}) async {
  final novo = emailNovo.trim().toLowerCase();
  final velho = emailAntigo.trim().toLowerCase();
  if (velho.isNotEmpty && velho != novo) {
    await vinculosDe(velho).doc(barbeariaId).delete().catchError((_) {});
    // convite da versão anterior (um e-mail = uma barbearia)
    await convitesRef.doc(velho).delete().catchError((_) {});
  }
  if (novo.isEmpty) return;
  await vinculosDe(novo).doc(barbeariaId).set({
    'barbeariaId': barbeariaId,
    'barbeariaNome': barbeariaNome,
    'endereco': endereco,
    'profissionalId': profissionalId,
    'nome': nome,
    'ativo': ativo,
    'em': FieldValue.serverTimestamp(),
  });
}

/// O dono abre o app: garante que todo profissional com e-mail tem o vínculo (migração segura, sem apagar nada).
Future<void> sincronizarVinculos({required String barbeariaNome, required String endereco}) async {
  try {
    final profs = (await col('profissionais').get()).docs;
    for (final p in profs) {
      final email = str(p.data()['email']).toLowerCase();
      if (email.isEmpty) continue;
      final ref = vinculosDe(email).doc(barbeariaId);
      final atual = (await ref.get()).data();
      final ativo = p.data()['ativo'] != false;
      if (atual != null &&
          atual['profissionalId'] == p.id &&
          atual['ativo'] == ativo &&
          atual['barbeariaNome'] == barbeariaNome &&
          atual['nome'] == str(p.data()['nome'])) {
        continue;
      }
      await ref.set({
        'barbeariaId': barbeariaId,
        'barbeariaNome': barbeariaNome,
        'endereco': endereco,
        'profissionalId': p.id,
        'nome': str(p.data()['nome']),
        'ativo': ativo,
        'em': FieldValue.serverTimestamp(),
      });
    }
  } catch (_) {
    // sem permissão (ex.: teste vencido) ou sem internet: tenta de novo na próxima abertura
  }
}
