import 'package:flutter/material.dart';

import '../financeiro/financeiro_hankx.dart';
import 'financeiro_page.dart';

/// Financeiro da barbearia no padrão Hankx (Início, Calendário, Lançamentos, Gráficos e Relatórios).
class FluxoCaixaPage extends StatelessWidget {
  final int aba;
  const FluxoCaixaPage({super.key, this.aba = 0});
  @override
  Widget build(BuildContext context) => FinanceiroHankxPage(espaco: espacoBarbearia(), abaInicial: aba);
}
