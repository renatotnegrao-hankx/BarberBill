import 'package:flutter/material.dart';

import '../core/util.dart';
import '../financeiro/financeiro_hankx.dart';

const categoriasReceber = ['Serviços', 'Pacotes', 'Assinaturas', 'Venda de produtos', 'Aluguel de cadeiras', 'Outras receitas'];
const categoriasPagar = [
  'Comissões de terceiros',
  'Compra de materiais',
  'Aluguel',
  'Água / luz / internet',
  'Impostos',
  'Contador',
  'Marketing',
  'Manutenção',
  'Estornos',
  'Outras despesas',
];

/// Financeiro da barbearia (independente do financeiro de cada barbeiro).
FinanceiroEspaco espacoBarbearia() => FinanceiroEspaco(
      titulo: 'da barbearia',
      lancamentos: col('lancamentos'),
      config: col('fin_config').doc('geral'),
      categoriasReceber: categoriasReceber,
      categoriasPagar: categoriasPagar,
    );

/// Contas a receber (inicial 0) ou a pagar (inicial 1): abre o financeiro na aba Lançamentos já filtrada.
class FinanceiroPage extends StatelessWidget {
  final int inicial;
  const FinanceiroPage({super.key, this.inicial = 0});
  @override
  Widget build(BuildContext context) =>
      FinanceiroHankxPage(espaco: espacoBarbearia(), abaInicial: 2, tipoInicial: inicial == 0 ? 'receber' : 'pagar');
}
