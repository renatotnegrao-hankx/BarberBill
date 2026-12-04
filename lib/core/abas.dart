import 'package:flutter/material.dart';

/// Uma pilha de telas para cada aba do menu de baixo.
///
/// As telas abertas dentro de uma aba (Navigator.push) ficam por cima do conteúdo,
/// mas o menu de baixo continua sempre visível. Tocar de novo na aba atual volta ao começo dela.
class PilhasAbas {
  final List<GlobalKey<NavigatorState>> chaves;
  final List<HeroController> _herois;
  late final List<_Observador> _obs;
  final VoidCallback _mudou;

  PilhasAbas(int n, this._mudou)
      : chaves = List.generate(n, (_) => GlobalKey<NavigatorState>()),
        _herois = List.generate(n, (_) => MaterialApp.createMaterialHeroController()) {
    _obs = List.generate(n, (_) => _Observador(_avisar));
  }

  void _avisar() => WidgetsBinding.instance.addPostFrameCallback((_) => _mudou());

  /// Conteúdo da aba [i]: a tela inicial [raiz] e, por cima, as telas abertas a partir dela.
  Widget aba(int i, Widget raiz) => navegadorInterno(
        chave: chaves[i],
        heroi: _herois[i],
        observadores: [_obs[i]],
        raiz: MaterialPage<void>(key: ValueKey('raiz_aba_$i'), child: raiz),
      );

  bool podeVoltar(int i) => chaves[i].currentState?.canPop() ?? false;
  void voltar(int i) => chaves[i].currentState?.maybePop();
  void irParaRaiz(int i) => chaves[i].currentState?.popUntil((r) => r.isFirst);

  /// Botão "voltar" do Android: fecha a tela aberta na aba; na raiz, volta para a primeira aba; na primeira, sai.
  Widget comVoltar({required int aba, required VoidCallback irParaPrimeira, required Widget child}) => PopScope(
        canPop: aba == 0 && !podeVoltar(0),
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (podeVoltar(aba)) {
            voltar(aba);
          } else if (aba != 0) {
            irParaPrimeira();
          }
        },
        child: child,
      );
}

class _Observador extends NavigatorObserver {
  final VoidCallback aoMudar;
  _Observador(this.aoMudar);
  @override
  void didPush(Route route, Route? previousRoute) => aoMudar();
  @override
  void didPop(Route route, Route? previousRoute) => aoMudar();
  @override
  void didRemove(Route route, Route? previousRoute) => aoMudar();
  @override
  void didReplace({Route? newRoute, Route? oldRoute}) => aoMudar();
}

/// Navegador dentro de uma área da tela (aba ou seção). O container de semântica impede que a
/// tela aberta "esconda" do leitor de tela o que está fora dela (menu de baixo/lateral, faixas do topo).
Widget navegadorInterno({Key? chave, required HeroController heroi, List<NavigatorObserver> observadores = const [], required Page<void> raiz}) =>
    Semantics(
      container: true,
      explicitChildNodes: true,
      child: HeroControllerScope(
        controller: heroi,
        child: Navigator(key: chave, observers: observadores, pages: [raiz], onDidRemovePage: (_) {}),
      ),
    );
