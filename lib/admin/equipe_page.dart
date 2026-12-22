import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../core/config.dart';
import '../core/planos.dart';
import '../core/vinculos.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Equipe terceirizada: cadastro com % de comissão, fechamento e histórico.
class EquipePage extends StatelessWidget {
  const EquipePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 3,
      child: Column(children: [
        TabBar(tabs: [Tab(text: 'Profissionais'), Tab(text: 'Fechamento'), Tab(text: 'Histórico')]),
        Expanded(child: TabBarView(children: [_Profissionais(), FechamentoAbertas(), FechamentoHistorico()])),
      ]),
    );
  }
}

class _Profissionais extends StatelessWidget {
  const _Profissionais();

  /// Exclui o barbeiro: tira o acesso dele ao app desta barbearia. Não deixa excluir se ainda
  /// houver atendimentos marcados (remarque ou cancele antes, ou só desative o barbeiro).
  Future<void> _excluir(BuildContext context, Doc d) async {
    final m = d.data();
    final nome = str(m['nome']);
    final futuros = (await col('agendamentos')
            .where('profissionalId', isEqualTo: d.id)
            .where('data', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime.now()))
            .get())
        .docs
        .where((a) => a.data()['status'] == 'agendado' && a.data()['tipo'] != 'bloqueio')
        .length;
    if (!context.mounted) return;
    if (futuros > 0) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Não dá para excluir $nome agora'),
          content: Text('$nome ainda tem $futuros atendimento(s) marcado(s). Remarque ou cancele na Agenda antes de excluir. '
              'Se só quer que ele pare de atender, edite e desligue "Ativo".'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendi'))],
        ),
      );
      return;
    }
    if (!await confirmar(
        context,
        'Excluir o barbeiro "$nome"?\n\nEle perde o acesso ao app desta barbearia. '
        'Atendimentos, comandas e comissões já feitos continuam no histórico.',
        ok: 'Excluir')) {
      return;
    }
    try {
      final cfg = ConfigScope.of(context);
      await gravarVinculo(
        profissionalId: d.id,
        nome: nome,
        emailNovo: '',
        emailAntigo: str(m['email']),
        ativo: false,
        barbeariaNome: cfg.nome,
        endereco: cfg.endereco,
      );
      await d.reference.delete();
      if (context.mounted) aviso(context, 'Barbeiro excluído.');
    } catch (e) {
      if (context.mounted) aviso(context, 'Não foi possível excluir: $e');
    }
  }

  Future<void> _form(BuildContext context, [Doc? d]) async {
    final m = d?.data() ?? {};
    final nome = TextEditingController(text: str(m['nome']));
    final tel = TextEditingController(text: str(m['telefone']));
    final espec = TextEditingController(text: str(m['especialidade']));
    final doc = TextEditingController(text: str(m['documento']));
    final pix = TextEditingController(text: str(m['pix']));
    final pct = TextEditingController(text: m['comissaoPct'] == null ? '50' : fmtNum(toDouble(m['comissaoPct'])));
    final pctPacote = TextEditingController(text: m['comissaoPacotePct'] == null ? '' : fmtNum(toDouble(m['comissaoPacotePct'])));
    final valorPacote = TextEditingController(text: m['comissaoPacoteValor'] == null ? '' : fmtNum(toDouble(m['comissaoPacoteValor'])));
    final email = TextEditingController(text: str(m['email']));
    final emailAntigo = str(m['email']);
    final nomeBarbearia = ConfigScope.of(context).nome;
    final enderecoBarbearia = ConfigScope.of(context).endereco;
    bool ativo = m['ativo'] != false;
    String foto = str(m['fotoB64']);
    Future<void> escolher(ImageSource origem, void Function(void Function()) setS) async {
      final img = await ImagePicker().pickImage(source: origem, maxWidth: 480, maxHeight: 480, imageQuality: 85);
      if (img == null) return;
      final bytes = await img.readAsBytes();
      if (bytes.length > 300 * 1024) {
        if (context.mounted) aviso(context, 'Foto muito grande. Tente outra.');
        return;
      }
      setS(() => foto = base64Encode(bytes));
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(d == null ? 'Novo profissional' : 'Editar profissional'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AvatarProf({'nome': nome.text, 'fotoB64': foto}, raio: 44),
              const SizedBox(height: 6),
              Wrap(alignment: WrapAlignment.center, spacing: 4, children: [
                TextButton.icon(
                  onPressed: () => escolher(ImageSource.gallery, setS),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Galeria'),
                ),
                TextButton.icon(
                  onPressed: () => escolher(ImageSource.camera, setS),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Câmera'),
                ),
                if (foto.isNotEmpty)
                  TextButton(onPressed: () => setS(() => foto = ''), child: const Text('Remover', style: TextStyle(color: Colors.redAccent))),
              ]),
              espaco,
              TextField(controller: nome, textCapitalization: TextCapitalization.words, decoration: rotulo('Nome')),
              espaco,
              TextField(
                controller: espec,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 40,
                decoration: rotulo('Especialidade (aparece para o cliente)').copyWith(hintText: 'Ex.: Especialista em corte, Degradê e barboterapia'),
              ),
              TextField(controller: tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone')),
              espaco,
              TextField(controller: doc, decoration: rotulo('CPF / CNPJ (MEI)')),
              espaco,
              TextField(controller: pix, decoration: rotulo('Chave Pix')),
              espaco,
              TextField(controller: pct, keyboardType: tecladoValor, decoration: rotulo('Comissão em serviços avulsos (%)', ajuda: 'Percentual sobre o valor do serviço pago na hora')),
              espaco,
              TextField(
                controller: pctPacote,
                keyboardType: tecladoValor,
                decoration: rotulo('Comissão em serviços de pacote (%)',
                    ajuda: 'Sobre o valor do crédito usado (preço do pacote ÷ créditos). Em branco = mesmo % dos avulsos.'),
              ),
              espaco,
              TextField(
                controller: valorPacote,
                keyboardType: tecladoValor,
                decoration: rotulo('Ou valor fixo por serviço de pacote (R\$)',
                    ajuda: 'Se preenchido, vale no lugar do %: cada serviço feito com crédito gera esse valor de comissão.'),
              ),
              espaco,
              TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                decoration: rotulo('E-mail de acesso ao app (opcional)',
                    ajuda: 'O barbeiro cria a conta no BarberBills Pro com este e-mail e vê só a agenda e as comissões dele. Apague para tirar o acesso.'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ativo'),
                value: ativo,
                onChanged: (v) => setS(() => ativo = v),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (ok != true || nome.text.trim().isEmpty) return;
    final dados = {
      'nome': nome.text.trim(),
      'especialidade': espec.text.trim(),
      'telefone': tel.text.trim(),
      'documento': doc.text.trim(),
      'pix': pix.text.trim(),
      'comissaoPct': parseNum(pct.text),
      'comissaoPacotePct': pctPacote.text.trim().isEmpty ? null : parseNum(pctPacote.text),
      'comissaoPacoteValor': valorPacote.text.trim().isEmpty ? null : parseNum(valorPacote.text),
      'ativo': ativo,
      'fotoB64': foto,
    };
    final pctNum = parseNum(pct.text);
    if (nome.text.trim().isEmpty) {
      if (context.mounted) aviso(context, 'Informe o nome.');
      return;
    }
    if (pctNum < 0 || pctNum > 100) {
      if (context.mounted) aviso(context, 'A comissão deve ficar entre 0 e 100%.');
      return;
    }
    final novoEmail = email.text.trim().toLowerCase();
    if (novoEmail.isNotEmpty && !novoEmail.contains('@')) {
      if (context.mounted) aviso(context, 'E-mail de acesso inválido.');
      return;
    }
    dados['email'] = novoEmail;
    final ref = d?.reference ?? col('profissionais').doc();
    // Limite de barbeiros do plano (o mesmo barbeiro/e-mail conta uma vez só)
    if (ativo && (d == null || m['ativo'] == false) && context.mounted) {
      final cfg = ConfigScope.of(context);
      final limite = limiteBarbeiros(cfg);
      final todos = (await col('profissionais').get()).docs.where((p) => p.id != ref.id).map((p) => p.data()).toList();
      if (contarBarbeiros([...todos, dados]) > limite) {
        if (context.mounted) {
          aviso(context, 'Seu plano (${nomePlanoBarbearia(cfg)}) permite até $limite barbeiro(s) ativo(s). '
              'Mude de plano em Assinatura para cadastrar mais.');
        }
        return;
      }
    }
    // 1º grava o barbeiro (as regras só liberam o acesso ao app de um barbeiro que já existe)
    try {
      if (d == null) {
        dados['criadoEm'] = FieldValue.serverTimestamp();
        await ref.set(dados);
      } else {
        await ref.update(dados);
      }
    } catch (e) {
      if (context.mounted) aviso(context, 'Não foi possível salvar o barbeiro: $e');
      return;
    }
    try {
      // 2º libera ou retira o acesso do barbeiro ao app (o e-mail pode estar em várias barbearias)
      await gravarVinculo(
        profissionalId: ref.id,
        nome: nome.text.trim(),
        emailNovo: novoEmail,
        emailAntigo: emailAntigo,
        ativo: ativo,
        barbeariaNome: nomeBarbearia,
        endereco: enderecoBarbearia,
      );
    } catch (e) {
      if (context.mounted) {
        aviso(context, 'Barbeiro salvo, mas o acesso ao app não foi liberado ($e). Abra o barbeiro e toque em Salvar de novo.');
      }
      return;
    }
    if ((novoEmail.isEmpty || novoEmail == emailAntigo) && context.mounted) {
      aviso(context, d == null ? 'Barbeiro cadastrado.' : 'Barbeiro atualizado.');
    }
    if (novoEmail.isNotEmpty && novoEmail != emailAntigo && context.mounted) {
      aviso(context, 'Acesso liberado! Peça para ${nome.text.trim()} instalar o BarberBills Pro e criar a conta com $novoEmail.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'novoProf',
        icon: const Icon(Icons.person_add),
        label: const Text('Profissional'),
        onPressed: () => _form(context),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: col('profissionais').orderBy('nome').snapshots(),
        builder: (c, s) {
          if (s.hasError) return ErroTela(s.error);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs;
          if (docs.isEmpty) return const Vazio('Cadastre os barbeiros terceirizados e a comissão de cada um.', icone: Icons.badge);
          return ListView(padding: const EdgeInsets.only(bottom: 90, top: 6), children: [
            for (final d in docs)
              Card(
                child: ListTile(
                  leading: AvatarProf(d.data(), raio: 22),
                  title: Text(str(d.data()['nome'])),
                  subtitle: Text('Comissão: ${fmtNum(toDouble(d.data()['comissaoPct']))}% avulsos • '
                      '${d.data()['comissaoPacoteValor'] != null ? '${brl(toDouble(d.data()['comissaoPacoteValor']))} por serviço de pacote' : (d.data()['comissaoPacotePct'] == null ? 'mesmo % em pacotes' : '${fmtNum(toDouble(d.data()['comissaoPacotePct']))}% em pacotes')}'
                      '${str(d.data()['pix']).isEmpty ? '' : ' • Pix: ${d.data()['pix']}'}'
                      '${d.data()['ativo'] == false ? ' • INATIVO' : ''}'
                      '${str(d.data()['email']).isEmpty ? '' : '\nAcesso ao app: ${d.data()['email']}'}'),
                  trailing: MenuCadastro(
                    nome: str(d.data()['nome']),
                    onEditar: () => _form(context, d),
                    onExcluir: () => _excluir(context, d),
                  ),
                  onTap: () => _form(context, d),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('Toque no barbeiro para editar nome, foto, telefone, Pix, comissão e acesso ao app (ou use ⋮ para excluir). '
                  'A nova comissão vale para os próximos atendimentos; os já lançados não mudam.',
                  style: TextStyle(color: textoSuave, fontSize: 12)),
            ),
          ]);
        },
      ),
    );
  }
}

/// Fechamento de comissões (menu Financeiro): uma obrigação por barbeiro e período, com o detalhe guardado.
class FechamentoComissoesPage extends StatelessWidget {
  const FechamentoComissoesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 2,
      child: Column(children: [
        TabBar(tabs: [Tab(text: 'A fechar'), Tab(text: 'Fechamentos e pagamentos')]),
        Expanded(child: TabBarView(children: [FechamentoAbertas(), FechamentoHistorico()])),
      ]),
    );
  }
}

String _origemComissao(Map<String, dynamic> m) => switch (str(m['origem'])) {
      'pacote' => 'Pacote',
      'gorjeta' => 'Gorjeta',
      'produto' => 'Produto',
      _ => 'Serviço',
    };

/// Comissões ainda não fechadas, agrupadas por barbeiro (serviços avulsos + pacotes + gorjetas juntos).
class FechamentoAbertas extends StatefulWidget {
  const FechamentoAbertas({super.key});
  @override
  State<FechamentoAbertas> createState() => _FechamentoAbertasState();
}

class _FechamentoAbertasState extends State<FechamentoAbertas> {
  DateTime _ini = inicioMes(DateTime.now());
  DateTime _fim = inicioDia(DateTime.now());
  DateTime _venc = inicioDia(DateTime.now());
  final Set<String> _abertos = {};
  String? _salvando;

  /// Fecha numa transação: cada comissão é relida e só entra se ainda não estiver em nenhum fechamento.
  /// Assim duas telas abertas (ou dois cliques) nunca fecham a mesma comissão duas vezes.
  Future<void> _fechar(String profId, String nome, List<Doc> itens) async {
    final total = r2(itens.fold<double>(0, (a, d) => a + toDouble(d.data()['valor'])));
    if (itens.isEmpty) return;
    if (total <= 0) {
      aviso(context, 'O total das comissões de $nome no período é ${brl(total)} — nada a pagar.');
      return;
    }
    final ok = await confirmar(
      context,
      'Fechar ${itens.length} comissão(ões) de $nome (${fmtData(_ini)} a ${fmtData(_fim)}) no total de ${brl(total)}?\n\n'
      'Vira UMA conta a pagar em Contas a Pagar, com vencimento em ${fmtData(_venc)}. O detalhe de cada comissão fica guardado no fechamento.',
      ok: 'Fechar e lançar',
    );
    if (!ok || !mounted) return;
    setState(() => _salvando = profId);
    try {
      final fech = col('fechamentos').doc();
      final lanc = col('lancamentos').doc('fech_${fech.id}');
      final usuario = str(auth.currentUser?.email);
      final n = await db.runTransaction<int>((t) async {
        final atuais = <DocumentSnapshot<Map<String, dynamic>>>[];
        for (final d in itens) {
          atuais.add(await t.get(d.reference));
        }
        final livres = atuais.where((x) => x.exists && x.data()!['fechamentoId'] == null && x.data()!['profissionalId'] == profId).toList();
        if (livres.length != itens.length) {
          throw Exception('Algumas comissões já entraram em outro fechamento. A lista foi atualizada; confira e feche de novo.');
        }
        double soma(bool Function(Map<String, dynamic>) f) => r2(livres.where((x) => f(x.data()!)).fold<double>(0, (a, x) => a + toDouble(x.data()!['valor'])));
        final valor = soma((_) => true);
        final bruto = r2(livres.fold<double>(0, (a, x) => a + toDouble(x.data()!['valorBase'])));
        t.set(fech, {
          'profissionalId': profId,
          'profissionalNome': nome,
          'periodoIni': Timestamp.fromDate(_ini),
          'periodoFim': Timestamp.fromDate(_fim),
          'qtdAtendimentos': livres.length,
          'qtdPacote': livres.where((x) => x.data()!['origem'] == 'pacote').length,
          'valorServicos': bruto,
          'valorComissao': valor,
          'valorPacote': soma((m) => m['origem'] == 'pacote'),
          'valorAvulso': soma((m) => m['origem'] != 'pacote'),
          'comissaoIds': [for (final x in livres) x.id],
          'lancamentoId': lanc.id,
          'vencimento': Timestamp.fromDate(_venc),
          'pagoEm': null,
          'criadoPor': usuario,
          'criadoEm': FieldValue.serverTimestamp(),
        });
        t.set(lanc, {
          'tipo': 'pagar',
          'descricao': 'Comissão $nome (${fmtData(_ini)} a ${fmtData(_fim)})',
          'categoria': 'Comissões de terceiros',
          'fornecedor': nome,
          'profissionalId': profId,
          'valor': valor,
          'valorAvulso': soma((m) => m['origem'] != 'pacote'),
          'valorPacote': soma((m) => m['origem'] == 'pacote'),
          'vencimento': Timestamp.fromDate(_venc),
          'status': 'aberto',
          'dataPagamento': null,
          'origem': 'fechamento',
          'refId': fech.id,
          'criadoPor': usuario,
          'criadoEm': FieldValue.serverTimestamp(),
        });
        for (final x in livres) {
          t.update(x.reference, {'fechamentoId': fech.id});
        }
        return livres.length;
      });
      if (mounted) aviso(context, 'Fechamento de $nome feito: $n comissão(ões), ${brl(total)} em Contas a Pagar.');
    } catch (e) {
      if (mounted) aviso(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _salvando = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final limite = _fim.add(const Duration(days: 1));
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('comissoes').where('fechamentoId', isNull: true).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        bool noPeriodo(Doc d) {
          final dt = toDate(d.data()['data']);
          return dt != null && !dt.isBefore(_ini) && dt.isBefore(limite);
        }

        final abertas = s.data!.docs.where((d) => str(d.data()['profissionalId']).isNotEmpty).toList();
        final antes = abertas.where((d) => (toDate(d.data()['data']) ?? DateTime.now()).isBefore(_ini)).toList();
        final porProf = <String, List<Doc>>{};
        for (final d in abertas.where(noPeriodo)) {
          porProf.putIfAbsent(str(d.data()['profissionalId']), () => []).add(d);
        }
        for (final l in porProf.values) {
          l.sort((a, b) => (toDate(a.data()['data']) ?? DateTime(2000)).compareTo(toDate(b.data()['data']) ?? DateTime(2000)));
        }
        final ordem = porProf.keys.toList()
          ..sort((a, b) => str(porProf[a]!.first.data()['profissionalNome']).compareTo(str(porProf[b]!.first.data()['profissionalNome'])));
        final totalGeral = r2(porProf.values.expand((l) => l).fold<double>(0, (a, d) => a + toDouble(d.data()['valor'])));

        Widget cartao(String pid) {
          final itens = porProf[pid]!;
          final nome = str(itens.first.data()['profissionalNome']);
          double soma(bool Function(Map<String, dynamic>) f) => r2(itens.where((d) => f(d.data())).fold<double>(0, (a, d) => a + toDouble(d.data()['valor'])));
          final total = soma((_) => true);
          final pac = soma((m) => m['origem'] == 'pacote');
          final aberto = _abertos.contains(pid);
          return Card(
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ListTile(
                leading: AvatarProf({'nome': nome}, raio: 20),
                title: Text(nome, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${itens.length} comissão(ões) • serviços ${brl(r2(total - pac))} • pacotes ${brl(pac)}'),
                trailing: Text(brl(total), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                onTap: () => setState(() => aberto ? _abertos.remove(pid) : _abertos.add(pid)),
              ),
              if (aberto)
                for (final d in itens)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text(str(d.data()['descricao']), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${fmtDataHora(toDate(d.data()['data'])!)} • ${_origemComissao(d.data())} • '
                        'base ${brl(toDouble(d.data()['valorBase']))} • ${fmtNum(toDouble(d.data()['pct']))}%'),
                    trailing: Text(brl(toDouble(d.data()['valor'])), style: TextStyle(color: toDouble(d.data()['valor']) < 0 ? vermelho : null)),
                  ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Row(children: [
                  TextButton(
                    onPressed: () => setState(() => aberto ? _abertos.remove(pid) : _abertos.add(pid)),
                    child: Text(aberto ? 'Esconder detalhes' : 'Ver detalhes'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _salvando != null ? null : () => _fechar(pid, nome, itens),
                    icon: _salvando == pid ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock, size: 18),
                    label: const Text('Fechar e lançar'),
                  ),
                ]),
              ),
            ]),
          );
        }

        return ListView(padding: const EdgeInsets.only(bottom: 30), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              SizedBox(width: 170, child: CampoData(rotulo: 'De', data: _ini, onChanged: (d) => setState(() => _ini = inicioDia(d)))),
              SizedBox(width: 170, child: CampoData(rotulo: 'Até', data: _fim, onChanged: (d) => setState(() => _fim = inicioDia(d)))),
              SizedBox(width: 210, child: CampoData(rotulo: 'Vencimento do pagamento', data: _venc, onChanged: (d) => setState(() => _venc = inicioDia(d)))),
            ]),
          ),
          if (antes.isNotEmpty)
            Card(
              color: tintAmarelo,
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: ListTile(
                leading: const Icon(Icons.warning_amber, color: laranja),
                title: Text('${antes.length} comissão(ões) em aberto de antes de ${fmtData(_ini)}'),
                subtitle: const Text('Toque para incluir no período.'),
                onTap: () => setState(() => _ini = inicioDia(antes.map((d) => toDate(d.data()['data']) ?? _ini).reduce((a, b) => a.isBefore(b) ? a : b))),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Indicador(titulo: 'Total a fechar no período (${ordem.length} barbeiro(s))', valor: brl(totalGeral), icone: Icons.payments),
          ),
          if (ordem.isEmpty) const Vazio('Nenhuma comissão em aberto neste período.', icone: Icons.task_alt),
          for (final pid in ordem) cartao(pid),
        ]);
      },
    );
  }
}

