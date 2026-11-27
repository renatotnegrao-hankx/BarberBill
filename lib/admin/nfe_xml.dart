import 'package:xml/xml.dart';

import '../core/util.dart';

class NfItem {
  String nome;
  String unidade;
  double qtd;
  double custoUnit;
  NfItem({required this.nome, this.unidade = 'un', this.qtd = 1, this.custoUnit = 0});
  double get total => qtd * custoUnit;
}

class NfDados {
  String numero = '';
  String serie = '';
  String fornecedor = '';
  String cnpjFornecedor = '';
  String chave = '';
  DateTime data = DateTime.now();
  double total = 0;
  List<NfItem> itens = [];
}

XmlElement? _primeiro(Iterable<XmlElement> it) => it.isEmpty ? null : it.first;

String _txt(XmlElement? pai, String tag) {
  if (pai == null) return '';
  final e = _primeiro(pai.findElements(tag));
  return e?.innerText.trim() ?? '';
}

/// Lê o XML da NF-e (modelo 55 ou NFC-e 65) e devolve fornecedor, número, data e itens.
NfDados lerNfeXml(String conteudo) {
  final doc = XmlDocument.parse(conteudo);
  final r = NfDados();
  final ide = _primeiro(doc.findAllElements('ide'));
  final emit = _primeiro(doc.findAllElements('emit'));
  final infNFe = _primeiro(doc.findAllElements('infNFe'));
  final tot = _primeiro(doc.findAllElements('ICMSTot'));
  r.numero = _txt(ide, 'nNF');
  r.serie = _txt(ide, 'serie');
  r.fornecedor = _txt(emit, 'xFant').isNotEmpty ? _txt(emit, 'xFant') : _txt(emit, 'xNome');
  r.cnpjFornecedor = _txt(emit, 'CNPJ').isNotEmpty ? _txt(emit, 'CNPJ') : _txt(emit, 'CPF');
  r.chave = (infNFe?.getAttribute('Id') ?? '').replaceAll('NFe', '');
  final dt = _txt(ide, 'dhEmi').isNotEmpty ? _txt(ide, 'dhEmi') : _txt(ide, 'dEmi');
  r.data = DateTime.tryParse(dt)?.toLocal() ?? DateTime.now();
  r.total = double.tryParse(_txt(tot, 'vNF')) ?? 0;
  for (final det in doc.findAllElements('det')) {
    final prod = _primeiro(det.findElements('prod'));
    if (prod == null) continue;
    r.itens.add(NfItem(
      nome: _txt(prod, 'xProd'),
      unidade: _txt(prod, 'uCom').toLowerCase().isEmpty ? 'un' : _txt(prod, 'uCom').toLowerCase(),
      qtd: double.tryParse(_txt(prod, 'qCom')) ?? 1,
      custoUnit: double.tryParse(_txt(prod, 'vUnCom')) ?? 0,
    ));
  }
  if (r.total == 0) r.total = r.itens.fold(0, (a, i) => a + i.total);
  return r;
}

String normalizar(String s) => str(s).toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
