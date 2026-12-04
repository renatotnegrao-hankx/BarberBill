// Testes do código Pix (BR Code). Rode com: dart run tool/pix_teste.dart
import 'dart:io';

import 'package:barberbill/core/pix.dart';

var _falhas = 0;
void _ok(String nome, bool cond, [Object? info]) {
  if (cond) {
    stdout.writeln('ok   $nome');
  } else {
    _falhas++;
    stdout.writeln('FALHA $nome ${info ?? ''}');
  }
}

/// Lê os campos EMV de nível superior (id -> valor).
Map<String, String> _campos(String s) {
  final m = <String, String>{};
  var i = 0;
  while (i + 4 <= s.length) {
    final id = s.substring(i, i + 2);
    final n = int.parse(s.substring(i + 2, i + 4));
    m[id] = s.substring(i + 4, i + 4 + n);
    i += 4 + n;
  }
  return m;
}

void main() {
  // Exemplo oficial do Manual do BR Code (Banco Central).
  const exemplo = '00020126580014br.gov.bcb.pix0136123e4567-e12b-12d1-a456-4266554400005204000053039865802BR5913Fulano de Tal6008BRASILIA62070503***6304';
  _ok('CRC do exemplo do Banco Central = 1D3D', crc16Pix(exemplo) == '1D3D', crc16Pix(exemplo));

  final cod = gerarPixCopiaECola(chave: '123e4567-e12b-12d1-a456-426655440000', valor: 0, nome: 'Fulano de Tal', cidade: 'Brasília');
  _ok('sem valor bate com o exemplo (nome/cidade em maiúsculas)',
      cod.startsWith('00020126580014br.gov.bcb.pix0136123e4567-e12b-12d1-a456-4266554400005204000053039865802BR5913FULANO DE TAL6008BRASILIA62070503***6304'), cod);

  final p = gerarPixCopiaECola(chave: 'contato@Barbearia.com', valor: 45.5, nome: 'Barbearia São João da Silva Ltda', cidade: 'São José dos Campos', txid: 'OS-123');
  final c = _campos(p);
  _ok('campo 00 = 01', c['00'] == '01');
  _ok('valor 54 = 45.50', c['54'] == '45.50', c['54']);
  _ok('moeda 986 e país BR', c['53'] == '986' && c['58'] == 'BR');
  _ok('nome até 25 sem acento', c['59']!.length <= 25 && !c['59']!.contains('Ã'), c['59']);
  _ok('cidade até 15', c['60']!.length <= 15, c['60']);
  _ok('txid só letras e números', c['62'] == '0505OS123', c['62']);
  _ok('e-mail em minúsculas', c['26']!.contains('contato@barbearia.com'), c['26']);
  _ok('CRC confere', p.substring(p.length - 4) == crc16Pix(p.substring(0, p.length - 4)));

  _ok('celular com DDD vira +55', normalizarChavePix('(11) 98765-4321') == '+5511987654321');
  _ok('celular só números vira +55', normalizarChavePix('11987654321') == '+5511987654321');
  _ok('CPF válido fica só números', normalizarChavePix('529.982.247-25') == '52998224725');
  _ok('CNPJ fica só números', normalizarChavePix('11.222.333/0001-81') == '11222333000181');
  _ok('+55 mantido', normalizarChavePix('+55 11 98765-4321') == '+5511987654321');

  if (_falhas > 0) {
    stdout.writeln('$_falhas teste(s) falharam');
    exit(1);
  }
  stdout.writeln('Todos os testes do Pix passaram');
}
