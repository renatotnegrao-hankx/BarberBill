import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'util.dart' show auth;
import 'widgets.dart';

/// Perfil escolhido no menu de entrada do app único: barbearia, barbeiro ou cliente.
enum Perfil { barbearia, barbeiro, cliente }

/// Perfil em uso (null = mostrar o menu de escolha). Fica salvo no aparelho.
final perfilAtual = ValueNotifier<Perfil?>(null);

const _chave = 'perfil_escolhido';
const _chaveTema = 'tema_escuro';

/// Lê o tema salvo (claro é o padrão).
Future<void> carregarTema() async {
  try {
    final p = await SharedPreferences.getInstance();
    temaEscuro.value = p.getBool(_chaveTema) ?? false;
  } catch (_) {}
}

Future<void> alternarTema() async {
  temaEscuro.value = !temaEscuro.value;
  try {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_chaveTema, temaEscuro.value);
  } catch (_) {}
}

/// Botão sol/lua para trocar entre tema claro e escuro.
class BotaoTema extends StatelessWidget {
  final Color? cor;
  const BotaoTema({super.key, this.cor});
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: temaEscuro.value ? 'Usar tema claro' : 'Usar tema escuro',
        icon: Icon(temaEscuro.value ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: cor),
        onPressed: alternarTema,
      );
}

/// Item de menu "Tema escuro" com chave liga/desliga.
class ItemTema extends StatelessWidget {
  const ItemTema({super.key});
  @override
  Widget build(BuildContext context) => Card(
        child: SwitchListTile(
          secondary: Icon(temaEscuro.value ? Icons.dark_mode : Icons.light_mode, color: douradoTexto),
          title: const Text('Tema escuro', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Fica salvo neste aparelho'),
          value: temaEscuro.value,
          onChanged: (_) => alternarTema(),
        ),
      );
}

/// Ao abrir o app, sempre aparece a escolha de perfil (cliente, dono de barbearia ou barbeiro).
/// O login continua salvo: depois de escolher, entra direto. Só os testes automáticos (?emulador=1)
/// reaproveitam o perfil salvo, para não precisar escolher a cada tela testada.
Future<void> carregarPerfil() async {
  if (Uri.base.queryParameters['emulador'] != '1') return;
  try {
    final p = await SharedPreferences.getInstance();
    final v = p.getString(_chave);
    for (final e in Perfil.values) {
      if (e.name == v) perfilAtual.value = e;
    }
  } catch (_) {}
}

/// Navegador principal do app: ao trocar de perfil, fecha as telas abertas por cima
/// (senão a tela antiga continua na frente e a troca parece não acontecer).
final navegadorRaiz = GlobalKey<NavigatorState>();

Future<void> escolherPerfil(Perfil? perfil) async {
  try {
    navegadorRaiz.currentState?.popUntil((r) => r.isFirst);
  } catch (_) {}
  perfilAtual.value = perfil;
  try {
    final p = await SharedPreferences.getInstance();
    if (perfil == null) {
      await p.remove(_chave);
    } else {
      await p.setString(_chave, perfil.name);
    }
  } catch (_) {}
}

/// Como cada perfil aparece: ícone, cor, para quem é e o que tem dentro.
class InfoPerfil {
  final IconData icone;
  final Color cor;
  final String titulo;
  final String quem;
  final List<String> itens;
  const InfoPerfil(this.icone, this.cor, this.titulo, this.quem, this.itens);
}

const infoPerfis = {
  Perfil.cliente: InfoPerfil(Icons.person_outline, Color(0xFF2F80ED), 'Sou cliente', 'Quero marcar meu corte ou barba.',
      ['Encontrar barbearias perto de mim', 'Agendar, remarcar e cancelar horários', 'Grátis']),
  Perfil.barbearia: InfoPerfil(Icons.storefront, Color(0xFFF5B014), 'Sou dono de barbearia', 'Quero gerir o meu negócio.',
      ['Agenda da equipe, caixa e financeiro', 'Barbeiros, serviços, produtos e clientes', '30 dias grátis']),
  Perfil.barbeiro: InfoPerfil(Icons.content_cut, Color(0xFF2FAE5D), 'Sou barbeiro', 'Atendo em uma ou mais barbearias.',
      ['Minha agenda e meus atendimentos', 'Comissões e aluguel de cadeiras', 'Convite feito pela barbearia']),
};

/// Sai da conta e volta direto para a escolha de perfil (sem ficar na tela de carregando).
Future<void> sairDaConta() async {
  await escolherPerfil(null);
  try {
    await auth.signOut();
  } catch (_) {}
}

/// Menu principal: aparece depois da abertura e pergunta quem é a pessoa.
/// Cada perfil tem cor própria e, ao tocar, pede confirmação antes de entrar.
class EscolhaPerfilPage extends StatelessWidget {
  const EscolhaPerfilPage({super.key});

