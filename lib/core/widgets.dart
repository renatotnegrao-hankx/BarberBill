import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'config.dart';
import 'perfil.dart' show perfilAtual, sairDaConta;
import 'util.dart';

class LogoBarbearia extends StatelessWidget {
  final double tamanho;
  const LogoBarbearia({super.key, this.tamanho = 120});

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final img = cfg.logo != null
        ? Image.memory(cfg.logo!, width: tamanho, height: tamanho, fit: BoxFit.contain, gaplessPlayback: true)
        : Image.asset('assets/logo.png', width: tamanho, height: tamanho, fit: BoxFit.contain);
    return SizedBox(width: tamanho, height: tamanho, child: img);
  }
}

/// Tela de espera: só o indicador (sem logos piscando). Se demorar demais,
/// oferece voltar para a escolha de perfil, para ninguém ficar preso aqui.
class Carregando extends StatefulWidget {
  final String? texto;
  final Widget? acao;
  const Carregando({super.key, this.texto, this.acao});
  @override
  State<Carregando> createState() => _CarregandoState();
}

class _CarregandoState extends State<Carregando> {
  bool _demorou = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _demorou = true);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3)),
            if (widget.texto != null) ...[const SizedBox(height: 16), Text(widget.texto!, textAlign: TextAlign.center)],
            if (widget.acao != null) ...[const SizedBox(height: 16), widget.acao!],
            if (_demorou && Navigator.of(context).canPop()) ...[
              const SizedBox(height: 22),
              Text('Está demorando mais que o normal. Verifique a internet.', style: TextStyle(color: textoSuave)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Voltar'),
              ),
            ] else if (_demorou && perfilAtual.value != null) ...[
              const SizedBox(height: 22),
              Text('Está demorando mais que o normal.', style: TextStyle(color: textoSuave)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: sairDaConta,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Voltar para a escolha de perfil'),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class Vazio extends StatelessWidget {
  final String texto;
  final IconData icone;
  const Vazio(this.texto, {super.key, this.icone = Icons.inbox_outlined});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icone, size: 56, color: Theme.of(context).colorScheme.primary.withAlpha(140)),
          const SizedBox(height: 12),
          Text(texto, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ]),
      ),
    );
  }
}

class ErroTela extends StatelessWidget {
  final Object? erro;
  const ErroTela(this.erro, {super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Não foi possível carregar os dados.\n$erro', textAlign: TextAlign.center),
        ),
      );
}

/// Seletor de mês com setas.
class SeletorMes extends StatelessWidget {
  final DateTime mes;
  final ValueChanged<DateTime> onChanged;
  const SeletorMes({super.key, required this.mes, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => onChanged(DateTime(mes.year, mes.month - 1))),
      Text(fmtMes(mes), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => onChanged(DateTime(mes.year, mes.month + 1))),
    ]);
  }
}

class Indicador extends StatelessWidget {
  final String titulo;
  final String valor;
  final IconData icone;
  final Color? cor;
  const Indicador({super.key, required this.titulo, required this.valor, required this.icone, this.cor});

