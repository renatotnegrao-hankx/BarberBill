import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Célula de uma planilha: texto, número, data ou valor em reais.
class CelulaXlsx {
  final Object? valor;
  final String tipo; // texto | numero | data | moeda
  final bool negrito;
  const CelulaXlsx.texto(String? v, {this.negrito = false})
      : valor = v,
        tipo = 'texto';
  const CelulaXlsx.numero(num? v, {this.negrito = false})
      : valor = v,
        tipo = 'numero';
  const CelulaXlsx.data(DateTime? v)
      : valor = v,
        tipo = 'data',
        negrito = false;
  const CelulaXlsx.moeda(num? v, {this.negrito = false})
      : valor = v,
        tipo = 'moeda';
}

/// Uma aba: cabeçalho (com filtro nas colunas) e linhas.
class AbaXlsx {
  final String nome;
  final List<String> cabecalho;
  final List<List<CelulaXlsx>> linhas;
  final List<double> larguras;
  final bool filtro;
  const AbaXlsx({required this.nome, required this.cabecalho, required this.linhas, this.larguras = const [], this.filtro = true});
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String _coluna(int i) {
  var n = i + 1, s = '';
  while (n > 0) {
    final r = (n - 1) % 26;
    s = String.fromCharCode(65 + r) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

/// Data do Excel: dias desde 30/12/1899 (data local, sem hora).
double _serial(DateTime d) => DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(1899, 12, 30)).inDays.toDouble();

String _celula(String ref, CelulaXlsx c) {
  final v = c.valor;
  if (v == null || (v is String && v.isEmpty)) return '<c r="$ref" s="${c.negrito ? 5 : 0}"/>';
  switch (c.tipo) {
    case 'data':
      return '<c r="$ref" s="2"><v>${_serial(v as DateTime)}</v></c>';
    case 'moeda':
      return '<c r="$ref" s="${c.negrito ? 4 : 3}"><v>${(v as num).toDouble()}</v></c>';
    case 'numero':
      return '<c r="$ref" s="${c.negrito ? 6 : 0}"><v>$v</v></c>';
    default:
      return '<c r="$ref" t="inlineStr" s="${c.negrito ? 5 : 0}"><is><t xml:space="preserve">${_esc(v.toString())}</t></is></c>';
  }
}

String _planilha(AbaXlsx a) {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
      '<sheetFormatPr defaultRowHeight="15"/>');
  if (a.larguras.isNotEmpty) {
    b.write('<cols>');
    for (var i = 0; i < a.larguras.length; i++) {
      b.write('<col min="${i + 1}" max="${i + 1}" width="${a.larguras[i]}" customWidth="1"/>');
    }
    b.write('</cols>');
  }
  b.write('<sheetData><row r="1">');
  for (var i = 0; i < a.cabecalho.length; i++) {
    b.write('<c r="${_coluna(i)}1" t="inlineStr" s="1"><is><t>${_esc(a.cabecalho[i])}</t></is></c>');
  }
  b.write('</row>');
  for (var l = 0; l < a.linhas.length; l++) {
    final r = l + 2;
    b.write('<row r="$r">');
    for (var i = 0; i < a.linhas[l].length; i++) {
      b.write(_celula('${_coluna(i)}$r', a.linhas[l][i]));
    }
    b.write('</row>');
  }
  b.write('</sheetData>');
  if (a.filtro && a.cabecalho.isNotEmpty) {
    b.write('<autoFilter ref="A1:${_coluna(a.cabecalho.length - 1)}${a.linhas.length + 1}"/>');
  }
  b.write('<pageMargins left="0.5" right="0.5" top="0.75" bottom="0.75" header="0.3" footer="0.3"/></worksheet>');
  return b.toString();
}

const _estilos = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<numFmts count="2"><numFmt numFmtId="164" formatCode="dd/mm/yyyy"/><numFmt numFmtId="165" formatCode="&quot;R\$&quot; #,##0.00;[Red]-&quot;R\$&quot; #,##0.00"/></numFmts>'
    '<fonts count="3"><font><sz val="11"/><name val="Calibri"/></font>'
    '<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>'
    '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
    '<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FF16202C"/><bgColor indexed="64"/></patternFill></fill></fills>'
    '<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>'
    '<border><left/><right/><top/><bottom style="thin"><color rgb="FFBFBFBF"/></bottom><diagonal/></border></borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    '<cellXfs count="7">'
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
    '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>'
    '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
    '<xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
    '<xf numFmtId="165" fontId="2" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>'
    '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
    '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
    '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>';

/// Monta um arquivo .xlsx (Excel) com várias abas, sem depender de serviço externo.
Uint8List gerarXlsx(List<AbaXlsx> abas) {
  final arq = Archive();
  void add(String nome, String conteudo) {
    final bytes = utf8.encode(conteudo);
    arq.addFile(ArchiveFile(nome, bytes.length, bytes));
  }

  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '${[for (var i = 1; i <= abas.length; i++) '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>');
  add('xl/workbook.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets>${[for (var i = 0; i < abas.length; i++) '<sheet name="${_esc(abas[i].nome.length > 31 ? abas[i].nome.substring(0, 31) : abas[i].nome)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}</sheets>'
      '<definedNames>${[
        for (var i = 0; i < abas.length; i++)
          if (abas[i].filtro && abas[i].cabecalho.isNotEmpty)
            '<definedName name="_xlnm._FilterDatabase" localSheetId="$i" hidden="1">\'${_esc(abas[i].nome)}\'!\$A\$1:\$${_coluna(abas[i].cabecalho.length - 1)}\$${abas[i].linhas.length + 1}</definedName>'
      ].join()}</definedNames>'
      '</workbook>');
  add('xl/_rels/workbook.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '${[for (var i = 1; i <= abas.length; i++) '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>'].join()}'
      '<Relationship Id="rId${abas.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>');
  add('xl/styles.xml', _estilos);
  for (var i = 0; i < abas.length; i++) {
    add('xl/worksheets/sheet${i + 1}.xml', _planilha(abas[i]));
  }
  return Uint8List.fromList(ZipEncoder().encode(arq));
}
