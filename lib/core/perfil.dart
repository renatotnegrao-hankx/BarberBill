import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';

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

Future<void> carregarPerfil() async {
  try {
    final p = await SharedPreferences.getInstance();
    final v = p.getString(_chave);
    for (final e in Perfil.values) {
      if (e.name == v) perfilAtual.value = e;
    }
  } catch (_) {}
}

Future<void> escolherPerfil(Perfil? perfil) async {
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

/// Menu principal: aparece depois da abertura e pergunta como a pessoa vai usar o app.
class EscolhaPerfilPage extends StatelessWidget {
  const EscolhaPerfilPage({super.key});

  Widget _opcao(BuildContext context, Perfil p, IconData icone, String titulo, String texto) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: superficie,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => escolherPerfil(p),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: linhaCor)),
            child: Row(children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: dourado, borderRadius: BorderRadius.circular(16)),
                child: Icon(icone, color: corSobreAcao, size: 30),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titulo, style: TextStyle(color: textoApp, fontSize: 19, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text(texto, style: TextStyle(color: textoSuave, fontSize: 13.5)),
                ]),
              ),
              Icon(Icons.chevron_right, color: douradoTexto, size: 28),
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
                    Center(child: ClipOval(child: Image.asset('assets/logo.png', width: 130, height: 130, fit: BoxFit.cover))),
                    const SizedBox(height: 16),
                    Text('Bem-vindo ao BarberBill',
                        textAlign: TextAlign.center, style: TextStyle(color: textoApp, fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text('Como você vai usar o app?', textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 15)),
                    const SizedBox(height: 26),
                    _opcao(context, Perfil.cliente, Icons.person_outline, 'Cliente',
                        'Encontrar barbearias e agendar meu horário. Grátis.'),
                    _opcao(context, Perfil.barbearia, Icons.storefront, 'Barbearia',
                        'Sou dono: agendas, equipe, clientes, serviços e financeiro.'),
                    _opcao(context, Perfil.barbeiro, Icons.content_cut, 'Barbeiro',
                        'Minha agenda, meus atendimentos e espaços para alugar.'),
                    const SizedBox(height: 8),
                    Text('Você pode trocar depois, na tela de entrada.',
                        textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12)),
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