  @override
  Widget build(BuildContext context) {
    final c = cor ?? Theme.of(context).colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          CircleAvatar(backgroundColor: c.withAlpha(40), child: Icon(icone, color: c)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 13)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(valor, maxLines: 1, style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: c)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

Future<bool> confirmar(BuildContext context, String mensagem, {String ok = 'Confirmar'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(mensagem),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

/// Logo do BarberBills (B em cima do nome): versão escura no tema claro e versão clara no tema escuro.
class LogoMarca extends StatelessWidget {
  final double largura;
  const LogoMarca({super.key, this.largura = 280});
  @override
  Widget build(BuildContext context) => Image.asset(
        temaEscuro.value ? 'assets/logo_vertical_claro.png' : 'assets/logo_vertical.png',
        width: largura,
        fit: BoxFit.contain,
        semanticLabel: 'BarberBills',
      );
}

/// Menu "⋮" padrão dos cadastros: Editar e Excluir (a exclusão sempre pede confirmação).
class MenuCadastro extends StatelessWidget {
  final String nome;
  final VoidCallback onEditar;
  final Future<void> Function() onExcluir;
  const MenuCadastro({super.key, required this.nome, required this.onEditar, required this.onExcluir});

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
        tooltip: 'Opções de $nome',
        icon: const Icon(Icons.more_vert),
        onSelected: (v) => v == 'editar' ? onEditar() : onExcluir(),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'editar', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Editar'), contentPadding: EdgeInsets.zero)),
          PopupMenuItem(
            value: 'excluir',
            child: ListTile(
              leading: Icon(Icons.delete_outline, color: Color(0xFFE5484D)),
              title: Text('Excluir', style: TextStyle(color: Color(0xFFE5484D))),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      );
}

/// Confirma e exclui um cadastro. [detalhe] explica o que acontece (ex.: histórico continua).
Future<bool> excluirCadastro(BuildContext context, DocumentReference ref, {required String tipo, required String nome, String detalhe = ''}) async {
  if (!await confirmar(context, 'Excluir $tipo "$nome"?${detalhe.isEmpty ? '' : '\n\n$detalhe'}', ok: 'Excluir')) return false;
  try {
    await ref.delete();
    if (context.mounted) aviso(context, '${tipo[0].toUpperCase()}${tipo.substring(1)} excluído.');
    return true;
  } catch (e) {
    if (context.mounted) aviso(context, 'Não foi possível excluir: $e');
    return false;
  }
}

void aviso(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}

Future<DateTime?> escolherData(BuildContext context, DateTime inicial) {
  return showDatePicker(
    context: context,
    initialDate: inicial,
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
  );
}

/// Campo que abre o calendário ao tocar.
class CampoData extends StatelessWidget {
  final String rotulo;
  final DateTime data;
  final ValueChanged<DateTime> onChanged;
  const CampoData({super.key, required this.rotulo, required this.data, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () async {
        final d = await escolherData(context, data);
        if (d != null) onChanged(d);
      },
      child: InputDecorator(
        decoration: InputDecoration(labelText: rotulo, suffixIcon: const Icon(Icons.calendar_month)),
        child: Text(fmtData(data)),
      ),
    );
  }
}

const espaco = SizedBox(height: 12);

InputDecoration rotulo(String texto, {String? prefixo, String? ajuda}) =>
    InputDecoration(labelText: texto, prefixText: prefixo, helperText: ajuda);

const tecladoValor = TextInputType.numberWithOptions(decimal: true);

/// Faixa cinza de seção (ex.: "MOVIMENTAÇÕES", "ITENS").
class Secao extends StatelessWidget {
  final String texto;
  const Secao(this.texto, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: superficie2,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(texto.toUpperCase(),
            style: TextStyle(color: textoSuave, fontWeight: FontWeight.w600, fontSize: 12, letterSpacing: .3)),
      );
}

/// Cartão do menu com ícone em círculo colorido.
class CartaoMenu extends StatelessWidget {
  final Color cor;
  final IconData icone;
  final String titulo;
  final String subtitulo;
  final VoidCallback onTap;
  final Color? fundo;
  final bool destaque; // cartão vermelho de destaque (ex.: teste grátis)
  const CartaoMenu({
    super.key,
    required this.cor,
    required this.icone,
    required this.titulo,
    required this.subtitulo,
    required this.onTap,
    this.fundo,
    this.destaque = false,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: destaque ? Colors.transparent : fundo,
      clipBehavior: Clip.antiAlias,
      shape: destaque ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)) : null,
      child: Ink(
        decoration: destaque
            ? const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFFD32F2F), Color(0xFF8E1414)]))
            : null,
        child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            CircleAvatar(
                radius: 21,
                backgroundColor: destaque ? Colors.white : cor,
                child: Icon(icone, color: destaque ? const Color(0xFFC62828) : Colors.white, size: 22)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: destaque ? Colors.white : null)),
                Text(subtitulo, style: TextStyle(color: destaque ? const Color(0xFFFFD9D9) : textoSuave, fontSize: 13)),
              ]),
            ),
            Icon(Icons.chevron_right, color: destaque ? Colors.white : const Color(0xFF9AA3AD)),
          ]),
        ),
      ),
      ),
    );
  }
}

