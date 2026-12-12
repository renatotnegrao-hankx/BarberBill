import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../core/config.dart';
import '../core/perfil.dart' show CoresPage;
import '../pro/bloqueio_page.dart' show BloqueioAgendaPage;
import '../pro/jornada_page.dart' show JornadaPage;
import '../pro/pro_app.dart' show abrirTelaAzul;
import '../pro/recorrencia_page.dart' show RecorrenciaPage;
import '../core/localizacao.dart';
import '../core/pagamento_app.dart';
import '../core/whatsapp_config.dart';
import '../core/util.dart';
import '../core/widgets.dart';

const _nomesDias = {1: 'Seg', 2: 'Ter', 3: 'Qua', 4: 'Qui', 5: 'Sex', 6: 'Sáb', 7: 'Dom'};

/// Personalização: logo, nome, cor de destaque, dados fiscais, horário e assinatura.
class ConfigPage extends StatefulWidget {
  const ConfigPage({super.key});
  @override
  State<ConfigPage> createState() => _ConfigPageState();
}

class _ConfigPageState extends State<ConfigPage> {
  final _nome = TextEditingController();
  final _tel = TextEditingController();
  final _end = TextEditingController();
  final _cnpj = TextEditingController();
  final _razao = TextEditingController();
  final _abre = TextEditingController();
  final _fecha = TextEditingController();
  final _intervalo = TextEditingController();
  final _antecedencia = TextEditingController();
  final _chavePix = TextEditingController();
  final _pixNome = TextEditingController();
  final _pixCidade = TextEditingController();
  late List<int> _dias;
  bool _iniciado = false;
  bool _salvando = false;
  bool _marcando = false;

  Future<void> _marcarLocal() async {
    if (!await confirmar(context, 'Você está na barbearia agora? A posição atual do celular será usada para os clientes encontrarem a barbearia por perto.', ok: 'Estou na barbearia')) return;
    setState(() => _marcando = true);
    try {
      final p = await posicaoAtual();
      await configRef.update({'lat': p.latitude, 'lng': p.longitude});
      if (mounted) aviso(context, 'Localização salva! Agora clientes por perto encontram sua barbearia.');
    } catch (e) {
      if (mounted) aviso(context, e is String ? e : 'Não foi possível pegar a localização: $e');
    } finally {
      if (mounted) setState(() => _marcando = false);
    }
  }

  void _iniciar(AppConfig c) {
    if (_iniciado) return;
    _iniciado = true;
    _nome.text = c.nome;
    _tel.text = c.telefone;
    _end.text = c.endereco;
    _cnpj.text = c.cnpj;
    _razao.text = c.razaoSocial;
    _abre.text = c.abre;
    _fecha.text = c.fecha;
    _intervalo.text = '${c.intervalo}';
    _antecedencia.text = '${c.antecedenciaCancelHoras}';
    _chavePix.text = c.chavePix;
    _pixNome.text = c.pixNome;
    _pixCidade.text = c.pixCidade;
    _dias = [...c.dias];
  }