/// Fechamentos feitos (nunca apagados): pagos e pendentes, com o detalhe das comissões de cada um.
class FechamentoHistorico extends StatefulWidget {
  const FechamentoHistorico({super.key});
  @override
  State<FechamentoHistorico> createState() => _FechamentoHistoricoState();
}

class _FechamentoHistoricoState extends State<FechamentoHistorico> {
  String? _aberto;
  String _filtro = 'todos';

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('fechamentos').orderBy('criadoEm', descending: true).limit(200).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs.where((d) {
          final pago = d.data()['pagoEm'] != null;
          return _filtro == 'todos' || (_filtro == 'pagos') == pago;
        }).toList();
        return ListView(padding: const EdgeInsets.only(bottom: 30), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Wrap(spacing: 6, children: [
              for (final f in const [('todos', 'Todos'), ('pendentes', 'A pagar'), ('pagos', 'Pagos')])
                ChoiceChip(label: Text(f.$2), selected: _filtro == f.$1, onSelected: (_) => setState(() => _filtro = f.$1)),
            ]),
          ),
          if (docs.isEmpty) const Vazio('Nenhum fechamento aqui.', icone: Icons.history),
          for (final d in docs) _linha(d),
        ]);
      },
    );
  }

  Widget _linha(Doc d) {
    final m = d.data();
    final pago = m['pagoEm'] != null;
    final aberto = _aberto == d.id;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          onTap: () => setState(() => _aberto = aberto ? null : d.id),
          title: Text(str(m['profissionalNome']), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${fmtData(toDate(m['periodoIni']) ?? DateTime.now())} a ${fmtData(toDate(m['periodoFim']) ?? DateTime.now())}'
              ' • ${toInt(m['qtdAtendimentos'])} comissão(ões)'
              '${m['valorPacote'] != null ? ' • pacotes ${brl(toDouble(m['valorPacote']))}' : ''}'
              '\n${pago ? 'Pago em ${fmtData(toDate(m['pagoEm'])!)}' : 'A pagar${toDate(m['vencimento']) != null ? ' — vence ${fmtData(toDate(m['vencimento'])!)}' : ''}'}'),
          isThreeLine: true,
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(brl(toDouble(m['valorComissao'])), style: const TextStyle(fontWeight: FontWeight.w900)),
            Text(pago ? 'Pago' : 'A pagar', style: TextStyle(color: pago ? verdeOk : laranja, fontWeight: FontWeight.w700, fontSize: 12)),
          ]),
        ),
        if (aberto)
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: col('comissoes').where('fechamentoId', isEqualTo: d.id).snapshots(),
            builder: (c, s) {
              final l = (s.data?.docs ?? <Doc>[])
                ..sort((a, b) => (toDate(a.data()['data']) ?? DateTime(2000)).compareTo(toDate(b.data()['data']) ?? DateTime(2000)));
              if (!s.hasData) return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
              return Column(children: [
                for (final x in l)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text(str(x.data()['descricao']), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${fmtDataHora(toDate(x.data()['data'])!)} • ${_origemComissao(x.data())} • ${fmtNum(toDouble(x.data()['pct']))}%'),
                    trailing: Text(brl(toDouble(x.data()['valor']))),
                  ),
                const SizedBox(height: 6),
              ]);
            },
          ),
      ]),
    );
  }
}