  Future<void> _confirmar(BuildContext context, Perfil p) async {
    final i = infoPerfis[p]!;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: superficie,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: i.cor, borderRadius: BorderRadius.circular(18)),
                child: Icon(i.icone, color: Colors.white, size: 34),
              ),
            ),
            const SizedBox(height: 12),
            Text('Entrar como: ${i.titulo.replaceFirst('Sou ', '')}',
                textAlign: TextAlign.center, style: TextStyle(color: textoApp, fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(i.quem, textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
            const SizedBox(height: 12),
            for (final t in i.itens)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Icon(Icons.check_circle, color: i.cor, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(t, style: TextStyle(color: textoApp))),
                ]),
              ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: i.cor, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(50)),
              onPressed: () => Navigator.pop(c, true),
              child: Text('Sim, ${i.titulo.toLowerCase()}'),
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Não, escolher outro perfil')),
          ]),
        ),
      ),
    );
    if (ok == true) await escolherPerfil(p);
  }

  Widget _opcao(BuildContext context, Perfil p) {
    final i = infoPerfis[p]!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: superficie,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _confirmar(context, p),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: i.cor.withAlpha(150), width: 1.6),
            ),
            child: Row(children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: i.cor, borderRadius: BorderRadius.circular(16)),
                child: Icon(i.icone, color: Colors.white, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(i.titulo, style: TextStyle(color: textoApp, fontSize: 18.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(i.quem, style: TextStyle(color: textoSuave, fontSize: 13.5)),
                ]),
              ),
              Icon(Icons.chevron_right, color: i.cor, size: 28),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: gradMarca, begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        child: SafeArea(
          child: Stack(children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Center(child: LogoMarca(largura: 280)),
                    const SizedBox(height: 16),
                    Text('Quem é você?', textAlign: TextAlign.center, style: TextStyle(color: textoApp, fontSize: 26, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 6),
                    Text('Escolha o seu perfil. Cada um abre uma área diferente do app.',
                        textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 15)),
                    const SizedBox(height: 24),
                    _opcao(context, Perfil.cliente),
                    _opcao(context, Perfil.barbearia),
                    _opcao(context, Perfil.barbeiro),
                    const SizedBox(height: 6),
                    Text('Na dúvida? Quem só quer cortar o cabelo é "Sou cliente".',
                        textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12.5)),
                  ]),
                ),
              ),
            ),
            const Positioned(top: 4, right: 4, child: BotaoTema()),
          ]),
        ),
      ),
    );
  }
}

/// Selo "Você está entrando como ..." mostrado na tela de login, com atalho para trocar.
class SeloPerfil extends StatelessWidget {
  const SeloPerfil({super.key});
  @override
  Widget build(BuildContext context) {
    final p = perfilAtual.value;
    if (p == null) return const SizedBox();
    final i = infoPerfis[p]!;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: i.cor.withAlpha(30), borderRadius: BorderRadius.circular(14), border: Border.all(color: i.cor)),
      child: Row(children: [
        Icon(i.icone, color: i.cor),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: 'Entrando como ', style: TextStyle(color: textoSuave)),
            TextSpan(text: i.titulo.replaceFirst('Sou ', ''), style: TextStyle(color: textoApp, fontWeight: FontWeight.w800)),
          ])),
        ),
        TextButton(onPressed: () => escolherPerfil(null), child: const Text('Trocar')),
      ]),
    );
  }
}

/// Botão "Trocar perfil" usado nas telas de entrada.
class BotaoTrocarPerfil extends StatelessWidget {
  const BotaoTrocarPerfil({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: () => escolherPerfil(null),
        icon: Icon(Icons.swap_horiz, color: textoSuave, size: 18),
        label: Text('Trocar perfil', style: TextStyle(color: textoSuave)),
      );
}

/// "Trocar perfil" em destaque, para a barra de cima de todas as telas principais
/// (cliente, dono de barbearia e barbeiro). Volta para a escolha de perfil.
class BotaoTrocarPerfilDestaque extends StatelessWidget {
  final Color? cor;
  const BotaoTrocarPerfilDestaque({super.key, this.cor});
  @override
  Widget build(BuildContext context) {
    if (perfilAtual.value == null) return const SizedBox();
    final c = cor ?? douradoTexto;
    return Padding(
      padding: const EdgeInsets.only(right: 8, left: 2),
      child: Tooltip(
        message: 'Trocar perfil: entrar como cliente, dono de barbearia ou barbeiro',
        child: OutlinedButton.icon(
          onPressed: () => escolherPerfil(null),
          style: OutlinedButton.styleFrom(
            foregroundColor: c,
            side: BorderSide(color: c, width: 1.6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: const Size(0, 34),
            visualDensity: VisualDensity.compact,
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.swap_horiz, size: 18),
          label: const Text('Trocar perfil', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
        ),
      ),
    );
  }
}
