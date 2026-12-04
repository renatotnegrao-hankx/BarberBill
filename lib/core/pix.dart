/// Pix "copia e cola" / QR code estático no padrão BR Code do Banco Central
/// (EMV QRCPS-MPM + Manual de Padrões para Iniciação do Pix).
///
/// Sem dependências do Flutter: pode ser testado com `dart run tool/pix_teste.dart`.
library;

/// Gera o código Pix (o mesmo texto vai no QR code e no "copia e cola").
///
/// [chave]: chave Pix do recebedor (CPF, CNPJ, celular, e-mail ou aleatória).
/// [valor]: valor a cobrar em reais (> 0). Com valor, o app do banco já abre preenchido.
/// [nome]: nome do recebedor (até 25 caracteres, sem acentos).
/// [cidade]: cidade do recebedor (até 15 caracteres, sem acentos).
/// [txid]: identificador da cobrança (até 25 letras/números). Vazio = "***".
String gerarPixCopiaECola({
  required String chave,
  required double valor,
  required String nome,
  required String cidade,
  String txid = '',
}) {
  final k = normalizarChavePix(chave);
  if (k.isEmpty) throw ArgumentError('Chave Pix não informada.');
  final conta = _campo('00', 'br.gov.bcb.pix') + _campo('01', k);
  final id = txid.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  final payload = StringBuffer()
    ..write(_campo('00', '01'))
    ..write(_campo('26', conta))
    ..write(_campo('52', '0000'))
    ..write(_campo('53', '986'));
  if (valor > 0) payload.write(_campo('54', valor.toStringAsFixed(2)));
  payload
    ..write(_campo('58', 'BR'))
    ..write(_campo('59', _limpar(nome, 25, 'RECEBEDOR')))
    ..write(_campo('60', _limpar(cidade, 15, 'BRASIL')))
    ..write(_campo('62', _campo('05', id.isEmpty ? '***' : (id.length > 25 ? id.substring(0, 25) : id))))
    ..write('6304');
  final semCrc = payload.toString();
  return semCrc + crc16Pix(semCrc);
}

/// Deixa a chave no formato que o Banco Central exige:
/// celular +55DDNÚMERO, CPF/CNPJ só números, e-mail minúsculo, aleatória minúscula.
String normalizarChavePix(String chave) {
  final c = chave.trim();
  if (c.isEmpty) return '';
  if (c.contains('@')) return c.toLowerCase();
  if (RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(c)) {
    return c.toLowerCase();
  }
  final digitos = c.replaceAll(RegExp(r'\D'), '');
  final pareceTelefone = c.startsWith('+') || c.contains('(');
  if (c.startsWith('+')) return '+$digitos';
  if (!pareceTelefone) {
    if (digitos.length == 11 && cpfValido(digitos)) return digitos;
    if (digitos.length == 14) return digitos;
  }
  if (digitos.length == 13 && digitos.startsWith('55')) return '+$digitos';
  if (digitos.length == 10 || digitos.length == 11) return '+55$digitos';
  return digitos.isEmpty ? c : digitos;
}

/// Confere os dígitos verificadores de um CPF (11 números).
bool cpfValido(String cpf) {
  if (cpf.length != 11 || RegExp(r'^(\d)\1{10}$').hasMatch(cpf)) return false;
  final n = cpf.split('').map(int.parse).toList();
  for (final t in [9, 10]) {
    var soma = 0;
    for (var i = 0; i < t; i++) {
      soma += n[i] * (t + 1 - i);
    }
    final dv = (soma * 10) % 11 % 10;
    if (dv != n[t]) return false;
  }
  return true;
}

/// CRC16-CCITT (polinômio 0x1021, valor inicial 0xFFFF), 4 dígitos hexadecimais maiúsculos.
String crc16Pix(String texto) {
  var crc = 0xFFFF;
  for (final b in texto.codeUnits) {
    crc ^= (b & 0xFF) << 8;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : (crc << 1);
      crc &= 0xFFFF;
    }
  }
  return crc.toRadixString(16).toUpperCase().padLeft(4, '0');
}

String _campo(String id, String valor) => '$id${valor.length.toString().padLeft(2, '0')}$valor';

const _acentos = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n',
};

/// Tira acentos e caracteres especiais, deixa maiúsculo e corta no tamanho máximo.
String _limpar(String texto, int max, String padrao) {
  var t = texto.trim().toLowerCase().split('').map((ch) => _acentos[ch] ?? ch).join();
  t = t.replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase();
  if (t.isEmpty) t = padrao;
  return t.length > max ? t.substring(0, max).trim() : t;
}