/// Linha de lista com borda colorida à esquerda (caixa, comandas, contas).
class LinhaBorda extends StatelessWidget {
  final Color cor;
  final String titulo;
  final String? subtitulo;
  final Widget? trailing;
  final VoidCallback? onTap;
  const LinhaBorda({super.key, required this.cor, required this.titulo, this.subtitulo, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: cor, width: 3), bottom: BorderSide(color: linhaCor)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              if (subtitulo != null) Text(subtitulo!, style: TextStyle(color: textoSuave, fontSize: 13)),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

Color corDoNome(String nome) {
  const cores = [Color(0xFF2F78D4), Color(0xFF2FAE5D), Color(0xFF8E5BD6), Color(0xFFD08A1E), Color(0xFFC2412D), Color(0xFF1B4A7A)];
  return cores[nome.codeUnits.fold<int>(0, (a, c) => a + c) % cores.length];
}

/// Abre uma tela com barra de título e botão de voltar.
void abrirTela(BuildContext context, String titulo, Widget corpo, {List<Widget>? acoes}) {
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: Text(titulo), actions: acoes), body: corpo)),
  );
}

final _cacheFotos = <String, Uint8List?>{};

/// Foto (ou inicial do nome) do barbeiro. A foto fica no cadastro do profissional (campo fotoB64).
class AvatarProf extends StatelessWidget {
  final Map<String, dynamic>? dados;
  final double raio;
  final bool destaque;
  const AvatarProf(this.dados, {super.key, this.raio = 22, this.destaque = false});

  @override
  Widget build(BuildContext context) {
    final nome = str(dados?['nome']);
    final b64 = str(dados?['fotoB64']);
    Uint8List? foto;
    if (b64.isNotEmpty) {
      foto = _cacheFotos.putIfAbsent(b64, () {
        try {
          return base64Decode(b64);
        } catch (_) {
          return null;
        }
      });
    }
    final av = CircleAvatar(
      radius: raio,
      backgroundColor: corDoNome(nome),
      backgroundImage: foto == null ? null : MemoryImage(foto),
      child: foto != null
          ? null
          : Text(nome.isEmpty ? '?' : nome[0].toUpperCase(),
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: raio * .8)),
    );
    if (!destaque) return av;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF0D2240)),
      child: av,
    );
  }
}

/// Cabeçalho da barbearia: capa larga (foto da barbearia ou padrão do tema), logo arredondado
/// sobreposto e nome + endereço ao lado. Com os callbacks, mostra os botões de trocar capa e logo.
class CapaPerfil extends StatelessWidget {
  final VoidCallback? onTrocarCapa;
  final VoidCallback? onTrocarLogo;
  const CapaPerfil({super.key, this.onTrocarCapa, this.onTrocarLogo});

  @override
  Widget build(BuildContext context) {
    final cfg = ConfigScope.of(context);
    final cor = Theme.of(context).colorScheme.primary;
    final sub = [cfg.endereco, if (cfg.telefone.isNotEmpty) cfg.telefone].where((x) => x.isNotEmpty).join(' · ');
    return SizedBox(
      height: 196,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 140,
          child: Container(
            decoration: BoxDecoration(
              gradient: cfg.capa == null ? LinearGradient(colors: [Color.lerp(cor, Colors.black, .55)!, const Color(0xFF0E0E10)], begin: Alignment.topLeft, end: Alignment.bottomRight) : null,
              image: cfg.capa == null ? null : DecorationImage(image: MemoryImage(cfg.capa!), fit: BoxFit.cover),
            ),
            foregroundDecoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0x00000000), Color(0x59000000)], begin: Alignment.center, end: Alignment.bottomCenter),
            ),
          ),
        ),
        Positioned(left: 12, top: 12, child: SeloAberto(cfg: cfg, sobreFoto: true)),
        if (onTrocarCapa != null)
          Positioned(
            right: 10,
            top: 10,
            child: Material(
              color: const Color(0x8C000000),
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTrocarCapa,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.photo_camera_outlined, color: Colors.white, size: 16),
                    const SizedBox(width: 6),
                    Text(cfg.capa == null ? 'Adicionar capa' : 'Trocar capa',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        Positioned(
          left: 14,
          top: 100,
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: superficie,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: fundoApp, width: 3),
              boxShadow: const [BoxShadow(color: Color(0x330D2240), blurRadius: 16, offset: Offset(0, 6))],
            ),
            child: Stack(children: [
              ClipRRect(borderRadius: BorderRadius.circular(19), child: const LogoBarbearia(tamanho: 82)),
              if (onTrocarLogo != null)
                Positioned(
                  right: 3,
                  bottom: 3,
                  child: Material(
                    color: superficie,
                    shape: const CircleBorder(),
                    elevation: 2,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onTrocarLogo,
                      child: const Padding(padding: EdgeInsets.all(5), child: Icon(Icons.photo_camera_outlined, size: 16)),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        Positioned(
          left: 114,
          right: 12,
          top: 146,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cfg.nome, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            if (sub.isNotEmpty)
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 13)),
          ]),
        ),
      ]),
    );
  }
}