  Future<void> _trocarLogo() async {
    final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 600, maxHeight: 600, imageQuality: 85);
    if (img == null) return;
    final bytes = await img.readAsBytes();
    if (bytes.length > 700 * 1024) {
      if (mounted) aviso(context, 'Imagem muito grande. Use uma imagem menor (até 700 KB).');
      return;
    }
    await configRef.update({'logoB64': base64Encode(bytes)});
    if (mounted) aviso(context, 'Logo atualizado.');
  }

  Future<void> _hora(TextEditingController ctl) async {
    final m = hhmmParaMin(ctl.text);
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60));
    if (t != null) setState(() => ctl.text = minParaHhmm(t.hour * 60 + t.minute));
  }

  Future<void> _salvar() async {
    setState(() => _salvando = true);
    try {
      await configRef.update({
        'nome': _nome.text.trim().isEmpty ? 'BarberBills' : _nome.text.trim(),
        'telefone': _tel.text.trim(),
        'endereco': _end.text.trim(),
        'cnpj': _cnpj.text.trim(),
        'razaoSocial': _razao.text.trim(),
        'abre': _abre.text.trim(),
        'fecha': _fecha.text.trim(),
        'intervalo': int.tryParse(_intervalo.text.trim()) ?? 30,
        'antecedenciaCancelHoras': (int.tryParse(_antecedencia.text.trim()) ?? 0).clamp(0, 72),
        'dias': _dias..sort(),
        'chavePix': _chavePix.text.trim(),
        'pixNome': _pixNome.text.trim(),
        'pixCidade': _pixCidade.text.trim(),
      });
      if (mounted) aviso(context, 'Configurações salvas.');
    } catch (e) {
      if (mounted) aviso(context, 'Erro ao salvar: $e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    _iniciar(cfg);
    return ListView(padding: paddingFormulario(context), children: [
      Center(
        child: Column(children: [
          const LogoBarbearia(tamanho: 150),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(onPressed: _trocarLogo, icon: const Icon(Icons.image), label: const Text('Trocar logo')),
            if (cfg.logo != null)
              TextButton(
                onPressed: () => configRef.update({'logoB64': null}),
                child: const Text('Usar logo BarberBills'),
              ),
          ]),
        ]),
      ),
      const SizedBox(height: 16),
      // Configurações centralizadas da empresa (valem só para esta barbearia)
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          for (final (icone, cor, titulo, sub, abrir) in <(IconData, Color, String, String, VoidCallback)>[
            (Icons.palette_outlined, const Color(0xFF7A3FB5), 'Cores do app', 'Cor de destaque e cor secundária da empresa',
                () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CoresPage()))),
            (Icons.schedule, const Color(0xFF2E5A2F), 'Horário de trabalho', 'Jornada de cada barbeiro',
                () => abrirTelaAzul(context, 'Horário de trabalho', const JornadaPage())),
            (Icons.block, const Color(0xFF3F3F46), 'Bloqueio de agenda', 'Folga, férias ou compromisso',
                () => abrirTelaAzul(context, 'Bloqueio de agenda', const BloqueioAgendaPage())),
            (Icons.insights_outlined, const Color(0xFF1B4A7A), 'Recorrência de clientes', 'Quem volta, quem está sumindo e a fidelidade a cada barbeiro',
                () => abrirTelaAzul(context, 'Recorrência de clientes', const RecorrenciaPage())),
          ])
            ListTile(
              leading: CircleAvatar(backgroundColor: cor.withAlpha(30), child: Icon(icone, color: cor)),
              title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(sub),
              trailing: const Icon(Icons.chevron_right),
              onTap: abrir,
            ),
        ]),
      ),
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        child: SwitchListTile(
          secondary: const Icon(Icons.phone_android),
          title: const Text('Barbearia usa só um celular', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('O Início mostra todos os barbeiros; tocando em um, abre a agenda dele.'),
          value: cfg.modoUmCelular,
          onChanged: (v) => configRef.update({'modoUmCelular': v}),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        child: SwitchListTile(
          secondary: const Icon(Icons.calendar_month),
          title: const Text('Abrir o app direto na Agenda', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Desligado: o app abre no Início, com todos os ícones (a Agenda fica no botão ao lado). '
              'Ligado: abre direto na Agenda. Vale para celular, tablet e computador.'),
          value: cfg.agendaInicial,
          onChanged: (v) => configRef.update({'agendaInicial': v}),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        child: SwitchListTile(
          secondary: const Icon(Icons.task_alt),
          title: const Text('Aceitar agendamentos automaticamente', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Ligado: o horário marcado pelo cliente já fica confirmado, sem esperar o barbeiro aceitar, '
              'e o cliente recebe na hora a notificação e o e-mail de confirmação. '
              'Desligado: o barbeiro (ou a barbearia) aceita ou recusa cada pedido.'),
          value: cfg.aceiteAutomatico,
          onChanged: (v) => configRef.update({'aceiteAutomatico': v}),
        ),
      ),
      const SizedBox(height: 16),
      const Text('Cor do tema', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final e in temasCor.entries)
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => configRef.update({'tema': e.key}),
            child: Container(
              width: 96,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cfg.tema == e.key ? e.value.primaria : linhaCor, width: cfg.tema == e.key ? 2.5 : 1),
              ),
              child: Column(children: [
                Container(
                  height: 34,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    gradient: LinearGradient(colors: [e.value.primaria, e.value.grad1, e.value.grad2]),
                  ),
                  child: cfg.tema == e.key ? const Icon(Icons.check, color: Colors.white) : null,
                ),
                const SizedBox(height: 4),
                Text(e.value.nome, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5)),
              ]),
            ),
          ),
      ]),
      const SizedBox(height: 16),
      const Text('Barbearia', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      espaco,
      TextField(controller: _nome, decoration: rotulo('Nome da barbearia (aparece no app do cliente)')),
      espaco,
      TextField(controller: _tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone / WhatsApp')),
      espaco,
      TextField(controller: _end, decoration: rotulo('Endereço')),
      espaco,
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(cfg.lat != null ? Icons.location_on : Icons.location_off, color: cfg.lat != null ? verdeOk : laranja),
              const SizedBox(width: 8),
              Expanded(
                child: Text(cfg.lat != null ? 'Localização no mapa marcada' : 'Localização no mapa não marcada',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 4),
            Text('Com a localização marcada, a barbearia aparece na busca "Perto de mim" do app do cliente, com a distância e o botão "Como chegar".',
                style: TextStyle(color: textoSuave, fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilledButton.icon(
                onPressed: _marcando ? null : _marcarLocal,
                icon: _marcando
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location),
                label: Text(cfg.lat != null ? 'Atualizar (estou na barbearia)' : 'Marcar (estou na barbearia)'),
              ),
              if (cfg.lat != null)
                OutlinedButton.icon(
                  onPressed: () => abrirRota(lat: cfg.lat, lng: cfg.lng),
                  icon: const Icon(Icons.map),
                  label: const Text('Ver no mapa'),
                ),
            ]),
          ]),
        ),
      ),
      espaco,
      const SizedBox(height: 20),
      const Text('Pix da barbearia', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 4),
      Text('Ao fechar uma comanda com Pix, o app mostra o QR code com o valor para o cliente pagar.',
          style: TextStyle(color: textoSuave, fontSize: 13)),
      espaco,
      TextField(controller: _chavePix, decoration: rotulo('Chave Pix', ajuda: 'CPF, CNPJ, celular, e-mail ou chave aleatória')),
      espaco,
      TextField(controller: _pixNome, decoration: rotulo('Nome do recebedor', ajuda: 'Como está no banco. Vazio = nome da barbearia')),
      espaco,
      TextField(controller: _pixCidade, decoration: rotulo('Cidade do recebedor')),
      const SizedBox(height: 20),
      const Text('Dados para o contador', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      espaco,
      TextField(controller: _razao, decoration: rotulo('Razão social')),
      espaco,
      TextField(controller: _cnpj, keyboardType: TextInputType.number, decoration: rotulo('CNPJ')),
      const SizedBox(height: 20),
      const Text('Horário de atendimento', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      espaco,
      Row(children: [
        Expanded(child: TextField(controller: _abre, readOnly: true, onTap: () => _hora(_abre), decoration: rotulo('Abre'))),
        const SizedBox(width: 8),
        Expanded(child: TextField(controller: _fecha, readOnly: true, onTap: () => _hora(_fecha), decoration: rotulo('Fecha'))),
      ]),
      espaco,
      TextField(controller: _intervalo, keyboardType: TextInputType.number, decoration: rotulo('Intervalo entre horários (min)')),
      const SizedBox(height: 12),
      TextField(
        controller: _antecedencia,
        keyboardType: TextInputType.number,
        decoration: rotulo('Antecedência mínima para o cliente cancelar ou reagendar (horas)', ajuda: '0 = até o horário. Ex.: 2 = até 2 horas antes.'),
      ),
      espaco,
      Wrap(spacing: 6, children: [
        for (final e in _nomesDias.entries)
          FilterChip(
            label: Text(e.value),
            selected: _dias.contains(e.key),
            onSelected: (v) => setState(() {
              if (v) {
                _dias.add(e.key);
              } else {
                _dias.remove(e.key);
              }
            }),
          ),
      ]),
      const SizedBox(height: 20),
      if (pagamentoAppAtivo) ConfigPagamentoApp(cfg: cfg),
      // WhatsApp: liberado para todos quando a Meta aprovar o app; antes disso, só nas barbearias com a IA "Liberada" no painel admin
      if (whatsappAtivo || cfg.iaAdmin == 'liberada') ...[const SizedBox(height: 12), ConfigWhatsapp(cfg: cfg)],
      const SizedBox(height: 24),
      FilledButton.icon(
        onPressed: _salvando ? null : _salvar,
        icon: const Icon(Icons.save),
        label: const Text('Salvar configurações'),
      ),
    ]);
  }
}
