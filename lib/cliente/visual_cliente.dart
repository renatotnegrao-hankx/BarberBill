import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/config.dart';
import '../core/util.dart';
import '../core/widgets.dart' show corDoNome;

/// Peças visuais do app do cliente no estilo BarberBills (fundo preto, destaque vermelho, cartões escuros).

/// Foto da barbearia: capa, senão logo, senão as iniciais sobre a cor do nome.
class FotoBarbearia extends StatelessWidget {
  final AppConfig b;
  final double largura;
  final double altura;
  final double raio;
  const FotoBarbearia({super.key, required this.b, required this.largura, required this.altura, this.raio = 14});

  @override
  Widget build(BuildContext context) {
    final img = b.capa ?? b.logo;
    return ClipRRect(
      borderRadius: BorderRadius.circular(raio),
      child: SizedBox(
        width: largura,
        height: altura,
        child: img != null
            ? Image.memory(img, fit: BoxFit.cover, gaplessPlayback: true)
            : Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [misturar(corDoNome(b.nome), Colors.black, .25), misturar(corDoNome(b.nome), Colors.black, .7)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  b.nome.split(' ').where((x) => x.isNotEmpty).take(2).map((x) => x[0].toUpperCase()).join(),
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: altura * .3),
                ),
              ),
      ),
    );
  }
}

/// Cabeçalho do Início: "Olá, Nome! 👋" e a pergunta.
class SaudacaoCliente extends StatelessWidget {
  final String nome;
  const SaudacaoCliente({super.key, required this.nome});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Olá${nome.isEmpty ? '' : ', $nome'}! 👋',
              style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: textoApp)),
          const SizedBox(height: 2),
          Text('O que você deseja agendar hoje?', style: TextStyle(color: textoSuave, fontSize: 14.5)),
        ]),
      );
}