/// Espaço no fim das telas roláveis para o último botão (ex.: Salvar) nunca ficar
/// atrás da barra do sistema do Android (botões/gestos) ou da barra de abas do app.
double fundoSeguro(BuildContext context) => MediaQuery.viewPaddingOf(context).bottom + 96;

/// Padding padrão das telas de formulário com o fundo seguro.
EdgeInsets paddingFormulario(BuildContext context) => EdgeInsets.fromLTRB(16, 16, 16, 16 + fundoSeguro(context));

/// A barbearia está atendendo agora? Dia da semana marcado e hora entre "abre" e "fecha"
/// (Empresa › horário). Se fechar depois da meia-noite (ex.: 18:00–02:00), a madrugada conta como o dia anterior.
bool abertoAgora(AppConfig c, [DateTime? agora]) {
  final a = agora ?? DateTime.now();
  final abre = hhmmParaMin(c.abre), fecha = hhmmParaMin(c.fecha);
  final m = a.hour * 60 + a.minute;
  if (fecha > abre) return c.dias.contains(a.weekday) && m >= abre && m < fecha;
  if (fecha == abre) return c.dias.contains(a.weekday);
  // vira a meia-noite
  final ontem = a.weekday == 1 ? 7 : a.weekday - 1;
  return (c.dias.contains(a.weekday) && m >= abre) || (c.dias.contains(ontem) && m < fecha);
}

/// Selo "Aberto agora" (verde) ou "Fechado agora" (vermelho), atualizado a cada minuto.
class SeloAberto extends StatefulWidget {
  final AppConfig cfg;
  final bool comHorario; // mostra também o horário de hoje
  final bool sobreFoto; // em cima da capa: fundo cheio para dar leitura
  const SeloAberto({super.key, required this.cfg, this.comHorario = true, this.sobreFoto = false});
  @override
  State<SeloAberto> createState() => _SeloAbertoState();
}

class _SeloAbertoState extends State<SeloAberto> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cfg;
    final aberto = abertoAgora(c);
    final cor = aberto ? const Color(0xFF1E9E4A) : const Color(0xFFD93025);
    final hoje = c.dias.contains(DateTime.now().weekday);
    final texto = aberto ? 'Aberto agora' : 'Fechado agora';
    final extra = !widget.comHorario ? '' : (hoje ? ' · ${aberto ? 'até' : 'hoje'} ${aberto ? c.fecha : '${c.abre}–${c.fecha}'}' : ' · não abre hoje');
    return Semantics(
      label: '$texto$extra',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: widget.sobreFoto ? cor : cor.withAlpha(28),
            borderRadius: BorderRadius.circular(20),
            border: widget.sobreFoto ? null : Border.all(color: cor.withAlpha(110)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.circle, size: 9, color: widget.sobreFoto ? Colors.white : cor),
            const SizedBox(width: 6),
            Text(texto, style: TextStyle(color: widget.sobreFoto ? Colors.white : cor, fontWeight: FontWeight.w800, fontSize: 12.5)),
            if (extra.isNotEmpty)
              Text(extra, style: TextStyle(color: widget.sobreFoto ? Colors.white : cor, fontWeight: FontWeight.w500, fontSize: 12.5)),
          ]),
        ),
      ),
    );
  }
}
