import 'config.dart';

/// Planos do BarberBills (Google Play). Os IDs de produto precisam existir na Play Console
/// (Monetizar › Assinaturas) com os mesmos nomes; os preços lá são os que valem na cobrança.
class PlanoBarbearia {
  final String id;
  final String nome;
  final int limite;
  final double mensal;
  final double anual;
  final bool whatsapp; // inclui o atendente inteligente (IA) no WhatsApp
  const PlanoBarbearia(this.id, this.nome, this.limite, this.mensal, this.anual, {this.whatsapp = false});
  String get produtoMensal => 'bb_${id}_mensal';
  String get produtoAnual => 'bb_${id}_anual';
}

/// Oferta do Premium + WhatsApp pausada por enquanto (voltar para true para mostrar de novo).
/// O plano continua reconhecido para quem já o tem.
const oferecerPremiumWhatsapp = false;

const planosBarbearia = [
  PlanoBarbearia('basic', 'Basic', 1, 14.90, 149.90),
  PlanoBarbearia('standard', 'Standard', 3, 39.90, 399.90),
  PlanoBarbearia('premium', 'Premium', 10, 49.90, 499.90),
  PlanoBarbearia('premium_wa', 'Premium + WhatsApp', 10, 59.90, 599.90, whatsapp: true),
];

/// Respostas do atendente inteligente por mês (Premium + WhatsApp e teste grátis). Mesmo valor do servidor.
const limiteRespostasIA = 3000;

/// Plano individual do barbeiro (agenda unificada, financeiro próprio e comissões consolidadas).
const precoBarbeiroMensal = 9.90;
const precoBarbeiroAnual = 89.90;
const produtoBarbeiroMensal = 'bb_barbeiro_mensal';
const produtoBarbeiroAnual = 'bb_barbeiro_anual';

Set<String> get todosProdutosBarbearia => {
      for (final p in planosBarbearia) ...[p.produtoMensal, p.produtoAnual],
    };

const limiteTeste = 10; // no teste grátis, a barbearia pode usar até 10 barbeiros

PlanoBarbearia? planoPorId(String id) {
  for (final p in planosBarbearia) {
    if (p.id == id) return p;
  }
  // assinaturas antigas gravavam só "mensal"/"anual"
  if (id == 'mensal' || id == 'anual') return planoPorId('premium');
  return null;
}

/// Plano em vigor: assinatura ativa → plano assinado; teste → Premium (limite de teste); vencido → nenhum.
PlanoBarbearia? planoAtual(AppConfig cfg) {
  if (cfg.assinaturaAte?.isAfter(DateTime.now()) ?? false) return planoPorId(cfg.assinaturaPlano) ?? planoPorId('premium');
  return null;
}

int limiteBarbeiros(AppConfig cfg) {
  final p = planoAtual(cfg);
  if (p != null) return p.limite;
  if (cfg.emTeste) return limiteTeste;
  return 0;
}

String nomePlanoBarbearia(AppConfig cfg) {
  final p = planoAtual(cfg);
  if (p != null) return p.nome;
  return cfg.emTeste ? 'Teste grátis' : 'sem assinatura';
}

/// Conta barbeiros ativos sem repetir a mesma pessoa (mesmo e-mail conta uma vez).
int contarBarbeiros(Iterable<Map<String, dynamic>> profs) {
  final chaves = <String>{};
  var semEmail = 0;
  for (final p in profs) {
    if (p['ativo'] == false) continue;
    final e = (p['email'] ?? '').toString().trim().toLowerCase();
    if (e.isEmpty) {
      semEmail++;
    } else {
      chaves.add(e);
    }
  }
  return chaves.length + semEmail;
}
