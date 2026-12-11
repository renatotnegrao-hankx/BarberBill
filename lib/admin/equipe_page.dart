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
        Expanded(child: TabBarView(children: [_Profissionais(), _Fechamento(), _Historico()])),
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
      final img = await ImagePicker().pickImage(source: origem, maxWidth: 320, maxHeight: 320, imageQuality: 80);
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
      aviso(context, 'Barbeiro salvo.');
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
                      ''),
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
              child: Text('Toque no barbeiro para editar nome, foto, telefone, Pix e comissão (ou use ⋮ para excluir). '
                  'A nova comissão vale para os próximos atendimentos; os já lançados não mudam.',
                  style: TextStyle(color: textoSuave, fontSize: 12)),
            ),
          ]);
        },
      ),
    );
  }
}

class _Fechamento extends StatefulWidget {
  const _Fechamento();
  @override
  State<_Fechamento> createState() => _FechamentoState();
}

class _FechamentoState extends State<_Fechamento> {
  String? _profId;
  DateTime _ini = inicioMes(DateTime.now());
  DateTime _fim = inicioDia(DateTime.now());
  DateTime _venc = inicioDia(DateTime.now());
  bool _salvando = false;

  Future<void> _fechar(Doc prof, List<Doc> itens, double total) async {
    if (itens.isEmpty) return;
    final ok = await confirmar(
      context,
      'Fechar ${itens.length} atendimento(s) de ${prof.data()['nome']} no total de ${brl(total)}?\n\n'
      'Será lançado automaticamente em Contas a Pagar com vencimento em ${fmtData(_venc)}.',
      ok: 'Fechar e lançar',
    );
    if (!ok) return;
    setState(() => _salvando = true);
    try {
      final batch = db.batch();
      final fech = col('fechamentos').doc();
      final lanc = col('lancamentos').doc();
      final bruto = itens.fold<double>(0, (a, d) => a + toDouble(d.data()['valorBase']));
      batch.set(fech, {
        'profissionalId': prof.id,
        'profissionalNome': prof.data()['nome'],
        'periodoIni': Timestamp.fromDate(_ini),
        'periodoFim': Timestamp.fromDate(_fim),
        'qtdAtendimentos': itens.length,
        'valorServicos': bruto,
        'valorComissao': total,
        'lancamentoId': lanc.id,
        'criadoEm': FieldValue.serverTimestamp(),
      });
      batch.set(lanc, {
        'tipo': 'pagar',
        'descricao': 'Comissão ${prof.data()['nome']} (${fmtData(_ini)} a ${fmtData(_fim)})',
        'categoria': 'Comissões de terceiros',
        'fornecedor': prof.data()['nome'],
        'valor': total,
        'vencimento': Timestamp.fromDate(_venc),
        'status': 'aberto',
        'dataPagamento': null,
        'origem': 'fechamento',
        'refId': fech.id,
        'criadoEm': FieldValue.serverTimestamp(),
      });
      for (final d in itens) {
        batch.update(d.reference, {'fechamentoId': fech.id});
      }
      await batch.commit();
      if (mounted) aviso(context, 'Fechamento feito e lançado em Contas a Pagar.');
    } catch (e) {
      if (mounted) aviso(context, 'Erro: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('profissionais').orderBy('nome').snapshots(),
      builder: (c, ps) {
        final profs = ps.data?.docs ?? <Doc>[];
        return ListView(padding: paddingFormulario(context), children: [
          DropdownButtonFormField<String>(
            initialValue: _profId,
            isExpanded: true,
            decoration: rotulo('Profissional'),
            items: [for (final p in profs) DropdownMenuItem(value: p.id, child: Text(str(p.data()['nome'])))],
            onChanged: (v) => setState(() => _profId = v),
          ),
          espaco,
          Row(children: [
            Expanded(child: CampoData(rotulo: 'De', data: _ini, onChanged: (d) => setState(() => _ini = inicioDia(d)))),
            const SizedBox(width: 8),
            Expanded(child: CampoData(rotulo: 'Até', data: _fim, onChanged: (d) => setState(() => _fim = inicioDia(d)))),
          ]),
          espaco,
          CampoData(rotulo: 'Vencimento do pagamento', data: _venc, onChanged: (d) => setState(() => _venc = inicioDia(d))),
          espaco,
          if (_profId == null)
            const Vazio('Escolha o profissional para ver as comissões em aberto.', icone: Icons.payments)
          else
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: col('comissoes').where('profissionalId', isEqualTo: _profId).snapshots(),
              builder: (c, s) {
                if (s.hasError) return ErroTela(s.error);
                if (!s.hasData) return const Center(child: CircularProgressIndicator());
                final limite = _fim.add(const Duration(days: 1));
                final itens = s.data!.docs.where((d) {
                  final m = d.data();
                  final dt = toDate(m['data']);
                  return (m['fechamentoId'] == null) &&
                      dt != null &&
                      !dt.isBefore(_ini) &&
                      dt.isBefore(limite);
                }).toList()
                  ..sort((a, b) => toDate(a.data()['data'])!.compareTo(toDate(b.data()['data'])!));
                final total = itens.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
                // comissões de serviço de pacote: já nascem em Contas a Pagar (uma por crédito usado), fora do fechamento
                final dePacote = s.data!.docs.where((d) {
                  final m = d.data();
                  final dt = toDate(m['data']);
                  return m['origem'] == 'pacote' && dt != null && !dt.isBefore(_ini) && dt.isBefore(limite);
                }).toList()
                  ..sort((a, b) => toDate(a.data()['data'])!.compareTo(toDate(b.data()['data'])!));
                final totalPacote = dePacote.fold<double>(0, (a, d) => a + toDouble(d.data()['valor']));
                final prof = primeiroOuNulo(profs.where((p) => p.id == _profId));
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Indicador(titulo: 'Comissão a pagar (${itens.length} itens)', valor: brl(total), icone: Icons.payments),
                  for (final d in itens)
                    ListTile(
                      dense: true,
                      title: Text('${fmtDataHora(toDate(d.data()['data'])!)} • ${d.data()['descricao']}'),
                      subtitle: Text('Base ${brl(toDouble(d.data()['valorBase']))} • ${fmtNum(toDouble(d.data()['pct']))}%'),
                      trailing: Text(brl(toDouble(d.data()['valor']))),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: (_salvando || itens.isEmpty || prof == null) ? null : () => _fechar(prof, itens, total),
                    icon: const Icon(Icons.lock),
                    label: const Text('Fechar e lançar em Contas a Pagar'),
                  ),
                  if (dePacote.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Indicador(titulo: 'Comissão de pacotes no período (${dePacote.length})', valor: brl(totalPacote), icone: Icons.card_giftcard),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text('Já lançadas em Contas a Pagar, uma por crédito usado (não entram no fechamento acima).',
                          style: TextStyle(color: textoSuave, fontSize: 12)),
                    ),
                    for (final d in dePacote)
                      ListTile(
                        dense: true,
                        title: Text('${fmtDataHora(toDate(d.data()['data'])!)} • ${d.data()['descricao']}'),
                        subtitle: Text('Crédito ${brl(toDouble(d.data()['valorBase']))} • ${fmtNum(toDouble(d.data()['pct']))}%'),
                        trailing: Text(brl(toDouble(d.data()['valor']))),
                      ),
                  ],
                ]);
              },
            ),
        ]);
      },
    );
  }
}

class _Historico extends StatelessWidget {
  const _Historico();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: col('fechamentos').orderBy('criadoEm', descending: true).limit(100).snapshots(),
      builder: (c, s) {
        if (s.hasError) return ErroTela(s.error);
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs;
        if (docs.isEmpty) return const Vazio('Nenhum fechamento ainda.', icone: Icons.history);
        return ListView(children: [
          for (final d in docs)
            Card(
              child: ListTile(
                title: Text(str(d.data()['profissionalNome'])),
                subtitle: Text('${fmtData(toDate(d.data()['periodoIni'])!)} a ${fmtData(toDate(d.data()['periodoFim'])!)}'
                    ' • ${toInt(d.data()['qtdAtendimentos'])} atendimentos'),
                trailing: Text(brl(toDouble(d.data()['valorComissao'])), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
        ]);
      },
    );
  }
}