/// Faixa vermelha de destaque do Início.
class BannerAgendar extends StatelessWidget {
  final VoidCallback aoTocar;
  const BannerAgendar({super.key, required this.aoTocar});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Material(
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: aoTocar,
            child: Ink(
              height: 132,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [misturar(dourado, Colors.black, .15), misturar(dourado, Colors.black, .72)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Stack(children: [
                Positioned(
                  right: -18,
                  bottom: -26,
                  child: Icon(Icons.content_cut, size: 150, color: Colors.white.withAlpha(34)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 120, 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Text('Corte, Barba\ne Estilo',
                        style: TextStyle(color: Colors.white, fontSize: 21, height: 1.05, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 6),
                    Text('Agende agora e mantenha seu visual sempre em dia.',
                        style: TextStyle(color: Colors.white.withAlpha(225), fontSize: 12.5)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// Atalhos do Início: Corte, Barba, Acabamento e Premium (abrem a busca para agendar).
class CategoriasCliente extends StatelessWidget {
  final VoidCallback aoTocar;
  const CategoriasCliente({super.key, required this.aoTocar});
  @override
  Widget build(BuildContext context) {
    Widget item(IconData icone, String nome) => Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Material(
              color: superficie,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: linhaCor)),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: aoTocar,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(children: [
                    Icon(icone, color: douradoTexto, size: 28),
                    const SizedBox(height: 6),
                    Text(nome, style: TextStyle(color: textoApp, fontSize: 12, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Row(children: [
        item(Icons.content_cut, 'Corte'),
        item(Icons.face_retouching_natural, 'Barba'),
        item(Icons.brush_outlined, 'Acabamento'),
        item(Icons.workspace_premium_outlined, 'Premium'),
      ]),
    );
  }
}

/// "Barbearias em destaque": fotos grandes em linha, com o nome por cima.
class DestaquesBarbearias extends StatelessWidget {
  final List<AppConfig> barbearias;
  final void Function(AppConfig b) aoAbrir;
  final VoidCallback aoVerTodas;
  const DestaquesBarbearias({super.key, required this.barbearias, required this.aoAbrir, required this.aoVerTodas});

  @override
  Widget build(BuildContext context) {
    if (barbearias.isEmpty) return const SizedBox();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
        child: Row(children: [
          Expanded(child: Text('Barbearias em destaque', style: TextStyle(color: textoApp, fontSize: 17, fontWeight: FontWeight.w800))),
          TextButton(onPressed: aoVerTodas, child: const Text('Ver todas ›')),
        ]),
      ),
      SizedBox(
        height: 128,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: barbearias.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (c, i) {
            final b = barbearias[i];
            return Semantics(
              button: true,
              label: 'Destaque ${b.nome}',
              excludeSemantics: true,
              child: GestureDetector(
                onTap: () => aoAbrir(b),
                child: Stack(children: [
                  FotoBarbearia(b: b, largura: 176, altura: 128),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: const LinearGradient(colors: [Color(0x00000000), Color(0xCC000000)], begin: Alignment.center, end: Alignment.bottomCenter),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 9,
                    child: Text(b.nome,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14.5)),
                  ),
                ]),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

/// Uma linha do resumo/confirmação: ícone, rótulo pequeno e valor.
Widget _linha(IconData icone, String rotulo, String valor) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icone, color: textoMedio, size: 24),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(rotulo, style: TextStyle(color: textoSuave, fontSize: 12.5)),
            const SizedBox(height: 2),
            Text(valor, style: TextStyle(color: textoApp, fontSize: 15, fontWeight: FontWeight.w600)),
          ]),
        ),
      ]),
    );

String _diaPorExtenso(DateTime d) {
  const dias = ['Segunda-feira', 'Terça-feira', 'Quarta-feira', 'Quinta-feira', 'Sexta-feira', 'Sábado', 'Domingo'];
  const meses = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro'];
  return '${dias[d.weekday - 1]}, ${d.day} de ${meses[d.month - 1]} de ${d.year}';
}

/// Dados de um agendamento para o resumo e a confirmação.
class DadosAgendamento {
  final AppConfig barbearia;
  final String servico;
  final String profissional;
  final DateTime inicio;
  final int duracaoMin;
  final String valor;
  const DadosAgendamento({
    required this.barbearia,
    required this.servico,
    required this.profissional,
    required this.inicio,
    required this.duracaoMin,
    required this.valor,
  });
}

class _CartaoBarbearia extends StatelessWidget {
  final AppConfig b;
  const _CartaoBarbearia(this.b);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
        child: Row(children: [
          FotoBarbearia(b: b, largura: 76, altura: 60, raio: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(b.nome, style: TextStyle(color: textoApp, fontSize: 16.5, fontWeight: FontWeight.w800)),
              if (b.endereco.isNotEmpty)
                Text(b.endereco, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: textoSuave, fontSize: 12.5)),
            ]),
          ),
        ]),
      );
}

/// "Resumo do agendamento": a pessoa confere tudo antes de marcar. Devolve true em "Confirmar e agendar".
class ResumoAgendamentoPage extends StatelessWidget {
  final DadosAgendamento d;
  final String? observacao; // ex.: pacote pago na barbearia
  const ResumoAgendamentoPage({super.key, required this.d, this.observacao});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Resumo do agendamento')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          _CartaoBarbearia(d.barbearia),
          const SizedBox(height: 10),
          _linha(Icons.content_cut, 'Serviço', d.servico),
          Divider(color: linhaCor, height: 1),
          _linha(Icons.person_outline, 'Profissional', d.profissional),
          Divider(color: linhaCor, height: 1),
          _linha(Icons.calendar_month_outlined, 'Data', _diaPorExtenso(d.inicio)),
          Divider(color: linhaCor, height: 1),
          _linha(Icons.schedule, 'Horário', '${fmtHora(d.inicio)} (${d.duracaoMin} min)'),
          Divider(color: linhaCor, height: 1),
          _linha(Icons.sell_outlined, 'Valor', d.valor),
          if (observacao != null) ...[
            const SizedBox(height: 6),
            Text(observacao!, style: TextStyle(color: textoSuave, fontSize: 13)),
          ],
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirmar e agendar')),
          ),
        ),
      );
}

/// "Agendamento confirmado!": aparece depois de marcar. "Ver meus agendamentos" fecha a tela.
class AgendamentoConfirmadoPage extends StatelessWidget {
  final DadosAgendamento d;
  final String? aviso; // ex.: pagar o pacote na barbearia
  const AgendamentoConfirmadoPage({super.key, required this.d, this.aviso});

  @override
  Widget build(BuildContext context) {
    final texto = 'Agendei ${d.servico} com ${d.profissional} na ${d.barbearia.nome}: '
        '${_diaPorExtenso(d.inicio)}, às ${fmtHora(d.inicio)}. Marcado pelo BarberBills.';
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [misturar(dourado, Colors.black, .35), fundoApp, fundoApp],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 36, 20, 20), shrinkWrap: true, children: [
                Center(
                  child: Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: dourado, width: 5)),
                    child: Icon(Icons.check_rounded, color: dourado, size: 54),
                  ),
                ),
                const SizedBox(height: 18),
                const Text('Agendamento\nconfirmado!',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 28, height: 1.1, fontWeight: FontWeight.w900)),
                const SizedBox(height: 10),
                Text(aviso ?? 'Seu horário está agendado. Você também receberá um lembrete.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withAlpha(220), fontSize: 14.5)),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: linhaCor)),
                  child: Column(children: [
                    _linha(Icons.calendar_month_outlined, 'Data', _diaPorExtenso(d.inicio)),
                    Divider(color: linhaCor, height: 1),
                    _linha(Icons.schedule, 'Horário', '${fmtHora(d.inicio)} · ${d.servico} com ${d.profissional}'),
                    Divider(color: linhaCor, height: 1),
                    _linha(Icons.location_on_outlined, d.barbearia.nome, d.barbearia.endereco.isEmpty ? 'Barbearia' : d.barbearia.endereco),
                  ]),
                ),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: () => SharePlus.instance.share(ShareParams(text: texto)),
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Compartilhar'),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Ver meus agendamentos')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
